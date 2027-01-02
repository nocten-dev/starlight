import AudioToolbox
@preconcurrency import AVFoundation
#if os(macOS)
import CoreAudio
#endif
import Foundation

public struct AudioStreamParameters: Equatable, Sendable {
    public let sampleRate: Int
    public let channelCount: Int
    public let samplesPerFrame: Int
    public let streams: Int
    public let coupledStreams: Int
    public let channelMapping: [UInt8]

    public init(
        sampleRate: Int = 48_000,
        channelCount: Int = 2,
        samplesPerFrame: Int = 240,
        streams: Int = 1,
        coupledStreams: Int = 1,
        channelMapping: [UInt8] = [0, 1]
    ) {
        self.sampleRate = sampleRate
        self.channelCount = channelCount
        self.samplesPerFrame = samplesPerFrame
        self.streams = streams
        self.coupledStreams = coupledStreams
        self.channelMapping = channelMapping
    }

    public init(opusConfig: OPUS_MULTISTREAM_CONFIGURATION) {
        let count = max(1, min(Int(opusConfig.channelCount), Int(AUDIO_CONFIGURATION_MAX_CHANNEL_COUNT)))
        self.sampleRate = Int(opusConfig.sampleRate)
        self.channelCount = count
        self.samplesPerFrame = Int(opusConfig.samplesPerFrame)
        self.streams = max(1, Int(opusConfig.streams))
        self.coupledStreams = max(0, Int(opusConfig.coupledStreams))
        let rawMap: [UInt8] = [
            opusConfig.mapping.0,
            opusConfig.mapping.1,
            opusConfig.mapping.2,
            opusConfig.mapping.3,
            opusConfig.mapping.4,
            opusConfig.mapping.5,
            opusConfig.mapping.6,
            opusConfig.mapping.7
        ]
        self.channelMapping = Array(rawMap.prefix(count))
    }

    /// Builds an RFC 7845 OpusHead magic cookie for single-stream (stereo) or multistream (5.1 / 7.1) Opus decoding.
    public func makeOpusHeadCookie() -> Data {
        var cookie = Data(capacity: channelCount > 2 ? 21 + channelCount : 19)
        cookie.append(contentsOf: Array("OpusHead".utf8))
        cookie.append(1) // version
        cookie.append(UInt8(clamping: channelCount))
        cookie.append(contentsOf: [0x00, 0x00]) // pre-skip (little-endian)
        var sr = UInt32(sampleRate).littleEndian
        withUnsafeBytes(of: &sr) { cookie.append(contentsOf: $0) }
        cookie.append(contentsOf: [0x00, 0x00]) // output gain (0 dB)

        if channelCount > 2 {
            cookie.append(1) // channel mapping family 1 (Vorbis surround order: 5.1 / 7.1)
            cookie.append(UInt8(clamping: streams))
            cookie.append(UInt8(clamping: coupledStreams))
            for i in 0..<channelCount {
                cookie.append(i < channelMapping.count ? channelMapping[i] : UInt8(i))
            }
        } else {
            cookie.append(0) // channel mapping family 0 (mono / stereo)
        }
        return cookie
    }
}

public enum AudioPipelineState: Equatable, Sendable {
    case idle
    case active
    case degraded(reason: String)

    public var isDegraded: Bool {
        if case .degraded = self { return true }
        return false
    }

    public var noticeMessage: String? {
        if case let .degraded(reason) = self { return reason }
        return nil
    }
}

public enum AudioBackendError: LocalizedError, Equatable, Sendable {
    case sessionActivationFailed(String)
    case decoderInitializationFailed(Int32)
    case engineStartFailed(String)
    case interrupted

    public var errorDescription: String? {
        switch self {
        case .sessionActivationFailed(let detail):
            return detail.isEmpty ? "Audio device is busy. Streaming muted." : detail
        case .decoderInitializationFailed:
            return "Audio decoder unavailable. Streaming muted."
        case .engineStartFailed:
            return "Audio output could not start. Streaming muted."
        case .interrupted:
            return "Audio interrupted by another app. Streaming muted."
        }
    }
}

public protocol AudioOutputBackend: AnyObject, Sendable {
    func start(parameters: AudioStreamParameters) throws
    func enqueueOpusPacket(_ data: Data?)
    func stop()
}

public final class AudioPipeline: @unchecked Sendable {
    private let lock = NSLock()
    private let backendFactory: @Sendable () -> any AudioOutputBackend
    private var backend: (any AudioOutputBackend)?
    private var lastParameters: AudioStreamParameters?
    private var isRunning = false
    private var stateValue: AudioPipelineState = .idle
    #if os(iOS) || os(tvOS)
    private var notificationTokens: [NSObjectProtocol] = []
    #elseif os(macOS)
    private var defaultOutputListener: AudioObjectPropertyListenerBlock?
    #endif

