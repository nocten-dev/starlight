import AVFoundation
import CoreGraphics
import Foundation
import Observation

public enum StreamLifecycleState: Equatable, Sendable {
    case idle
    case connecting(stage: String)
    case streaming
    case pausedForResume
    case reconnecting
    case ended(StreamError?)
}

public struct NativeStartParameters: Sendable {
    public let address: String
    public let appVersion: String
    public let gfeVersion: String?
    public let rtspSessionURL: String?
    public let serverCodecModeSupport: Int32
    public let width: Int32
    public let height: Int32
    public let fps: Int32
    public let bitrateKbps: Int32
    public let audioConfiguration: Int32
    public let supportedVideoFormats: Int32
    public let colorSpace: Int32
    public let colorRange: Int32
    public let encryptionFlags: Int32
    public let riKey: Data
    public let riKeyId: UInt32
    public var network: StreamNetworkProfile = .lan

    public init(
        address: String,
        appVersion: String,
        gfeVersion: String?,
        rtspSessionURL: String?,
        serverCodecModeSupport: Int32,
        width: Int32,
        height: Int32,
        fps: Int32,
        bitrateKbps: Int32,
        audioConfiguration: Int32,
        supportedVideoFormats: Int32,
        colorSpace: Int32,
        colorRange: Int32,
        encryptionFlags: Int32,
        riKey: Data,
        riKeyId: UInt32,
        network: StreamNetworkProfile = .lan
    ) {
        self.address = address
        self.appVersion = appVersion
        self.gfeVersion = gfeVersion
        self.rtspSessionURL = rtspSessionURL
        self.serverCodecModeSupport = serverCodecModeSupport
        self.width = width
        self.height = height
        self.fps = fps
        self.bitrateKbps = bitrateKbps
        self.audioConfiguration = audioConfiguration
        self.supportedVideoFormats = supportedVideoFormats
        self.colorSpace = colorSpace
        self.colorRange = colorRange
        self.encryptionFlags = encryptionFlags
        self.riKey = riKey
        self.riKeyId = riKeyId
        self.network = network
    }
}

public protocol NativeConnectionDriver: Sendable {
    func startConnection(_ params: NativeStartParameters) -> Int32
    func interruptConnection()
    func stopConnection()
}

public struct LimelightConnectionDriver: NativeConnectionDriver {
    public init() {}

    public static func makeStreamConfiguration(from params: NativeStartParameters) -> STREAM_CONFIGURATION {
        let clampedFPS = Int32(FrameRateOption.clamped(Int(params.fps)))
        var streamConfig = STREAM_CONFIGURATION()
        LiInitializeStreamConfiguration(&streamConfig)
        streamConfig.width = params.width
        streamConfig.height = params.height
        streamConfig.fps = clampedFPS
        streamConfig.bitrate = params.bitrateKbps
        streamConfig.packetSize = params.network.packetSize
        streamConfig.streamingRemotely = params.network.streamingRemotely
        streamConfig.audioConfiguration = params.audioConfiguration
        streamConfig.supportedVideoFormats = params.supportedVideoFormats
        streamConfig.clientRefreshRateX100 = clampedFPS * 100
        streamConfig.colorSpace = params.colorSpace
        streamConfig.colorRange = params.colorRange
        streamConfig.encryptionFlags = params.encryptionFlags

        params.riKey.withUnsafeBytes { keyBytes in
            withUnsafeMutableBytes(of: &streamConfig.remoteInputAesKey) { dst in
                dst.copyBytes(from: keyBytes.prefix(16))
            }
        }

        var bigEndianKeyId = params.riKeyId.bigEndian
        withUnsafeBytes(of: &bigEndianKeyId) { idBytes in
            withUnsafeMutableBytes(of: &streamConfig.remoteInputAesIv) { dst in
                dst.initializeMemory(as: UInt8.self, repeating: 0)
                for i in 0..<4 {
                    dst[i] = idBytes[i]
                }
            }
        }

        return streamConfig
    }

