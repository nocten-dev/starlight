import AVFoundation
import CoreGraphics
import Foundation
import Observation

enum StreamLifecycleState: Equatable, Sendable {
    case idle
    case connecting(stage: String)
    case streaming
    case pausedForResume
    case reconnecting
    case ended(StreamError?)
}

@MainActor
@Observable
final class MoonlightSession {
    private(set) var state: StreamLifecycleState = .idle
    private(set) var stats = StreamStats()
    private(set) var audioState: AudioPipelineState = .idle
    private(set) var isConnectionPoor = false
    private(set) var connectedControllerCount = 0
    private(set) var host: Host?
    private(set) var app: StreamApp?

    private let httpClient: HostHTTPClient
    private let videoDecoder = VideoDecoder()
    private let audioPipeline = AudioPipeline()
    private let controllerInput = GameControllerInput()
    private let hardwareInput = HardwareKeyboardMouseInput()

    private var activeSettings: StreamSettings = .default
    private var activeNativeSize: CGSize = CGSize(width: 1920, height: 1080)
    private var activeSafeAreaSize: CGSize?
    private var displaySupportsHDR = false
    private var statsTimer: Timer?
    private var isStopping = false
    private var activeConnectionStarted = false
    private var activeTask: Task<Void, Never>?

    init(httpClient: HostHTTPClient = HostHTTPClient()) {
        self.httpClient = httpClient

        videoDecoder.onMetrics = { [weak self] snapshot in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.stats.width = snapshot.width
                self.stats.height = snapshot.height
                self.stats.codecName = snapshot.codecName
                self.stats.receivedFPS = snapshot.receivedFPS
                self.stats.renderedFPS = snapshot.renderedFPS
                self.stats.decodeLatencyMs = snapshot.decodeLatencyMs
                self.stats.droppedFrames = snapshot.droppedFrames
                self.stats.totalFrames = snapshot.totalFrames
                self.stats.isHDRActive = snapshot.isHDRActive
                self.stats.isSlowConnection = snapshot.isSlowConnection
            }
        }