    public var onStateChange: (@Sendable (AudioPipelineState) -> Void)?

    public var state: AudioPipelineState {
        lock.lock()
        defer { lock.unlock() }
        return stateValue
    }

    public init(backendFactory: @escaping @Sendable () -> any AudioOutputBackend = { AVAudioEngineOpusBackend() }) {
        self.backendFactory = backendFactory
    }

    deinit {
        removeObservers()
    }

    /// Initializes audio output. Always returns 0 to moonlight-common-c so an audio device
    /// conflict (active call, Bluetooth switch, another app holding audio) degrades cleanly
    /// to muted playback instead of aborting the entire stream.
    @discardableResult
    public func initialize(parameters: AudioStreamParameters, observeSession: Bool = true) -> Int32 {
        lock.lock()
        lastParameters = parameters
        backend?.stop()
        backend = nil
        isRunning = true
        lock.unlock()

        if observeSession {
            installSessionObservers()
        }

        startBackend(parameters: parameters)
        return 0
    }

    public func start() {}

    public func decodeAndPlay(packet: Data?) {
        lock.lock()
        let activeBackend = (stateValue == .active) ? backend : nil
        lock.unlock()
        activeBackend?.enqueueOpusPacket(packet)
    }

    @discardableResult
    public func retryAudio() -> Bool {
        lock.lock()
        guard isRunning, let params = lastParameters else {
            lock.unlock()
            return false
        }
        backend?.stop()
        backend = nil
        lock.unlock()

        startBackend(parameters: params)
        return state == .active
    }

    public func handleAudioInterruptionBegan() {
        lock.lock()
        guard isRunning else {
            lock.unlock()
            return
        }
        backend?.stop()
        backend = nil
        stateValue = .degraded(reason: AudioBackendError.interrupted.localizedDescription)
        let callback = onStateChange
        let newState = stateValue
        lock.unlock()

        callback?(newState)
    }

    public func handleAudioInterruptionEnded(shouldResume: Bool) {
        guard shouldResume else { return }
        _ = retryAudio()
    }

    public func stop() {
        removeObservers()
        lock.lock()
        isRunning = false
        backend?.stop()
        backend = nil
        stateValue = .idle
        let callback = onStateChange
        lock.unlock()

        callback?(.idle)
    }

    private func startBackend(parameters: AudioStreamParameters) {
        let candidate = backendFactory()
        do {
            try candidate.start(parameters: parameters)
            lock.lock()
            if isRunning {
                backend = candidate
                stateValue = .active
            } else {
                candidate.stop()
            }
            let callback = onStateChange
            let newState = stateValue
            lock.unlock()
            callback?(newState)
        } catch {
            candidate.stop()
            let reason = (error as? LocalizedError)?.errorDescription ?? "Audio unavailable. Streaming muted."
            lock.lock()
            backend = nil
            stateValue = .degraded(reason: reason)
            let callback = onStateChange
            let newState = stateValue
            lock.unlock()
            callback?(newState)
        }
    }

    private func installSessionObservers() {
        removeObservers()
        #if os(iOS) || os(tvOS)
        let center = NotificationCenter.default

        let inactiveToken = center.addObserver(
            forName: AVAudioSession.didBecomeInactiveNotification,
            object: AVAudioSession.sharedInstance(),
            queue: nil
        ) { [weak self] _ in
            self?.handleAudioInterruptionBegan()
        }

        let resumptionToken = center.addObserver(
            forName: AVAudioSession.resumptionRecommendationNotification,
            object: AVAudioSession.sharedInstance(),
            queue: nil
        ) { [weak self] notification in
            guard let self else { return }
            let context = notification.userInfo?[AVAudioSession.resumptionContextKey] as? AVAudioSession.ResumptionContext
            let shouldResume = (context?.recommendation == .shouldResume)
            self.handleAudioInterruptionEnded(shouldResume: shouldResume)
        }

        let routeToken = center.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            if self.state.isDegraded {
                _ = self.retryAudio()
            }
        }

        lock.lock()
        notificationTokens = [inactiveToken, resumptionToken, routeToken]
        lock.unlock()
        #elseif os(macOS)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self else { return }
            _ = self.retryAudio()
        }
        let status = AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            DispatchQueue.global(qos: .userInitiated),
            block
        )
        if status == noErr {
            lock.lock()
            defaultOutputListener = block
            lock.unlock()
        }
        #endif
    }

    private func removeObservers() {
        #if os(iOS) || os(tvOS)
        lock.lock()
        let tokens = notificationTokens
        notificationTokens.removeAll()
        lock.unlock()

        let center = NotificationCenter.default
        for token in tokens {
            center.removeObserver(token)
        }
        #elseif os(macOS)
        lock.lock()
        let block = defaultOutputListener
        defaultOutputListener = nil
        lock.unlock()

        if let block {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                DispatchQueue.global(qos: .userInitiated),
                block
            )
        }
        #endif
    }
}