    public func startConnection(_ params: NativeStartParameters) -> Int32 {
        AppleCryptoBridge.register()
        var serverInfo = SERVER_INFORMATION()
        LiInitializeServerInformation(&serverInfo)

        var streamConfig = Self.makeStreamConfiguration(from: params)

        MoonlightCallbackRegistry.shared.installLogBridgeIfNeeded()

        var clCallbacks = MoonlightCallbackRegistry.makeConnectionCallbacks()
        var drCallbacks = MoonlightCallbackRegistry.makeVideoCallbacks(
            capabilities: VideoCapabilityPolicy.capabilities(for: params.supportedVideoFormats)
        )
        var arCallbacks = MoonlightCallbackRegistry.makeAudioCallbacks()

        return params.address.withCString { addrPtr in
            params.appVersion.withCString { verPtr in
                Self.withOptionalCString(params.gfeVersion) { gfePtr in
                    Self.withOptionalCString(params.rtspSessionURL) { rtspPtr in
                        serverInfo.address = addrPtr
                        serverInfo.serverInfoAppVersion = verPtr
                        serverInfo.serverInfoGfeVersion = gfePtr
                        serverInfo.rtspSessionUrl = rtspPtr
                        serverInfo.serverCodecModeSupport = params.serverCodecModeSupport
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
    }

    public func interruptConnection() {
        LiInterruptConnection()
    }

    public func stopConnection() {
        LiStopConnection()
    }

    private static func withOptionalCString<R>(_ string: String?, _ body: (UnsafePointer<CChar>?) -> R) -> R {
        if let string {
            return string.withCString { body($0) }
        }
        return body(nil)
    }
}

/// Serializes all moonlight-common-c lifecycle calls on one serial queue so
/// LiStopConnection never races with LiStartConnection and a new connection
/// never starts until the prior one has completely stopped.
public final class NativeConnectionCoordinator: @unchecked Sendable {
    private enum NativeState {
        case idle
        case starting
        case running
        case stopping
    }

    private let driver: any NativeConnectionDriver
    private let serialQueue = DispatchQueue(label: "com.patrickhere.starlight.nativeconnection")
    private let stateLock = NSLock()
    private var nativeState: NativeState = .idle
    private var stopRequestedDuringStart = false

    public init(driver: any NativeConnectionDriver = LimelightConnectionDriver()) {
        self.driver = driver
    }

    public func start(
        _ params: NativeStartParameters,
        onBeforeStart: @escaping @Sendable () -> Void,
        onCleanedUp: @escaping @Sendable () -> Void
    ) async -> Int32 {
        await withCheckedContinuation { continuation in
            serialQueue.async { [self] in
                let shouldStopStale: Bool = stateLock.withLock {
                    let needsStop = (nativeState == .running)
                    if needsStop {
                        nativeState = .stopping
                    }
                    return needsStop
                }
                if shouldStopStale {
                    driver.interruptConnection()
                    driver.stopConnection()
                    onCleanedUp()
                    stateLock.withLock {
                        nativeState = .idle
                    }
                }

                stateLock.withLock {
                    nativeState = .starting
                    stopRequestedDuringStart = false
                }
                onBeforeStart()

                let rc = driver.startConnection(params)

                var shouldStopImmediately = false
                stateLock.withLock {
                    if rc == 0 {
                        if stopRequestedDuringStart {
                            nativeState = .stopping
                            shouldStopImmediately = true
                        } else {
                            nativeState = .running
                        }
                    } else {
                        // moonlight-common-c cleans up via LiStopConnection internally on non-zero return.
                        nativeState = .idle
                        stopRequestedDuringStart = false
                    }
                }

                if rc != 0 {
                    onCleanedUp()
                } else if shouldStopImmediately {
                    driver.stopConnection()
                    onCleanedUp()
                    stateLock.withLock {
                        nativeState = .idle
                        stopRequestedDuringStart = false
                    }
                }

                continuation.resume(returning: rc)
            }
        }
    }

    public func stop(onCleanedUp: @escaping @Sendable () -> Void) async {
        // Signal interruption immediately outside the serial queue if a start or session is active.
        let shouldInterrupt: Bool = stateLock.withLock {
            switch nativeState {
            case .starting:
                stopRequestedDuringStart = true
                return true
            case .running:
                return true
            case .idle, .stopping:
                return false
            }
        }
        if shouldInterrupt {
            driver.interruptConnection()
        }

        await withCheckedContinuation { continuation in
            serialQueue.async { [self] in
                let mustStop: Bool = stateLock.withLock {
                    guard nativeState == .running else {
                        stopRequestedDuringStart = false
                        return false
                    }
                    nativeState = .stopping
                    return true
                }

                if mustStop {
                    driver.stopConnection()
                    onCleanedUp()
                    stateLock.withLock {
                        nativeState = .idle
                        stopRequestedDuringStart = false
                    }
                }
                continuation.resume()
            }
        }
    }
}

@MainActor
@Observable
public final class MoonlightSession {
    public private(set) var state: StreamLifecycleState = .idle
    public private(set) var stats = StreamStats()
    public private(set) var audioState: AudioPipelineState = .idle
    public private(set) var isConnectionPoor = false
    public private(set) var isRemoteOrTunnel = false
    public private(set) var connectedControllerCount = 0
    public private(set) var activePhysicalGamepadMask: UInt16 = 0
    public private(set) var lastControllerInputDate: Date?
    public private(set) var host: Host?
    public private(set) var app: StreamApp?

    private let httpClient: HostHTTPClient
    private let coordinator: NativeConnectionCoordinator
    private let videoDecoder = VideoDecoder()
    private let audioPipeline = AudioPipeline()
    private let controllerInput = GameControllerInput()
    private let hardwareInput = HardwareKeyboardMouseInput()
    public let onScreenGamepad: OnScreenGamepad

    private var activeSettings: StreamSettings = .default
    private var activeNativeSize: CGSize = CGSize(width: 1920, height: 1080)
    private var activeSafeAreaSize: CGSize?
    private var displaySupportsHDR = false
    private var statsTimer: Timer?
    private var isStopping = false
    private var activeTask: Task<Void, Never>?
    private var pendingStopTask: Task<Void, Never>?

    public init(
        httpClient: HostHTTPClient = HostHTTPClient(),
        driver: any NativeConnectionDriver = LimelightConnectionDriver(),
        controllerSink: any ControllerEventSink = LimelightControllerSink()
    ) {
        AppleCryptoBridge.register()
        self.httpClient = httpClient
        self.coordinator = NativeConnectionCoordinator(driver: driver)
        self.onScreenGamepad = OnScreenGamepad(sink: controllerSink)
        let input = controllerInput
        onScreenGamepad.onReservedSlotsChanged = { [weak input] mask in
            input?.setReservedSlots(mask)
        }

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

        controllerInput.onControllerCountChanged = { [weak self] count, mask in
            Task { @MainActor [weak self] in
                self?.connectedControllerCount = count
                self?.activePhysicalGamepadMask = mask
                self?.onScreenGamepad.setPhysicalMask(mask)
            }
        }

        controllerInput.onGamepadInputActivity = { [weak self] in
            Task { @MainActor [weak self] in
                self?.lastControllerInputDate = Date()
            }
        }
    }

    #if DEBUG
    public func enterDemoStreaming() {
        state = .streaming
    }
    #endif

    public func attach(displayLayer: AVSampleBufferDisplayLayer?) {
        videoDecoder.attach(displayLayer: displayLayer)
    }

    public func start(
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
        self.isRemoteOrTunnel = settings.networkMode == .remote || !HostAddress(address: host.address, port: 0).isLocal
        self.stats = StreamStats()
        self.state = isResume ? .reconnecting : .connecting(stage: "Starting \(app.title)…")

        videoDecoder.setFramePacing(settings.framePacing)
        controllerInput.configure(
            multiController: settings.multiController,
            swapABXY: settings.swapABXYButtons
        )
        onScreenGamepad.setMultiController(settings.multiController)

        let priorStop = pendingStopTask
        activeTask = Task { [weak self] in
            await priorStop?.value
            guard let self, !Task.isCancelled, !self.isStopping else { return }
            await self.runConnectFlow(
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

    public func resumeAfterBackground() {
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

    public func restart(settings: StreamSettings, nativeSize: CGSize, safeAreaSize: CGSize?) {
        guard state == .streaming, let host, let app else { return }
        isStopping = true
        activeTask?.cancel()
        activeTask = nil
        stopStatsTimer()
        onScreenGamepad.connectionDidStop()
        controllerInput.stop()
        hardwareInput.stop()
        pendingStopTask = Task { [coordinator] in
            await coordinator.stop {
                MoonlightCallbackRegistry.shared.clear()
            }
        }
        start(
            host: host,
            app: app,
            settings: settings,
            nativeSize: nativeSize,
            safeAreaSize: safeAreaSize,
            displaySupportsHDR: displaySupportsHDR,
            isResume: true
        )
    }

    public func retryAudio() {
        _ = audioPipeline.retryAudio()
    }

    public func disconnect() {
        isStopping = true
        activeTask?.cancel()
        activeTask = nil
        stopStatsTimer()
        onScreenGamepad.connectionDidStop()
        controllerInput.stop()
        hardwareInput.stop()

        pendingStopTask = Task { [weak self] in
            guard let self else { return }
            await self.coordinator.stop {
                MoonlightCallbackRegistry.shared.clear()
            }
            self.state = .ended(nil)
        }
    }

    public func disconnectAndWait() async {
        disconnect()
        await pendingStopTask?.value
    }

    public func quitAppAndDisconnect() async -> StreamError? {
        isStopping = true
        activeTask?.cancel()
        activeTask = nil
        stopStatsTimer()
        onScreenGamepad.connectionDidStop()
        controllerInput.stop()
        hardwareInput.stop()

        let stopTask = Task { [coordinator] in
            await coordinator.stop {
                MoonlightCallbackRegistry.shared.clear()
            }
        }
        pendingStopTask = stopTask
        await stopTask.value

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

    public func handleDidEnterBackground() {
        switch state {
        case .streaming, .connecting, .reconnecting:
            isStopping = true
            activeTask?.cancel()
            activeTask = nil
            stopStatsTimer()
            onScreenGamepad.connectionDidStop()
            controllerInput.stop()
            hardwareInput.stop()
            state = .pausedForResume

            let bgTask = BackgroundExecution.begin(name: "StarlightStopStream")
            pendingStopTask = Task { [coordinator] in
                await coordinator.stop {
                    MoonlightCallbackRegistry.shared.clear()
                }
                bgTask.end()
            }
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
            var resolvedHost = host
            if resolvedHost.endpoints.count > 1 {
                let resolved = try await httpClient.fetchServerInfoResolved(host: resolvedHost, useHTTPS: true)
                resolvedHost = resolvedHost.using(resolved.endpoint)
                if resolvedHost.appVersion?.isEmpty != false {
                    resolvedHost.appVersion = resolved.info.appVersion
                    resolvedHost.gfeVersion = resolved.info.gfeVersion
                    resolvedHost.serverCodecModeSupport = resolved.info.serverCodecModeSupport
                }
            } else if resolvedHost.appVersion?.isEmpty != false {
                let info = try await httpClient.fetchServerInfo(host: resolvedHost, useHTTPS: true)
                resolvedHost.appVersion = info.appVersion
                resolvedHost.gfeVersion = info.gfeVersion
                resolvedHost.serverCodecModeSupport = info.serverCodecModeSupport
            }
            guard let appVersion = resolvedHost.appVersion, !appVersion.isEmpty else {
                throw StreamError.invalidResponse("missing host appVersion")
            }

            let capabilities = HardwareVideoCapabilities.current(displaySupportsHDR: displaySupportsHDR)
            let negotiated = VideoCodecNegotiator.negotiate(settings: settings, capabilities: capabilities)
            videoDecoder.setColorRange(fullRange: negotiated.colorRange == Int32(COLOR_RANGE_FULL))

            let riKey = try PairingCrypto.generateRandomBytes(count: 16)
            let riKeyHex = PairingCrypto.hexEncode(riKey).uppercased()
            let riKeyId = UInt32.random(in: 1...UInt32(Int32.max))

            let launchResult = try await httpClient.launchOrResumeApp(
                host: resolvedHost,
                appId: app.id,
                settings: settings,
                nativeSize: nativeSize,
                safeAreaSize: safeAreaSize,
                hdrRequested: negotiated.hdrRequested,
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
            stats.width = dims.width
            stats.height = dims.height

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
                        self.onScreenGamepad.connectionDidStart()
                        self.controllerInput.start()
                        #if !os(macOS)
                        self.hardwareInput.start()
                        #endif
                        self.startStatsTimer()
                    }
                },
                onTerminated: { [weak self] error in
                    Task { @MainActor [weak self] in
                        guard let self, !self.isStopping else { return }
                        self.stopStatsTimer()
                        self.onScreenGamepad.connectionDidStop()
                        self.controllerInput.stop()
                        self.hardwareInput.stop()
                        // Upstream requires LiStopConnection after connectionTerminated to join threads and clean up state.
                        let stopTask = Task { [coordinator = self.coordinator] in
                            await coordinator.stop {
                                MoonlightCallbackRegistry.shared.clear()
                            }
                        }
                        self.pendingStopTask = stopTask
                        await stopTask.value
                        self.state = .ended(error)
                    }
                },
                onConnectionStatus: { [weak self] isPoor in
                    Task { @MainActor [weak self] in
                        self?.isConnectionPoor = isPoor
                    }
                }
            )

            let network = await StreamNetworkPolicy.profile(mode: settings.networkMode) {
                await StreamPathProbe.isVPNActive()
            }
            self.isRemoteOrTunnel = network.streamingRemotely == Int32(STREAM_CFG_REMOTE)
                || !HostAddress(address: resolvedHost.address, port: 0).isLocal

            let startParams = NativeStartParameters(
                address: resolvedHost.address,
                appVersion: appVersion,
                gfeVersion: resolvedHost.gfeVersion,
                rtspSessionURL: launchResult.sessionURL,
                serverCodecModeSupport: resolvedHost.serverCodecModeSupport > 0
                    ? Int32(resolvedHost.serverCodecModeSupport)
                    : Int32(SCM_H264),
                width: Int32(dims.width),
                height: Int32(dims.height),
                fps: Int32(settings.fps.rawValue),
                bitrateKbps: Int32(settings.resolvedBitrateKbps(width: dims.width, height: dims.height)),
                audioConfiguration: settings.audioChannels.moonlightAudioConfiguration,
                supportedVideoFormats: negotiated.supportedVideoFormats,
                colorSpace: negotiated.colorSpace,
                colorRange: negotiated.colorRange,
                encryptionFlags: Int32(ENCFLG_AUDIO),
                riKey: riKey,
                riKeyId: riKeyId,
                network: network
            )

            let startStatus = await coordinator.start(
                startParams,
                onBeforeStart: {
                    MoonlightCallbackRegistry.shared.install(bridgeTarget)
                },
                onCleanedUp: {
                    MoonlightCallbackRegistry.shared.clear()
                }
            )

            if startStatus != 0 && !isStopping {
                let reported = MoonlightCallbackRegistry.shared.lastStageError
                    ?? StreamError.streamEnded(reason: "Connection failed (error \(startStatus)).")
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

    private func startStatsTimer() {
        stopStatsTimer()
        statsTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            var rtt: UInt32 = 0
            var variance: UInt32 = 0
            let hasRTT = LiGetEstimatedRttInfo(&rtt, &variance)
            let idrRequests = MoonlightCallbackRegistry.shared.idrRequests
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.stats.idrRequests = idrRequests
                if hasRTT {
                    self.stats.networkRTTMs = Int(rtt)
                }
            }
        }
    }

    private func stopStatsTimer() {
        statsTimer?.invalidate()
        statsTimer = nil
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
    private var idrRequestCount = 0
    private var logBridgeInstalled = false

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

    var idrRequests: Int {
        lock.withLock { idrRequestCount }
    }

    func install(_ bridge: MoonlightCallbackBridge) {
        lock.withLock {
            activeBridge = bridge
            stageError = nil
            idrRequestCount = 0
        }
    }

    func installLogBridgeIfNeeded() {
        let shouldInstall = lock.withLock { () -> Bool in
            if logBridgeInstalled { return false }
            logBridgeInstalled = true
            return true
        }
        guard shouldInstall else { return }
        starlight_set_log_bridge { rawMessage in
            guard let rawMessage else { return }
            let message = String(cString: rawMessage)
            MoonlightCallbackRegistry.shared.recordLogMessage(message)
        }
    }

    func recordLogMessage(_ message: String) {
        if MoonlightLogParser.isIdrRequestSent(message) {
            lock.withLock { idrRequestCount += 1 }
        }
        #if DEBUG
        fputs(message, stdout)
        #endif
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

    static func makeVideoCallbacks(capabilities: Int32 = Int32(CAPABILITY_DIRECT_SUBMIT)) -> DECODER_RENDERER_CALLBACKS {
        var callbacks = DECODER_RENDERER_CALLBACKS()
        LiInitializeVideoCallbacks(&callbacks)
        callbacks.capabilities = capabilities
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
