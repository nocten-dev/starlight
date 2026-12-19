import AudioToolbox
@preconcurrency import AVFoundation
import Foundation

struct AudioStreamParameters: Equatable, Sendable {
    let sampleRate: Int
    let channelCount: Int
    let samplesPerFrame: Int

    init(sampleRate: Int = 48_000, channelCount: Int = 2, samplesPerFrame: Int = 240) {
        self.sampleRate = sampleRate
        self.channelCount = channelCount
        self.samplesPerFrame = samplesPerFrame
    }

    init(opusConfig: OPUS_MULTISTREAM_CONFIGURATION) {
        self.sampleRate = Int(opusConfig.sampleRate)
        self.channelCount = Int(opusConfig.channelCount)
        self.samplesPerFrame = Int(opusConfig.samplesPerFrame)
    }
}

enum AudioPipelineState: Equatable, Sendable {
    case idle
    case active
    case degraded(reason: String)

    var isDegraded: Bool {
        if case .degraded = self { return true }
        return false
    }

    var noticeMessage: String? {
        if case let .degraded(reason) = self { return reason }
        return nil
    }
}

enum AudioBackendError: LocalizedError, Equatable, Sendable {
    case sessionActivationFailed(String)
    case decoderInitializationFailed(Int32)
    case engineStartFailed(String)
    case interrupted

    var errorDescription: String? {
        switch self {
        case .sessionActivationFailed(let detail):
            return detail.isEmpty ? "Audio device is busy — streaming muted." : detail
        case .decoderInitializationFailed:
            return "Audio decoder unavailable — streaming muted."
        case .engineStartFailed:
            return "Audio output could not start — streaming muted."
        case .interrupted:
            return "Audio interrupted by another app — streaming muted."
        }
    }
}

protocol AudioOutputBackend: AnyObject, Sendable {
    func start(parameters: AudioStreamParameters) throws
    func enqueueOpusPacket(_ data: Data?)
    func stop()
}

final class AudioPipeline: @unchecked Sendable {
    private let lock = NSLock()
    private let backendFactory: @Sendable () -> any AudioOutputBackend
    private var backend: (any AudioOutputBackend)?
    private var lastParameters: AudioStreamParameters?
    private var isRunning = false
    private var stateValue: AudioPipelineState = .idle
    private var notificationTokens: [NSObjectProtocol] = []

    var onStateChange: (@Sendable (AudioPipelineState) -> Void)?

    var state: AudioPipelineState {
        lock.lock()
        defer { lock.unlock() }
        return stateValue
    }

    init(backendFactory: @escaping @Sendable () -> any AudioOutputBackend = { AVAudioEngineOpusBackend() }) {
        self.backendFactory = backendFactory
    }

    deinit {
        removeObservers()
    }