        audioPipeline.onStateChange = { [weak self] newState in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.audioState = newState
                self.stats.audioActive = (newState == .active)
            }
        }

        controllerInput.onExitCombo = { [weak self] in
            Task { @MainActor [weak self] in
                self?.disconnect()
            }
        }

        controllerInput.onControllerCountChanged = { [weak self] count in
            Task { @MainActor [weak self] in
                self?.connectedControllerCount = count
            }
        }
    }

    func attach(displayLayer: AVSampleBufferDisplayLayer?) {
        videoDecoder.attach(displayLayer: displayLayer)
    }

    func start(
        host: Host,
        app: StreamApp,
        settings: StreamSettings,
        nativeSize: CGSize,
        safeAreaSize: CGSize?,
        displaySupportsHDR: Bool,
        isResume: Bool
    ) {
        activeTask?.cancel()
        self.host = host
        self.app = app
        self.activeSettings = settings
        self.activeNativeSize = nativeSize
        self.activeSafeAreaSize = safeAreaSize
        self.displaySupportsHDR = displaySupportsHDR
        self.isStopping = false
        self.isConnectionPoor = false
        self.stats = StreamStats()
        self.state = isResume ? .reconnecting : .connecting(stage: "Starting \(app.title)…")

        videoDecoder.setFramePacing(settings.framePacing)
        controllerInput.configure(
            multiController: settings.multiController,
            swapABXY: settings.swapABXYButtons
        )

        activeTask = Task { [weak self] in
            await self?.runConnectFlow(
                host: host,
                app: app,
                settings: settings,
                nativeSize: nativeSize,
                safeAreaSize: safeAreaSize,
                displaySupportsHDR: displaySupportsHDR,
                isResume: isResume
            )
        }
    }

    func resumeAfterBackground() {
        guard state == .pausedForResume, let host, let app else { return }
        start(
            host: host,
            app: app,
            settings: activeSettings,
            nativeSize: activeNativeSize,
            safeAreaSize: activeSafeAreaSize,
            displaySupportsHDR: displaySupportsHDR,
            isResume: true
        )
    }

    func retryAudio() {
        _ = audioPipeline.retryAudio()
    }

    func disconnect() {
        isStopping = true
        activeTask?.cancel()
        activeTask = nil
        stopStatsTimer()
        controllerInput.stop()
        hardwareInput.stop()
        teardownNativeConnectionAsync { [weak self] in
            Task { @MainActor [weak self] in
                self?.state = .ended(nil)
            }
        }
    }

    func quitAppAndDisconnect() async -> StreamError? {
        isStopping = true
        activeTask?.cancel()
        activeTask = nil
        stopStatsTimer()
        controllerInput.stop()
        hardwareInput.stop()

        await teardownNativeConnection()
        var quitError: StreamError?
        if let host {
            do {
                _ = try await httpClient.cancelApp(host: host)
            } catch let error as StreamError {
                quitError = error
            } catch {
                quitError = .hostOffline(hostName: host.name)
            }
        }
        state = .ended(nil)
        return quitError
    }

    func handleDidEnterBackground() {
        switch state {
        case .streaming, .connecting, .reconnecting:
            isStopping = true
            activeTask?.cancel()
            activeTask = nil
            stopStatsTimer()
            controllerInput.stop()
            hardwareInput.stop()
            state = .pausedForResume
            teardownNativeConnectionAsync(completion: nil)
        default:
            break
        }
    }

    private func runConnectFlow(
        host: Host,
        app: StreamApp,
        settings: StreamSettings,
        nativeSize: CGSize,
        safeAreaSize: CGSize?,
        displaySupportsHDR: Bool,
        isResume: Bool
    ) async {
        guard host.isPaired else {
            state = .ended(.notPaired(hostName: host.name))
            return
        }

        do {
            let riKey = try PairingCrypto.generateRandomBytes(count: 16)
            let riKeyHex = PairingCrypto.hexEncode(riKey).uppercased()
            let riKeyId = UInt32.random(in: 1...UInt32(Int32.max))

            let launchResult = try await httpClient.launchOrResumeApp(
                host: host,
                appId: app.id,
                settings: settings,
                nativeSize: nativeSize,
                safeAreaSize: safeAreaSize,
                riKeyHex: riKeyHex,
                riKeyId: riKeyId,
                isResume: isResume
            )

            guard !Task.isCancelled, !isStopping else { return }

            let dims = settings.resolution.dimensions(
                nativeSize: nativeSize,
                safeAreaSize: safeAreaSize,
                customWidth: settings.customWidth,
                customHeight: settings.customHeight
            )
            let capabilities = HardwareVideoCapabilities.current(displaySupportsHDR: displaySupportsHDR)
            let negotiated = VideoCodecNegotiator.negotiate(settings: settings, capabilities: capabilities)

            let bridgeTarget = MoonlightCallbackBridge(
                decoder: videoDecoder,
                audio: audioPipeline,
                controllerInput: controllerInput,
                hostName: host.name,
                onStage: { [weak self] stageName in
                    Task { @MainActor [weak self] in
                        guard let self, !self.isStopping else { return }
                        if case .reconnecting = self.state { return }
                        self.state = .connecting(stage: stageName)
                    }
                },
                onStarted: { [weak self] in
                    Task { @MainActor [weak self] in
                        guard let self, !self.isStopping else { return }
                        self.state = .streaming
                        self.controllerInput.start()
                        self.hardwareInput.start()
                        self.startStatsTimer()
                    }
                },
                onTerminated: { [weak self] error in
                    Task { @MainActor [weak self] in
                        guard let self, !self.isStopping else { return }
                        self.stopStatsTimer()
                        self.controllerInput.stop()
                        self.hardwareInput.stop()
                        self.activeConnectionStarted = false
                        self.state = .ended(error)
                    }
                },
                onConnectionStatus: { [weak self] isPoor in
                    Task { @MainActor [weak self] in
                        self?.isConnectionPoor = isPoor
                    }
                }
            )

            MoonlightCallbackRegistry.shared.install(bridgeTarget)
            activeConnectionStarted = true

            let hostAddress = host.address
            let appVersion = host.appVersion ?? "7.1.431.-1"
            let gfeVersion = host.gfeVersion
            let rtspURL = launchResult.sessionURL
            let serverCodecSupport = Int32(host.serverCodecModeSupport)
            let audioConfig = settings.audioChannels.moonlightAudioConfiguration

            let startStatus: Int32 = await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    var serverInfo = SERVER_INFORMATION()
                    LiInitializeServerInformation(&serverInfo)

                    var streamConfig = STREAM_CONFIGURATION()
                    LiInitializeStreamConfiguration(&streamConfig)
                    streamConfig.width = Int32(dims.width)
                    streamConfig.height = Int32(dims.height)
                    streamConfig.fps = Int32(settings.fps.rawValue)
                    streamConfig.bitrate = Int32(settings.bitrateKbps)
                    streamConfig.packetSize = 1392
                    streamConfig.streamingRemotely = Int32(STREAM_CFG_AUTO)
                    streamConfig.audioConfiguration = audioConfig
                    streamConfig.supportedVideoFormats = negotiated.supportedVideoFormats
                    streamConfig.clientRefreshRateX100 = Int32(settings.fps.rawValue * 100)
                    streamConfig.colorSpace = negotiated.colorSpace
                    streamConfig.colorRange = negotiated.colorRange
                    streamConfig.encryptionFlags = Int32(ENCFLG_ALL)

                    riKey.withUnsafeBytes { keyBytes in
                        withUnsafeMutableBytes(of: &streamConfig.remoteInputAesKey) { dst in
                            dst.copyBytes(from: keyBytes.prefix(16))
                        }
                    }

                    var bigEndianKeyId = riKeyId.bigEndian
                    withUnsafeBytes(of: &bigEndianKeyId) { idBytes in
                        withUnsafeMutableBytes(of: &streamConfig.remoteInputAesIv) { dst in
                            dst.initializeMemory(as: UInt8.self, repeating: 0)
                            for i in 0..<4 {
                                dst[i] = idBytes[i]
                            }
                        }
                    }

                    var clCallbacks = MoonlightCallbackRegistry.makeConnectionCallbacks()
                    var drCallbacks = MoonlightCallbackRegistry.makeVideoCallbacks()
                    var arCallbacks = MoonlightCallbackRegistry.makeAudioCallbacks()

                    let rc = hostAddress.withCString { addrPtr in
                        appVersion.withCString { verPtr in
                            Self.withOptionalCString(gfeVersion) { gfePtr in
                                Self.withOptionalCString(rtspURL) { rtspPtr in
                                    serverInfo.address = addrPtr
                                    serverInfo.serverInfoAppVersion = verPtr
                                    serverInfo.serverInfoGfeVersion = gfePtr
                                    serverInfo.rtspSessionUrl = rtspPtr
                                    serverInfo.serverCodecModeSupport = serverCodecSupport
                                    return LiStartConnection(
                                        &serverInfo,
                                        &streamConfig,
                                        &clCallbacks,
                                        &drCallbacks,
                                        &arCallbacks,
                                        nil,
                                        0,
                                        nil,
                                        0
                                    )
                                }
                            }
                        }
                    }
                    continuation.resume(returning: rc)
                }
            }

            if startStatus != 0 && !isStopping {
                activeConnectionStarted = false
                let reported = MoonlightCallbackRegistry.shared.lastStageError
                    ?? StreamError.portsBlocked(detail: "connection failed (error \(startStatus))")
                state = .ended(reported)
            }
        } catch let error as StreamError {
            if !isStopping {
                state = .ended(error)
            }
        } catch {
            if !isStopping {
                state = .ended(.hostOffline(hostName: host.name))
            }
        }
    }

    private func teardownNativeConnectionAsync(completion: (@Sendable () -> Void)?) {
        let shouldStop = activeConnectionStarted
        activeConnectionStarted = false
        guard shouldStop else {
            completion?()
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            LiInterruptConnection()
            LiStopConnection()
            MoonlightCallbackRegistry.shared.clear()
            completion?()
        }
    }

    private func teardownNativeConnection() async {
        await withCheckedContinuation { continuation in
            teardownNativeConnectionAsync {
                continuation.resume()
            }
        }
    }

    private func startStatsTimer() {
        stopStatsTimer()
        statsTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            var rtt: UInt32 = 0
            var variance: UInt32 = 0
            let hasRTT = LiGetEstimatedRttInfo(&rtt, &variance)
            Task { @MainActor [weak self] in
                guard let self, hasRTT else { return }
                self.stats.networkRTTMs = Int(rtt)
            }
        }
    }

    private func stopStatsTimer() {
        statsTimer?.invalidate()
        statsTimer = nil
    }

    private nonisolated static func withOptionalCString<R>(_ string: String?, _ body: (UnsafePointer<CChar>?) -> R) -> R {
        if let string {
            return string.withCString { body($0) }
        }
        return body(nil)
    }
}