public final class AVAudioEngineOpusBackend: AudioOutputBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var engine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
    private var pcmFormat: AVAudioFormat?
    private var converter: AudioConverterRef?
    private var parameters = AudioStreamParameters()
    private var pendingBuffers = 0
    private var sessionActivated = false
    private let maxPendingBuffers = 8

    public init() {}

    public func start(parameters: AudioStreamParameters) throws {
        lock.lock()
        defer { lock.unlock() }

        stopLocked()
        self.parameters = parameters

        #if os(iOS) || os(tvOS)
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setPreferredSampleRate(Double(parameters.sampleRate))
            try session.setPreferredIOBufferDuration(0.005)
            try? session.setPreferredOutputNumberOfChannels(min(parameters.channelCount, session.maximumOutputNumberOfChannels))
            try session.setActive(true)
            sessionActivated = true
        } catch {
            throw AudioBackendError.sessionActivationFailed("Audio device unavailable. Streaming muted.")
        }
        #endif

        let channels = max(1, min(parameters.channelCount, 8))
        guard let outputFormat = Self.makePCMFormat(sampleRate: Double(parameters.sampleRate), channels: channels) else {
            throw AudioBackendError.decoderInitializationFailed(-1)
        }

        var inputDesc = AudioStreamBasicDescription(
            mSampleRate: Double(parameters.sampleRate),
            mFormatID: kAudioFormatOpus,
            mFormatFlags: 0,
            mBytesPerPacket: 0,
            mFramesPerPacket: UInt32(max(parameters.samplesPerFrame, 240)),
            mBytesPerFrame: 0,
            mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: 0,
            mReserved: 0
        )

        var newConverter: AudioConverterRef?
        let convStatus = AudioConverterNew(&inputDesc, outputFormat.streamDescription, &newConverter)
        guard convStatus == noErr, let createdConverter = newConverter else {
            throw AudioBackendError.decoderInitializationFailed(convStatus)
        }

        let opusCookie = parameters.makeOpusHeadCookie()
        _ = opusCookie.withUnsafeBytes { rawBuf in
            AudioConverterSetProperty(
                createdConverter,
                kAudioConverterDecompressionMagicCookie,
                UInt32(opusCookie.count),
                rawBuf.baseAddress!
            )
        }

        let newEngine = AVAudioEngine()
        let newPlayer = AVAudioPlayerNode()
        newEngine.attach(newPlayer)

        do {
            try newEngine.connectNode(newPlayer, to: newEngine.mainMixerNode, format: outputFormat)
            try newEngine.start()
            try newPlayer.playAudio()
        } catch {
            AudioConverterDispose(createdConverter)
            throw AudioBackendError.engineStartFailed(error.localizedDescription)
        }

        self.converter = createdConverter
        self.pcmFormat = outputFormat
        self.engine = newEngine
        self.playerNode = newPlayer
        self.pendingBuffers = 0
    }

    public func enqueueOpusPacket(_ data: Data?) {
        lock.lock()
        guard let converter, let pcmFormat, let playerNode, let engine, engine.isRunning else {
            lock.unlock()
            return
        }
        if pendingBuffers >= maxPendingBuffers {
            lock.unlock()
            return
        }

        let frameCount = AVAudioFrameCount(max(parameters.samplesPerFrame, 240))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: pcmFormat, frameCapacity: frameCount) else {
            lock.unlock()
            return
        }

        if let data, !data.isEmpty {
            guard Self.decodePacket(
                converter: converter,
                packet: data,
                frameCount: frameCount,
                channelCount: UInt32(pcmFormat.channelCount),
                into: buffer
            ) else {
                lock.unlock()
                return
            }
        } else {
            buffer.frameLength = frameCount
            if let channels = buffer.floatChannelData {
                for c in 0..<Int(pcmFormat.channelCount) {
                    channels[c].initialize(repeating: 0, count: Int(frameCount))
                }
            }
        }

        pendingBuffers += 1
        lock.unlock()

        playerNode.scheduleBuffer(buffer) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.pendingBuffers = max(0, self.pendingBuffers - 1)
            self.lock.unlock()
        }
    }

    public func stop() {
        lock.lock()
        stopLocked()
        let shouldDeactivate = sessionActivated
        sessionActivated = false
        lock.unlock()

        #if os(iOS) || os(tvOS)
        if shouldDeactivate {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        #else
        _ = shouldDeactivate
        #endif
    }

    private func stopLocked() {
        playerNode?.stop()
        engine?.stop()
        playerNode = nil
        engine = nil
        pcmFormat = nil
        pendingBuffers = 0
        if let converter {
            AudioConverterDispose(converter)
            self.converter = nil
        }
    }

    private static func makePCMFormat(sampleRate: Double, channels: Int) -> AVAudioFormat? {
        if channels <= 2 {
            return AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: sampleRate,
                channels: AVAudioChannelCount(channels),
                interleaved: false
            )
        }
        let layoutTag: AudioChannelLayoutTag
        switch channels {
        case 6:
            layoutTag = kAudioChannelLayoutTag_MPEG_5_1_A
        case 8:
            // Moonlight's 7.1 mapping uses FL, FR, C, LFE, RL, RR, SL, SR (WAVE 7.1).
            layoutTag = kAudioChannelLayoutTag_WAVE_7_1
        default:
            layoutTag = kAudioChannelLayoutTag_DiscreteInOrder | UInt32(channels)
        }
        guard let layout = AVAudioChannelLayout(layoutTag: layoutTag) else {
            return AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: sampleRate,
                channels: 2,
                interleaved: false
            )
        }
        return AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            interleaved: false,
            channelLayout: layout
        )
    }

    public static func decodePacket(
        converter: AudioConverterRef,
        packet: Data,
        frameCount: AVAudioFrameCount,
        channelCount: UInt32,
        into buffer: AVAudioPCMBuffer
    ) -> Bool {
        var outputPacketCount: UInt32 = UInt32(frameCount)
        buffer.frameLength = frameCount

        let status: OSStatus = packet.withUnsafeBytes { rawBuf in
            let box = OpusInputPacketBox(
                pointer: UnsafeMutableRawPointer(mutating: rawBuf.baseAddress),
                byteCount: rawBuf.count,
                frames: UInt32(frameCount),
                channels: channelCount
            )
            return withExtendedLifetime(box) {
                let refCon = Unmanaged.passUnretained(box).toOpaque()
                return AudioConverterFillComplexBuffer(
                    converter,
                    opusConverterInputProc,
                    refCon,
                    &outputPacketCount,
                    buffer.mutableAudioBufferList,
                    nil
                )
            }
        }

        if status != noErr && outputPacketCount == 0 {
            return false
        }
        buffer.frameLength = AVAudioFrameCount(outputPacketCount)
        return outputPacketCount > 0
    }
}