    /// Initializes audio output. Always returns 0 to moonlight-common-c so an audio device
    /// conflict (active call, Bluetooth switch, another app holding audio) degrades cleanly
    /// to muted playback instead of aborting the entire stream.
    @discardableResult
    func initialize(parameters: AudioStreamParameters, observeSession: Bool = true) -> Int32 {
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

    func start() {
        // Backend is already prepared during initialize; no-op keeps callbacks symmetric.
    }

    func decodeAndPlay(packet: Data?) {
        lock.lock()
        let activeBackend = (stateValue == .active) ? backend : nil
        lock.unlock()
        activeBackend?.enqueueOpusPacket(packet)
    }

    @discardableResult
    func retryAudio() -> Bool {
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

    func handleAudioInterruptionBegan() {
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

    func handleAudioInterruptionEnded(shouldResume: Bool) {
        guard shouldResume else { return }
        _ = retryAudio()
    }

    func stop() {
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
            let reason = (error as? LocalizedError)?.errorDescription ?? "Audio unavailable — streaming muted."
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
        let center = NotificationCenter.default

        let interruptionToken = center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: nil
        ) { [weak self] notification in
            guard let self,
                  let info = notification.userInfo,
                  let typeValue = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeValue) else {
                return
            }
            switch type {
            case .began:
                self.handleAudioInterruptionBegan()
            case .ended:
                let optionsValue = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                let options = AVAudioSession.InterruptionOptions(rawValue: optionsValue)
                self.handleAudioInterruptionEnded(shouldResume: options.contains(.shouldResume))
            @unknown default:
                break
            }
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
        notificationTokens = [interruptionToken, routeToken]
        lock.unlock()
    }

    private func removeObservers() {
        lock.lock()
        let tokens = notificationTokens
        notificationTokens.removeAll()
        lock.unlock()

        let center = NotificationCenter.default
        for token in tokens {
            center.removeObserver(token)
        }
    }
}

final class AVAudioEngineOpusBackend: AudioOutputBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var engine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
    private var pcmFormat: AVAudioFormat?
    private var converter: AudioConverterRef?
    private var parameters = AudioStreamParameters()
    private var pendingBuffers = 0
    private let maxPendingBuffers = 8

    func start(parameters: AudioStreamParameters) throws {
        lock.lock()
        defer { lock.unlock() }

        stopLocked()
        self.parameters = parameters

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setPreferredSampleRate(Double(parameters.sampleRate))
            try session.setPreferredIOBufferDuration(0.005)
            try session.setActive(true)
        } catch {
            throw AudioBackendError.sessionActivationFailed("Audio device unavailable — streaming muted.")
        }

        let channels = max(1, min(parameters.channelCount, 2))
        guard let outputFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: Double(parameters.sampleRate),
            channels: AVAudioChannelCount(channels),
            interleaved: false
        ) else {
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

        let newEngine = AVAudioEngine()
        let newPlayer = AVAudioPlayerNode()
        newEngine.attach(newPlayer)
        newEngine.connect(newPlayer, to: newEngine.mainMixerNode, format: outputFormat)

        do {
            try newEngine.start()
            newPlayer.play()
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

    func enqueueOpusPacket(_ data: Data?) {
        lock.lock()
        guard let converter, let pcmFormat, let playerNode, let engine, engine.isRunning else {
            lock.unlock()
            return
        }
        // Drop excess queued audio packets to keep latency tight if playback fell behind.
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
            guard decodePacketLocked(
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
            // Packet loss placeholder: emit a brief silent frame to preserve stream pacing.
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

    func stop() {
        lock.lock()
        stopLocked()
        lock.unlock()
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

    private func decodePacketLocked(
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

        if status != noErr && outputPacketCount == 0 {
            return false
        }
        buffer.frameLength = AVAudioFrameCount(outputPacketCount)
        return outputPacketCount > 0
    }
}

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
        return noErr
    }
    box.consumed = true

    ioNumberDataPackets.pointee = 1
    ioData.pointee.mNumberBuffers = 1
    ioData.pointee.mBuffers.mNumberChannels = box.channels
    ioData.pointee.mBuffers.mDataByteSize = UInt32(box.byteCount)
    ioData.pointee.mBuffers.mData = box.pointer

    if let outDesc = outDataPacketDescription {
        box.packetDesc = AudioStreamPacketDescription(
            mStartOffset: 0,
            mVariableFramesInPacket: box.frames,
            mDataByteSize: UInt32(box.byteCount)
        )
        withUnsafeMutablePointer(to: &box.packetDesc) { ptr in
            outDesc.pointee = ptr
        }
    }
    return noErr
}

private final class OpusInputPacketBox {
    let pointer: UnsafeMutableRawPointer?
    let byteCount: Int
    let frames: UInt32
    let channels: UInt32
    var consumed = false
    var packetDesc = AudioStreamPacketDescription()

    init(pointer: UnsafeMutableRawPointer?, byteCount: Int, frames: UInt32, channels: UInt32) {
        self.pointer = pointer
        self.byteCount = byteCount
        self.frames = frames
        self.channels = channels
    }
}