private final class MoonlightCallbackBridge: @unchecked Sendable {
    let decoder: VideoDecoder
    let audio: AudioPipeline
    let controllerInput: GameControllerInput
    let hostName: String
    let onStage: @Sendable (String) -> Void
    let onStarted: @Sendable () -> Void
    let onTerminated: @Sendable (StreamError) -> Void
    let onConnectionStatus: @Sendable (Bool) -> Void

    init(
        decoder: VideoDecoder,
        audio: AudioPipeline,
        controllerInput: GameControllerInput,
        hostName: String,
        onStage: @escaping @Sendable (String) -> Void,
        onStarted: @escaping @Sendable () -> Void,
        onTerminated: @escaping @Sendable (StreamError) -> Void,
        onConnectionStatus: @escaping @Sendable (Bool) -> Void
    ) {
        self.decoder = decoder
        self.audio = audio
        self.controllerInput = controllerInput
        self.hostName = hostName
        self.onStage = onStage
        self.onStarted = onStarted
        self.onTerminated = onTerminated
        self.onConnectionStatus = onConnectionStatus
    }
}

private final class MoonlightCallbackRegistry: @unchecked Sendable {
    static let shared = MoonlightCallbackRegistry()

    private let lock = NSLock()
    private var activeBridge: MoonlightCallbackBridge?
    private var stageError: StreamError?

