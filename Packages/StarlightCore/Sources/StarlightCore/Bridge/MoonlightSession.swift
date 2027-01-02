import AVFoundation
import CoreGraphics
import Foundation
import Observation
#if canImport(UIKit)
import UIKit
#endif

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
    public private(set) var isInputCaptured = true
    public private(set) var backgroundMode: StreamBackgroundMode = .foreground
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
    private let pipController = StreamPictureInPictureController()
    public let onScreenGamepad: OnScreenGamepad

    private var activeSettings: StreamSettings = .default
    private var activeNativeSize: CGSize = CGSize(width: 1920, height: 1080)
    private var activeSafeAreaSize: CGSize?
    private var displaySupportsHDR = false
    private var externalDisplayActive = false
    private var sceneIsForeground = true
    private var isDemoSession = false
    private var wasInputCapturedBeforeBackground = true
    private var statsTimer: Timer?
    private var lastRTPSample: (counters: RTPCounters, time: CFAbsoluteTime)?
    private var isStopping = false
    private var activeTask: Task<Void, Never>?
    private var pendingStopTask: Task<Void, Never>?
    private var pipHandoffTask: Task<Void, Never>?
    private var gracePeriodTask: Task<Void, Never>?
    #if canImport(UIKit)
    private var graceBackgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    #endif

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
                self.stats.hostLatencyMs = snapshot.hostLatencyMs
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

        hardwareInput.onCaptureChange = { [weak self] captured in
            Task { @MainActor [weak self] in
                self?.applyInputCaptured(captured)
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

        pipController.onPiPWillStart = { [weak self] in
            self?.enterPictureInPictureMode()
        }
        pipController.onPiPDidStart = { [weak self] in
            self?.enterPictureInPictureMode()
        }
        pipController.onPiPFailedToStart = { [weak self] in
            self?.handlePiPRefused()
        }
        pipController.onPiPRestoreRequested = { [weak self] in
            self?.resumeFromBackgroundOrPiP()
        }
        pipController.onPiPDidStop = { [weak self] wasRestoring in
            self?.handlePiPDidStop(wasRestoring: wasRestoring)
        }
    }

    public func enterDemoStreaming(width: Int = 0, height: Int = 0) {
        isDemoSession = true
        stats.width = width
        stats.height = height
        stats.codecName = "HEVC"
        stats.renderedFPS = 60
        stats.receivedFPS = 60
        stats.decodeLatencyMs = 2.4
        stats.hostLatencyMs = 3.1
        stats.bitrateKbps = 20_000
        stats.networkRTTMs = 4
        stats.networkRTTVarianceMs = 1
        stats.totalFrames = 3600
        stats.idrRequests = 1
        stats.audioActive = true
        state = .streaming
    }

    #if DEBUG
    public func enterDemoEnded(_ error: StreamError?, isRemoteOrTunnel: Bool = false) {
        isDemoSession = true
        self.isRemoteOrTunnel = isRemoteOrTunnel
        state = .ended(error)
    }
    #endif

    public func attach(displayLayer: AVSampleBufferDisplayLayer?) {
        videoDecoder.attach(displayLayer: displayLayer)
        if !isDemoSession {
            pipController.attach(displayLayer: displayLayer)
            syncPiPConfiguration()
        }
    }

    public func setExternalDisplayActive(_ active: Bool) {
        guard externalDisplayActive != active else { return }
        externalDisplayActive = active
        syncPiPConfiguration()
    }

    public func updateBackgroundSettings(pipEnabled: Bool, gracePeriod: BackgroundGracePeriod) {
        activeSettings.enablePictureInPicture = pipEnabled
        activeSettings.backgroundGracePeriod = gracePeriod
        syncPiPConfiguration()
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
        self.isDemoSession = false
        self.backgroundMode = .foreground
        self.pipHandoffTask?.cancel()
        self.pipHandoffTask = nil
        cancelGracePeriod()
        videoDecoder.setRenderingPaused(false)
        self.isConnectionPoor = false
        let initialProfile: StreamNetworkProfile = settings.networkMode == .remote ? .tunnel : .lan
        self.isRemoteOrTunnel = StreamEncryptionPolicy.isRemote(network: initialProfile, hostAddress: host.address)
        self.stats = StreamStats()
        self.lastRTPSample = nil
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
        if isDemoSession, state == .streaming {
            let size = settings.dimensions(nativeSize: nativeSize, safeAreaSize: safeAreaSize ?? nativeSize)
            stats.width = size.width
            stats.height = size.height
            return
        }
        guard state == .streaming, let host, let app else { return }
        isStopping = true
        activeTask?.cancel()
        activeTask = nil
        pipHandoffTask?.cancel()
        pipHandoffTask = nil
        cancelGracePeriod()
        backgroundMode = .foreground
        videoDecoder.setRenderingPaused(false)
        pipController.teardown()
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
        pipHandoffTask?.cancel()
        pipHandoffTask = nil
        cancelGracePeriod()
        backgroundMode = .foreground
        videoDecoder.setRenderingPaused(false)
        pipController.teardown()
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
        pipHandoffTask?.cancel()
        pipHandoffTask = nil
        cancelGracePeriod()
        backgroundMode = .foreground
        videoDecoder.setRenderingPaused(false)
        pipController.teardown()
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
        sceneIsForeground = false
        guard !isDemoSession else { return }

        let isConnecting: Bool
        switch state {
        case .connecting, .reconnecting:
            isConnecting = true
        default:
            isConnecting = false
        }

        let action = StreamBackgroundPolicy.onDidEnterBackground(
            isStreaming: state == .streaming,
            isConnecting: isConnecting,
            pipEnabled: activeSettings.enablePictureInPicture,
            pipSupported: pipController.isSupported,
            isPiPActive: pipController.isActive,
            isPiPPossible: pipController.isPossible,
            externalDisplayActive: externalDisplayActive,
            gracePeriod: activeSettings.backgroundGracePeriod
        )

        switch action {
        case .keepForeground:
            break
        case .enterPictureInPicture:
            enterPictureInPictureMode()
        case .waitForAutomaticPiP:
            pipHandoffTask?.cancel()
            pipHandoffTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(StreamBackgroundPolicy.automaticPiPHandoffTimeout))
                guard !Task.isCancelled, let self else { return }
                if !self.sceneIsForeground && self.state == .streaming && !self.pipController.isActive && self.backgroundMode != .pictureInPicture {
                    self.handlePiPRefused()
                }
            }
        case .enterGracePeriod(let seconds):
            enterGracePeriodMode(seconds: seconds)
        case .disconnectImmediately:
            stopForImmediateBackgroundPause()
        case .resumeForeground, .disconnectAfterGrace, .disconnectFromPiPClose:
            break
        }
    }

    public func handleDidBecomeActive() {
        sceneIsForeground = true
        pipHandoffTask?.cancel()
        pipHandoffTask = nil

        let action = StreamBackgroundPolicy.onReturnToForeground(mode: backgroundMode)
        if action == .resumeForeground {
            if pipController.isActive {
                pipController.stopForForegroundRestore()
            }
            resumeFromBackgroundOrPiP()
        }
    }

    private func syncPiPConfiguration() {
        guard !isDemoSession else { return }
        pipController.updateState(
            isStreaming: state == .streaming,
            pipEnabled: activeSettings.enablePictureInPicture,
            externalDisplayActive: externalDisplayActive
        )
    }

    private func enterPictureInPictureMode() {
        pipHandoffTask?.cancel()
        pipHandoffTask = nil
        cancelGracePeriod()
        guard state == .streaming else { return }
        if backgroundMode == .foreground {
            wasInputCapturedBeforeBackground = isInputCaptured
        }
        backgroundMode = .pictureInPicture
        videoDecoder.setRenderingPaused(false)
        let inputPolicy = StreamBackgroundPolicy.inputPolicy(
            mode: .pictureInPicture,
            hasPhysicalController: connectedControllerCount > 0
        )
        if !inputPolicy.allowOnScreenGamepad {
            onScreenGamepad.connectionDidStop()
        }
        if !inputPolicy.allowHardwareKeyboardMouse {
            setInputCaptured(false)
        }
        if !inputPolicy.allowPhysicalController {
            controllerInput.stop()
        }
    }

    private func handlePiPRefused() {
        pipHandoffTask?.cancel()
        pipHandoffTask = nil
        let action = StreamBackgroundPolicy.onPiPRefused(
            isInBackground: !sceneIsForeground,
            isStreaming: state == .streaming,
            gracePeriod: activeSettings.backgroundGracePeriod
        )
        switch action {
        case .enterGracePeriod(let seconds):
            enterGracePeriodMode(seconds: seconds)
        case .disconnectImmediately:
            stopForImmediateBackgroundPause()
        default:
            break
        }
    }

    private func handlePiPDidStop(wasRestoring: Bool) {
        let action = StreamBackgroundPolicy.onPiPStopped(
            wasRestoring: wasRestoring,
            sceneIsForeground: sceneIsForeground
        )
        switch action {
        case .resumeForeground:
            resumeFromBackgroundOrPiP()
        case .disconnectFromPiPClose:
            disconnect()
        default:
            break
        }
    }

    private func enterGracePeriodMode(seconds: TimeInterval) {
        pipHandoffTask?.cancel()
        pipHandoffTask = nil
        cancelGracePeriod()
        guard state == .streaming else { return }

        if backgroundMode == .foreground {
            wasInputCapturedBeforeBackground = isInputCaptured
        }
        backgroundMode = .gracePeriod
        videoDecoder.setRenderingPaused(true)
        onScreenGamepad.connectionDidStop()
        setInputCaptured(false)
        controllerInput.stop()

        #if canImport(UIKit)
        graceBackgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "StarlightBackgroundGrace") { [weak self] in
            Task { @MainActor [weak self] in
                self?.handleGracePeriodExpired()
            }
        }
        #endif

        gracePeriodTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            let action = StreamBackgroundPolicy.onGracePeriodExpired(isPiPActive: self.pipController.isActive)
            if action == .disconnectAfterGrace {
                self.handleGracePeriodExpired()
            }
        }
    }

    private func cancelGracePeriod() {
        gracePeriodTask?.cancel()
        gracePeriodTask = nil
        #if canImport(UIKit)
        if graceBackgroundTaskID != .invalid {
            UIApplication.shared.endBackgroundTask(graceBackgroundTaskID)
            graceBackgroundTaskID = .invalid
        }
        #endif
    }

    private func handleGracePeriodExpired() {
        cancelGracePeriod()
        guard state == .streaming else { return }
        backgroundMode = .endedAfterGrace
        videoDecoder.setRenderingPaused(false)
        isStopping = true
        activeTask?.cancel()
        activeTask = nil
        stopStatsTimer()
        onScreenGamepad.connectionDidStop()
        controllerInput.stop()
        hardwareInput.stop()
        pipController.teardown()

        let bgTask = BackgroundExecution.begin(name: "StarlightGraceDisconnect")
        pendingStopTask = Task { [weak self] in
            guard let self else {
                bgTask.end()
                return
            }
            await self.coordinator.stop {
                MoonlightCallbackRegistry.shared.clear()
            }
            self.state = .ended(.streamEnded(reason: "Disconnected after staying in the background."))
            bgTask.end()
        }
    }

    private func resumeFromBackgroundOrPiP() {
        pipHandoffTask?.cancel()
        pipHandoffTask = nil
        cancelGracePeriod()
        guard state == .streaming, backgroundMode != .foreground else { return }
        let wasGrace = (backgroundMode == .gracePeriod)
        backgroundMode = .foreground
        if wasGrace {
            videoDecoder.setRenderingPaused(false)
        }
        onScreenGamepad.connectionDidStart()
        controllerInput.start()
        if wasInputCapturedBeforeBackground {
            setInputCaptured(true)
        }
        if audioState.isDegraded {
            _ = audioPipeline.retryAudio()
        }
        syncPiPConfiguration()
    }

    private func stopForImmediateBackgroundPause() {
        pipHandoffTask?.cancel()
        pipHandoffTask = nil
        cancelGracePeriod()
        backgroundMode = .foreground
        videoDecoder.setRenderingPaused(false)
        pipController.teardown()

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
            videoDecoder.setHDRRequested(negotiated.hdrRequested)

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

            let dims = settings.dimensions(nativeSize: nativeSize, safeAreaSize: safeAreaSize)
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
                        self.backgroundMode = .foreground
                        self.onScreenGamepad.connectionDidStart()
                        self.controllerInput.start()
                        #if !os(macOS)
                        self.hardwareInput.start()
                        #endif
                        self.applyInputCaptured(true)
                        self.syncPiPConfiguration()
                        self.startStatsTimer()
                    }
                },
                onTerminated: { [weak self] error in
                    Task { @MainActor [weak self] in
                        guard let self, !self.isStopping else { return }
                        self.stopStatsTimer()
                        self.pipHandoffTask?.cancel()
                        self.pipHandoffTask = nil
                        self.cancelGracePeriod()
                        self.backgroundMode = .foreground
                        self.videoDecoder.setRenderingPaused(false)
                        self.pipController.teardown()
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
            self.isRemoteOrTunnel = StreamEncryptionPolicy.isRemote(network: network, hostAddress: resolvedHost.address)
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
                encryptionFlags: StreamEncryptionPolicy.flags(network: network, hostAddress: resolvedHost.address),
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

    public func setInputCaptured(_ captured: Bool) {
        hardwareInput.setCaptured(captured)
        applyInputCaptured(captured)
    }

    private func applyInputCaptured(_ captured: Bool) {
        guard isInputCaptured != captured else { return }
        isInputCaptured = captured
        NotificationCenter.default.post(name: .streamInputCaptureDidChange, object: nil, userInfo: ["captured": captured])
    }

    private func startStatsTimer() {
        stopStatsTimer()
        lastRTPSample = nil
        statsTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            var rtt: UInt32 = 0
            var variance: UInt32 = 0
            let hasRTT = LiGetEstimatedRttInfo(&rtt, &variance)
            let counters = Self.readRTPCounters()
            let idrRequests = MoonlightCallbackRegistry.shared.idrRequests
            let now = CFAbsoluteTimeGetCurrent()
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.stats.idrRequests = idrRequests
                if hasRTT {
                    self.stats.networkRTTMs = Int(rtt)
                    self.stats.networkRTTVarianceMs = Int(variance)
                }
                if let last = self.lastRTPSample {
                    let window = RTPWindow(from: last.counters, to: counters, seconds: now - last.time)
                    self.stats.bitrateKbps = window.bitrateKbps
                    self.stats.audioLossPercent = window.audioLossPercent
                    self.stats.audioRecoveredPackets = window.audioRecoveredPackets
                    self.stats.audioOutOfSequencePackets = window.audioOutOfSequencePackets
                }
                self.lastRTPSample = (counters, now)
            }
        }
    }

    nonisolated private static func readRTPCounters() -> RTPCounters {
        var video = RTP_VIDEO_STATS()
        var audio = RTP_AUDIO_STATS()
        LiGetRTPVideoStats(&video)
        LiGetRTPAudioStats(&audio)
        return RTPCounters(
            videoBytes: video.byteCountReceived,
            audioPackets: audio.packetCountAudio,
            audioFecRecovered: audio.packetCountFecRecovered,
            audioFecFailed: audio.packetCountFecFailed,
            audioOutOfSequence: audio.packetCountOOS
        )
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
        lock.lock()
        defer { lock.unlock() }
        return idrRequestCount
    }

    func install(_ bridge: MoonlightCallbackBridge) {
        lock.lock()
        activeBridge = bridge
        stageError = nil
        idrRequestCount = 0
        lock.unlock()
    }

    func installLogBridgeIfNeeded() {
        let shouldInstall: Bool
        lock.lock()
        if logBridgeInstalled {
            shouldInstall = false
        } else {
            logBridgeInstalled = true
            shouldInstall = true
        }
        lock.unlock()
        guard shouldInstall else { return }
        starlight_set_log_bridge { rawMessage in
            guard let rawMessage else { return }
            let message = String(cString: rawMessage)
            MoonlightCallbackRegistry.shared.recordLogMessage(message)
        }
    }

    func recordLogMessage(_ message: String) {
        if MoonlightLogParser.isIdrRequestSent(message) {
            lock.lock()
            idrRequestCount += 1
            lock.unlock()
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
        callbacks.setAdaptiveTriggers = { controllerNumber, eventFlags, typeLeft, typeRight, left, right in
            let size = Int(DS_EFFECT_PAYLOAD_SIZE)
            MoonlightCallbackRegistry.shared.bridge?.controllerInput.setAdaptiveTriggers(
                controllerNumber: controllerNumber,
                eventFlags: eventFlags,
                typeLeft: typeLeft,
                typeRight: typeRight,
                left: left.map { Array(UnsafeBufferPointer(start: $0, count: size)) } ?? [],
                right: right.map { Array(UnsafeBufferPointer(start: $0, count: size)) } ?? []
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