/// Zero packets with noErr means end of stream, which silences the converter for good.
/// Any error status means "nothing more right now" and keeps it usable for the next packet.
private let opusInputDrained: OSStatus = 0x6472_6E64 // 'drnd'

private func opusConverterInputProc(
    inAudioConverter: AudioConverterRef,
    ioNumberDataPackets: UnsafeMutablePointer<UInt32>,
    ioData: UnsafeMutablePointer<AudioBufferList>,
    outDataPacketDescription: UnsafeMutablePointer<UnsafeMutablePointer<AudioStreamPacketDescription>?>?,
    inUserData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let inUserData else {
        ioNumberDataPackets.pointee = 0
        return -1
    }

    let box = Unmanaged<OpusInputPacketBox>.fromOpaque(inUserData).takeUnretainedValue()
    if box.consumed {
        ioNumberDataPackets.pointee = 0
        return opusInputDrained
    }
    box.consumed = true

    ioNumberDataPackets.pointee = 1
    ioData.pointee.mNumberBuffers = 1
    ioData.pointee.mBuffers.mNumberChannels = box.channels
    ioData.pointee.mBuffers.mDataByteSize = UInt32(box.byteCount)
    ioData.pointee.mBuffers.mData = box.pointer

    if let outDesc = outDataPacketDescription {
        box.packetDesc.pointee = AudioStreamPacketDescription(
            mStartOffset: 0,
            mVariableFramesInPacket: box.frames,
            mDataByteSize: UInt32(box.byteCount)
        )
        outDesc.pointee = box.packetDesc
    }
    return noErr
}

private final class OpusInputPacketBox {
    let pointer: UnsafeMutableRawPointer?
    let byteCount: Int
    let frames: UInt32
    let channels: UInt32
    var consumed = false
    let packetDesc: UnsafeMutablePointer<AudioStreamPacketDescription>

    init(pointer: UnsafeMutableRawPointer?, byteCount: Int, frames: UInt32, channels: UInt32) {
        self.pointer = pointer
        self.byteCount = byteCount
        self.frames = frames
        self.channels = channels
        self.packetDesc = .allocate(capacity: 1)
        self.packetDesc.initialize(to: AudioStreamPacketDescription())
    }

    deinit {
        packetDesc.deinitialize(count: 1)
        packetDesc.deallocate()
    }
}