    var bridge: MoonlightCallbackBridge? {
        lock.lock()
        defer { lock.unlock() }
        return activeBridge
    }

    var lastStageError: StreamError? {
        lock.lock()
        defer { lock.unlock() }
        return stageError
    }

    func install(_ bridge: MoonlightCallbackBridge) {
        lock.lock()
        activeBridge = bridge
        stageError = nil
        lock.unlock()
    }

    func recordStageError(_ error: StreamError) {
        lock.lock()
        stageError = error
        lock.unlock()
    }

    func clear() {
        lock.lock()
        activeBridge = nil
        lock.unlock()
    }

    static func makeConnectionCallbacks() -> CONNECTION_LISTENER_CALLBACKS {
        var callbacks = CONNECTION_LISTENER_CALLBACKS()
        LiInitializeConnectionCallbacks(&callbacks)
        callbacks.stageStarting = { stage in
            guard let bridge = MoonlightCallbackRegistry.shared.bridge else { return }
            let name = String(cString: LiGetStageName(stage))
            bridge.onStage("Connecting: \(name)…")
        }
        callbacks.stageFailed = { stage, errorCode in
            guard let bridge = MoonlightCallbackRegistry.shared.bridge else { return }
            let err = StreamError.from(moonlightStage: stage, errorCode: errorCode, hostName: bridge.hostName)
            MoonlightCallbackRegistry.shared.recordStageError(err)
        }
        callbacks.connectionStarted = {
            MoonlightCallbackRegistry.shared.bridge?.onStarted()
        }
        callbacks.connectionTerminated = { errorCode in
            let err = StreamError.from(terminationCode: errorCode)
            MoonlightCallbackRegistry.shared.bridge?.onTerminated(err)
        }
        callbacks.rumble = { controllerNumber, lowFreq, highFreq in
            MoonlightCallbackRegistry.shared.bridge?.controllerInput.rumble(
                controllerNumber: controllerNumber,
                lowFreqMotor: lowFreq,
                highFreqMotor: highFreq
            )
        }
        callbacks.rumbleTriggers = { controllerNumber, leftTrigger, rightTrigger in
            MoonlightCallbackRegistry.shared.bridge?.controllerInput.rumbleTriggers(
                controllerNumber: controllerNumber,
                leftTriggerMotor: leftTrigger,
                rightTriggerMotor: rightTrigger
            )
        }
        callbacks.setMotionEventState = { controllerNumber, motionType, reportRateHz in
            MoonlightCallbackRegistry.shared.bridge?.controllerInput.setMotionEventState(
                controllerNumber: controllerNumber,
                motionType: motionType,
                reportRateHz: reportRateHz
            )
        }
        callbacks.setControllerLED = { controllerNumber, r, g, b in
            MoonlightCallbackRegistry.shared.bridge?.controllerInput.setControllerLED(
                controllerNumber: controllerNumber,
                r: r,
                g: g,
                b: b
            )
        }
        callbacks.setHdrMode = { enabled in
            MoonlightCallbackRegistry.shared.bridge?.decoder.setHDRMode(enabled: enabled)
        }
        callbacks.connectionStatusUpdate = { status in
            MoonlightCallbackRegistry.shared.bridge?.onConnectionStatus(status == CONN_STATUS_POOR)
        }
        return callbacks
    }

    static func makeVideoCallbacks() -> DECODER_RENDERER_CALLBACKS {
        var callbacks = DECODER_RENDERER_CALLBACKS()
        LiInitializeVideoCallbacks(&callbacks)
        callbacks.capabilities = Int32(CAPABILITY_DIRECT_SUBMIT)
        callbacks.setup = { videoFormat, width, height, _, _, _ in
            guard let bridge = MoonlightCallbackRegistry.shared.bridge else { return -1 }
            return bridge.decoder.setup(videoFormat: videoFormat, width: width, height: height)
        }
        callbacks.submitDecodeUnit = { decodeUnit in
            guard let decodeUnit, let bridge = MoonlightCallbackRegistry.shared.bridge else {
                return Int32(DR_OK)
            }
            return bridge.decoder.submitDecodeUnit(decodeUnit)
        }
        callbacks.cleanup = {
            MoonlightCallbackRegistry.shared.bridge?.decoder.cleanup()
        }
        return callbacks
    }

    static func makeAudioCallbacks() -> AUDIO_RENDERER_CALLBACKS {
        var callbacks = AUDIO_RENDERER_CALLBACKS()
        LiInitializeAudioCallbacks(&callbacks)
        callbacks.capabilities = Int32(CAPABILITY_DIRECT_SUBMIT)
        callbacks.`init` = { _, opusConfig, _, _ in
            guard let bridge = MoonlightCallbackRegistry.shared.bridge else { return 0 }
            let params: AudioStreamParameters
            if let opusConfig {
                params = AudioStreamParameters(opusConfig: opusConfig.pointee)
            } else {
                params = AudioStreamParameters()
            }
            return bridge.audio.initialize(parameters: params)
        }
        callbacks.start = {
            MoonlightCallbackRegistry.shared.bridge?.audio.start()
        }
        callbacks.stop = {
            MoonlightCallbackRegistry.shared.bridge?.audio.stop()
        }
        callbacks.cleanup = {
            MoonlightCallbackRegistry.shared.bridge?.audio.stop()
        }
        callbacks.decodeAndPlaySample = { sampleData, sampleLength in
            guard let bridge = MoonlightCallbackRegistry.shared.bridge else { return }
            if let sampleData, sampleLength > 0 {
                let data = Data(bytes: sampleData, count: Int(sampleLength))
                bridge.audio.decodeAndPlay(packet: data)
            } else {
                bridge.audio.decodeAndPlay(packet: nil)
            }
        }
        return callbacks
    }
}
