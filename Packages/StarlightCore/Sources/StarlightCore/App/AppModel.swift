import AppIntents
import CoreGraphics
import Foundation
import ImageIO
import Observation
#if canImport(UIKit)
import UIKit
#endif

public struct ActiveStreamContext: Identifiable, Equatable {
    public let id = UUID()
    public let host: Host
    public let app: StreamApp
    public let isResume: Bool
    public var ownerWindowID: UUID? = nil

    public init(host: Host, app: StreamApp, isResume: Bool, ownerWindowID: UUID? = nil) {
        self.host = host
        self.app = app
        self.isResume = isResume
        self.ownerWindowID = ownerWindowID
    }
}

public struct PendingAppSwitch: Identifiable, Equatable {
    public let id = UUID()
    public let host: Host
    public let app: StreamApp
    public let runningTitle: String
    public var requestingWindowID: UUID? = nil

    public init(host: Host, app: StreamApp, runningTitle: String, requestingWindowID: UUID? = nil) {
        self.host = host
        self.app = app
        self.runningTitle = runningTitle
        self.requestingWindowID = requestingWindowID
    }
}

public struct PendingStreamReplacement: Identifiable, Equatable {
    public let id = UUID()
    public let current: StreamSummary
    public let targetHost: Host
    public let targetApp: StreamApp
    public let requestingWindowID: UUID?

    public init(current: StreamSummary, targetHost: Host, targetApp: StreamApp, requestingWindowID: UUID?) {
        self.current = current
        self.targetHost = targetHost
        self.targetApp = targetApp
        self.requestingWindowID = requestingWindowID
    }
}

public struct PendingRouteLaunch: Identifiable, Equatable {
    public let id = UUID()
    public let host: Host
    public let app: StreamApp
    public let windowID: UUID?

    public init(host: Host, app: StreamApp, windowID: UUID? = nil) {
        self.host = host
        self.app = app
        self.windowID = windowID
    }
}

public struct PendingRouteSwitch: Identifiable, Equatable {
    public let id = UUID()
    public let host: Host
    public let app: StreamApp
    public let runningTitle: String

    public init(host: Host, app: StreamApp, runningTitle: String) {
        self.host = host
        self.app = app
        self.runningTitle = runningTitle
    }
}

public struct PendingRouteReplacement: Identifiable, Equatable {
    public let id = UUID()
    public let activeStream: ActiveStreamContext
    public let targetHost: Host
    public let targetApp: StreamApp
    public let quitsActiveHostApp: Bool
    public let quitsTargetHostAppTitle: String?

    public init(
        activeStream: ActiveStreamContext,
        targetHost: Host,
        targetApp: StreamApp,
        quitsActiveHostApp: Bool,
        quitsTargetHostAppTitle: String?
    ) {
        self.activeStream = activeStream
        self.targetHost = targetHost
        self.targetApp = targetApp
        self.quitsActiveHostApp = quitsActiveHostApp
        self.quitsTargetHostAppTitle = quitsTargetHostAppTitle
    }
}

@MainActor
@Observable
public final class AppModel {
    public var hosts: [Host] = []
    public var selectedHostID: UUID?
    public var settings: StreamSettings
    public private(set) var currentScene: StreamSceneMetrics?
    public var hasHinge = false
    public private(set) var lastSeenScenes: [StreamScreen: StreamSceneMetrics] = [:]
    public var maxDisplayFPS: Int = 120
    public var displaySupportsHDR: Bool = true

    public var appsByHostID: [UUID: [StreamApp]] = [:]
    public var hiddenAppIDsByHostID: [UUID: Set<Int>] = [:]
    public var boxArtByKey: [String: CGImage] = [:]
    public var loadingAppsHostIDs: Set<UUID> = []
    public var refreshingHosts = false

    public var isShowingAddHost = false
    public var isShowingSettings = false
    public var pairingTargetHost: Host?
    public var hostPendingRename: Host?
    public var renameHostDraft = ""
    public var activeStream: ActiveStreamContext? {
        didSet {
            if let activeStream {
                if streamDisplayTarget == .window(nil) || activeStream.id != oldValue?.id {
                    streamDisplayTarget = .window(activeStream.ownerWindowID)
                }
            } else {
                streamDisplayTarget = .window(nil)
            }
        }
    }
    public var pendingSwitch: PendingAppSwitch?
    public var pendingStreamReplacement: PendingStreamReplacement?
    public var pendingRouteSwitch: PendingRouteSwitch?
    public var pendingRouteLaunch: PendingRouteLaunch?
    public var pendingRouteReplacement: PendingRouteReplacement?
    public var bannerError: StreamError?
    public var statusNotice: String?

    public private(set) var openWindowIDs: [UUID] = []
    public private(set) var activeWindowID: UUID?
    public var modalWindowID: UUID?
    public private(set) var activeSession: MoonlightSession?
    private var activeSessionContextID: UUID?
    public var streamDisplayTarget: StreamDisplayTarget = .window(nil)
    public private(set) var externalDisplay: ExternalDisplayDescriptor?
    public let isPadDevice: Bool
    private var hasBootstrapped = false

    public static var deviceIsPad: Bool {
        #if canImport(UIKit)
        UIDevice.current.userInterfaceIdiom == .pad
        #else
        false
        #endif
    }

    public var shortcutContext: KeyboardShortcutContext {
        KeyboardShortcutContext(
            streamActive: activeStream != nil,
            addHostShowing: isShowingAddHost,
            settingsShowing: isShowingSettings,
            pairingShowing: pairingTargetHost != nil
        )
    }

    public var isRunningNetworkTest = false
    public var networkTestResult: NetworkTestResult?

    public let discovery = HostDiscovery()
    public let identityStore: ClientIdentityStore
    public let httpClient: HostHTTPClient
    public let pairingService: PairingService

    private let settingsStore: SettingsStore
    private let cloudSync: CloudSyncStore
    private let stunLookup: any StunExternalAddressLookup
    private let pathProbe: @Sendable () async -> StreamPathSnapshot
    @ObservationIgnored nonisolated(unsafe) private var cloudObserver: NSObjectProtocol?
    private var inFlightBoxArtKeys: Set<String> = []
    private var inFlightStunHostIDs: Set<UUID> = []
    private var lastPathNetworkKeyByHostID: [UUID: String] = [:]
    public private(set) var demoMode = false
    public private(set) var demoStream = false
    public private(set) var demoRefused = false
    public private(set) var demoPortsBlocked = false
    public private(set) var demoEditControls = false
    public private(set) var demoOpenURL: URL?
    public private(set) var demoVideoAspect: CGFloat = 16.0 / 9.0
    public private(set) var demoStreamPixels = CGSize(width: 1920, height: 1080)
    public private(set) var demoRailRevealed = false
    public private(set) var demoRailTucked = false
    public private(set) var demoListing = false
    public private(set) var demoStreamFrame: CGImage?

    public init(
        settingsStore: SettingsStore = SettingsStore(),
        identityStore: ClientIdentityStore = ClientIdentityStore(),
        transport: any HostTransport = NWHostTransport(),
        isPadDevice: Bool = AppModel.deviceIsPad,
        stunLookup: any StunExternalAddressLookup = LimelightStunClient(),
        pathProbe: @escaping @Sendable () async -> StreamPathSnapshot = { await StreamPathProbe.currentPath() },
        cloudBacking: any CloudKeyValueBacking = UbiquitousKeyValueBacking()
    ) {
        AppleCryptoBridge.register()
        self.settingsStore = settingsStore
        self.cloudSync = CloudSyncStore(backing: cloudBacking, settingsStore: settingsStore)
        self.identityStore = identityStore
        self.isPadDevice = isPadDevice
        self.stunLookup = stunLookup
        self.pathProbe = pathProbe
        self.httpClient = HostHTTPClient(transport: transport, identityStore: identityStore)
        self.pairingService = PairingService(client: self.httpClient, identityStore: identityStore)
        self.settings = settingsStore.loadSettings()
        self.hosts = settingsStore.loadHosts()
        self.appsByHostID = settingsStore.loadCachedApps()
        self.hiddenAppIDsByHostID = settingsStore.loadHiddenApps()
        self.lastSeenScenes = settingsStore.loadScenes()
    }

    deinit {
        if let cloudObserver {
            NotificationCenter.default.removeObserver(cloudObserver)
        }
    }

    public func startCloudSync() {
        guard !demoMode else { return }
        if cloudObserver == nil {
            cloudObserver = NotificationCenter.default.addObserver(
                forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                object: NSUbiquitousKeyValueStore.default,
                queue: .main
            ) { [weak self] notification in
                let reason = notification.userInfo?[NSUbiquitousKeyValueStoreChangeReasonKey] as? Int
                if reason == NSUbiquitousKeyValueStoreQuotaViolationChange {
                    return
                }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.identityStore.invalidateCache()
                    self.syncWithCloud()
                }
            }
        }
        syncWithCloud()
    }

    public func syncWithCloud(now: Date = Date()) {
        guard !demoMode, settings.iCloudSyncEnabled else { return }
        guard let merged = cloudSync.syncNow(
            localHosts: hosts,
            localSettings: settings,
            localClientUniqueId: identityStore.loadExistingUniqueId(),
            localClientCert: identityStore.loadExistingCertFingerprint(),
            now: now
        ) else {
            return
        }

        if merged.hosts != hosts {
            let survivingIDs = Set(merged.hosts.map(\.id))
            let removedIDs = hosts.map(\.id).filter { !survivingIDs.contains($0) }
            hosts = merged.hosts
            settingsStore.saveHosts(hosts)
            if !removedIDs.isEmpty {
                for removedID in removedIDs {
                    appsByHostID.removeValue(forKey: removedID)
                    hiddenAppIDsByHostID.removeValue(forKey: removedID)
                    lastPathNetworkKeyByHostID.removeValue(forKey: removedID)
                }
                settingsStore.saveCachedApps(appsByHostID)
                settingsStore.saveHiddenApps(hiddenAppIDsByHostID)
            }
            if let selectedHostID, !survivingIDs.contains(selectedHostID) {
                self.selectedHostID = hosts.first?.id
            }
            refreshShortcutParametersIfNeeded()
        }

        if merged.settings != settings {
            var clamped = merged.settings
            clamped.clamp()
            settings = clamped
            settingsStore.saveSettings(clamped)
        }
    }

    private func persistHosts(removedHostIDs: [UUID] = []) {
        guard !demoMode else { return }
        settingsStore.saveHosts(hosts)
        cloudSync.recordLocalHostsChanged(
            hosts: hosts,
            removedHostIDs: removedHostIDs,
            localClientUniqueId: identityStore.loadExistingUniqueId(),
            localClientCert: identityStore.loadExistingCertFingerprint(),
            syncEnabled: settings.iCloudSyncEnabled
        )
    }

    public var selectedHost: Host? {
        guard let selectedHostID else { return nil }
        return hosts.first(where: { $0.id == selectedHostID })
    }

    public var clientUniqueIdPreview: String {
        if demoMode { return "Demo" }
        return (try? identityStore.loadOrCreate().uniqueId) ?? "Unavailable"
    }

    public func updateSettings(_ newSettings: StreamSettings) {
        let wasSyncEnabled = settings.iCloudSyncEnabled
        var clamped = newSettings
        clamped.clamp()
        settings = clamped
        guard !demoMode else { return }
        settingsStore.saveSettings(clamped)
        if !wasSyncEnabled && clamped.iCloudSyncEnabled {
            syncWithCloud()
        } else {
            cloudSync.recordLocalSettingsChanged(clamped, syncEnabled: clamped.iCloudSyncEnabled)
        }
    }

    public func updateControlLayoutConfig(_ config: OnScreenControlsConfiguration) {
        var clamped = config
        clamped.clamp()
        settings.controlLayoutConfig = clamped
        guard !demoMode else { return }
        var persisted = settingsStore.loadSettings()
        persisted.controlLayoutConfig = clamped
        settingsStore.saveSettings(persisted)
    }

    public func updateDuoPosePreset(
        for key: DuoPosePresetKey,
        deckMode: StreamDeckMode? = nil,
        touchMode: TouchInputMode? = nil,
        wholeScreen: Bool? = nil
    ) {
        settings.duoPosePresets.update(deckMode: deckMode, touchMode: touchMode, wholeScreen: wholeScreen, for: key)
        guard !demoMode else { return }
        var persisted = settingsStore.loadSettings()
        persisted.duoPosePresets.update(deckMode: deckMode, touchMode: touchMode, wholeScreen: wholeScreen, for: key)
        settingsStore.saveSettings(persisted)
    }

    public func updateScene(_ metrics: StreamSceneMetrics) {
        guard metrics.nativePixels.width > 0, metrics.nativePixels.height > 0 else { return }
        if currentScene != metrics { currentScene = metrics }
    }

    public func recordStreamScene(_ metrics: StreamSceneMetrics) {
        let screen = StreamScreen.classify(nativePixels: metrics.nativePixels)
        guard screen.accepts(metrics), lastSeenScenes[screen] != metrics else { return }
        lastSeenScenes[screen] = metrics
        guard !demoMode else { return }
        settingsStore.saveScenes(lastSeenScenes)
    }

    public var scenePixelSize: CGSize {
        currentScene?.nativePixels ?? CGSize(width: 1920, height: 1080)
    }

    public var sceneSafeAreaPixelSize: CGSize {
        currentScene.map { safeAreaPixels(for: $0) } ?? scenePixelSize
    }

    public var sceneStreamSizes: StreamScreenSizes {
        guard let scene = currentScene else { return StreamScreenSizes(native: scenePixelSize, safeArea: scenePixelSize) }
        return StreamScreenSizes(native: pictureSizes(for: scene, fold: nil, pose: .overlay).native, safeArea: safeAreaPixels(for: scene))
    }

    private var railShown: Bool {
        #if os(iOS)
        settings.railMode != .off
        #else
        false
        #endif
    }

    // auto-hide floats over whole screen poses, only always keeps a column beside the picture
    private var railFloats: Bool { railShown && settings.railMode == .autoHide }

    private var railBesidePicture: Bool { railShown && !railFloats }

    public func safeAreaPixels(for metrics: StreamSceneMetrics) -> CGSize {
        let innerPortrait = !metrics.isLandscape && StreamScreen.classify(nativePixels: metrics.nativePixels) == .inner
        return pictureSizes(for: metrics, fold: nil, pose: innerPortrait ? .upright : .overlay).safeArea
    }

    // every hinge pose asks for the area that pose draws, so the stream fills it
    public func pictureSizes(for metrics: StreamSceneMetrics, fold: StreamFold?, pose: StreamPose, wholeScreen: Bool = false) -> StreamScreenSizes {
        guard hasHinge, metrics.scale > 0 else {
            return StreamScreenSizes(
                native: metrics.streamWholeSize(railBeside: railBesidePicture),
                safeArea: metrics.streamSafeSize(screen: nil, railBeside: railBesidePicture)
            )
        }
        let screen = StreamScreen.classify(nativePixels: metrics.nativePixels)
        return StreamPoseResolver.screenSizes(
            for: metrics,
            screen: screen,
            fold: fold,
            pose: pose,
            hasRail: railShown,
            railFloats: railFloats,
            wholeScreen: wholeScreen
        )
    }

    public func screenSizes(for screen: StreamScreen) -> StreamScreenSizes {
        StreamScreenSizes(screen: screen, seen: lastSeenScenes[screen], railBeside: railBesidePicture)
    }

    public func streamSizes(for metrics: StreamSceneMetrics, fold: StreamFold?, pose: StreamPose, wholeScreen: Bool = false) -> StreamSizes {
        let pixelSize = CGSize(
            width: max(metrics.nativePixels.width, 320 * metrics.scale),
            height: max(metrics.nativePixels.height, 240 * metrics.scale)
        )
        let picture = pictureSizes(for: metrics, fold: fold, pose: pose, wholeScreen: wholeScreen)
        func floored(_ size: CGSize) -> CGSize {
            CGSize(width: max(size.width, 320 * metrics.scale), height: max(size.height, 240 * metrics.scale))
        }
        let layoutPose = StreamPoseResolver.layoutPose(pose, wholeScreen: wholeScreen)
        return StreamSizes(
            metrics: metrics,
            pixelSize: pixelSize,
            nativeForStream: floored(picture.native),
            safePixelSize: floored(picture.safeArea),
            usesDeckPicture: hasHinge && (layoutPose == .upright || layoutPose == .laptop)
        )
    }

    public func restartPlan(
        metrics: StreamSceneMetrics,
        fold: StreamFold?,
        pose: StreamPose,
        wholeScreen: Bool = false,
        streamWidth: Int,
        streamHeight: Int
    ) -> StreamRestartPlan? {
        let sizes = streamSizes(for: metrics, fold: fold, pose: pose, wholeScreen: wholeScreen)
        let settings = settingsForStream(nativePixels: sizes.pixelSize)
        let target = settings.dimensions(nativeSize: sizes.nativeForStream, safeAreaSize: sizes.safePixelSize)
        guard StreamRestartPolicy.offersRestart(
            currentWidth: streamWidth,
            currentHeight: streamHeight,
            targetWidth: target.width,
            targetHeight: target.height
        ) else { return nil }
        return StreamRestartPlan(settings: settings, sizes: sizes)
    }

    public func streamSizes(for metrics: StreamSceneMetrics, nativeOverride: CGSize? = nil) -> StreamSizes {
        let pixelSize = CGSize(
            width: max(metrics.nativePixels.width, 320 * metrics.scale),
            height: max(metrics.nativePixels.height, 240 * metrics.scale)
        )
        let safeArea = safeAreaPixels(for: metrics)
        let safePixelSize = CGSize(
            width: max(safeArea.width, 320 * metrics.scale),
            height: max(safeArea.height, 240 * metrics.scale)
        )
        return StreamSizes(
            metrics: metrics,
            pixelSize: pixelSize,
            nativeForStream: nativeOverride ?? pixelSize,
            safePixelSize: safePixelSize,
            usesDeckPicture: nativeOverride != nil
        )
    }

    public func restartPlan(
        metrics: StreamSceneMetrics,
        streamWidth: Int,
        streamHeight: Int,
        nativeOverride: CGSize? = nil
    ) -> StreamRestartPlan? {
        let sizes = streamSizes(for: metrics, nativeOverride: nativeOverride)
        let settings = settingsForStream(nativePixels: sizes.pixelSize)
        let target = settings.dimensions(nativeSize: sizes.nativeForStream, safeAreaSize: sizes.safePixelSize)
        guard StreamRestartPolicy.offersRestart(
            currentWidth: streamWidth,
            currentHeight: streamHeight,
            targetWidth: target.width,
            targetHeight: target.height
        ) else { return nil }
        return StreamRestartPlan(settings: settings, sizes: sizes)
    }

    public func settingsForStream(nativePixels: CGSize) -> StreamSettings {
        guard hasHinge else { return settings }
        return settings.applying(StreamScreen.classify(nativePixels: nativePixels))
    }

    public var currentResolutionDimensions: (width: Int, height: Int) {
        settings.dimensions(nativeSize: sceneStreamSizes.native, safeAreaSize: sceneStreamSizes.safeArea)
    }

    public func startDiscovery() {
        guard !demoMode else { return }
        discovery.start()
    }

    public func stopDiscovery() {
        discovery.stop()
    }

    public func undiscoveredNearbyHosts() -> [DiscoveredHost] {
        guard !demoMode else { return [] }
        let savedAddresses = Set(hosts.flatMap(\.endpoints).map { $0.address.lowercased() })
        return discovery.discoveredHosts.filter { !savedAddresses.contains($0.address.lowercased()) }
    }

    public func addHost(address rawAddress: String, httpPort: Int, customName: String?) async throws -> Host {
        let trimmed = rawAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains(" "),
              !trimmed.contains("/"),
              httpPort > 0 && httpPort <= 65535 else {
            throw StreamError.invalidAddress(rawAddress)
        }
        if trimmed.lowercased() == "demo" {
            guard activeStream == nil else {
                throw StreamError.serverError(code: 0, message: "End the stream to open the demo.")
            }
            return enterDemoMode()
        }

        let custom = customName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasCustom = (custom?.isEmpty == false)
        let displayName = hasCustom ? custom! : trimmed

        var host = Host(name: displayName, hasCustomName: hasCustom, address: trimmed, httpPort: httpPort)
        if demoMode {
            host.state = .offline
        } else {
            do {
                let info = try await httpClient.fetchServerInfo(host: host, useHTTPS: false)
                host.apply(serverInfo: info, authenticatedOverHTTPS: false)
            } catch {
                host.state = .offline
            }
        }

        saveOrUpdateHost(host)
        return hosts.first { $0.id == selectedHostID } ?? host
    }

    public func beginRenameHost(_ host: Host) {
        renameHostDraft = host.name
        hostPendingRename = host
    }

    public func renameHost(_ hostID: UUID, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = hosts.firstIndex(where: { $0.id == hostID }) else {
            return
        }
        hosts[index].name = trimmed
        hosts[index].hasCustomName = true
        persistHosts()
        refreshShortcutParametersIfNeeded()
    }

    public func addDiscoveredHost(_ discovered: DiscoveredHost) async {
        let host = Host(name: discovered.name, address: discovered.address, httpPort: discovered.port)
        saveOrUpdateHost(host)
        await refreshHost(host.id)
    }

    public func removeHost(_ host: Host) {
        hosts.removeAll { $0.id == host.id }
        appsByHostID.removeValue(forKey: host.id)
        hiddenAppIDsByHostID.removeValue(forKey: host.id)
        lastPathNetworkKeyByHostID.removeValue(forKey: host.id)
        if selectedHostID == host.id {
            selectedHostID = hosts.first?.id
        }
        persistHosts(removedHostIDs: [host.id])
        guard !demoMode else { return }
        settingsStore.saveCachedApps(appsByHostID)
        settingsStore.saveHiddenApps(hiddenAppIDsByHostID)
        refreshShortcutParametersIfNeeded()
    }

    public func wakeHost(_ host: Host) async {
        guard !demoMode else { return }
        guard host.macAddress != nil else {
            statusNotice = "No MAC address saved for \(host.name). Connect once while online to enable Wake-on-LAN."
            return
        }
        let sent = await WakeOnLAN.wake(host: host)
        if sent {
            statusNotice = "Sent Wake-on-LAN packet to \(host.name)."
            try? await Task.sleep(for: .seconds(3))
            await refreshHost(host.id)
        } else {
            statusNotice = "Could not send Wake-on-LAN packet to \(host.name)."
        }
    }

    public func runNetworkTest() async {
        guard !isRunningNetworkTest else { return }
        if demoMode {
            networkTestResult = .interpret(resultFlags: 0)
            return
        }
        isRunningNetworkTest = true
        defer { isRunningNetworkTest = false }
        networkTestResult = await NetworkTester.run()
    }

    public func isAppHidden(_ appId: Int, on hostID: UUID) -> Bool {
        hiddenAppIDsByHostID[hostID]?.contains(appId) ?? false
    }

    public func hiddenCount(for hostID: UUID) -> Int {
        hiddenAppIDsByHostID[hostID]?.count ?? 0
    }

    public func setAppHidden(_ hidden: Bool, appId: Int, on hostID: UUID) {
        var set = hiddenAppIDsByHostID[hostID] ?? []
        if hidden {
            set.insert(appId)
        } else {
            set.remove(appId)
        }
        hiddenAppIDsByHostID[hostID] = set
        guard !demoMode else { return }
        settingsStore.saveHiddenApps(hiddenAppIDsByHostID)
    }

    public func refreshAllHosts() async {
        guard !demoMode else { return }
        refreshingHosts = true
        defer { refreshingHosts = false }
        let ids = hosts.map(\.id)
        for id in ids {
            await refreshHost(id)
        }
    }

    public func refreshHost(_ hostID: UUID) async {
        guard !demoMode, let initialIndex = hosts.firstIndex(where: { $0.id == hostID }) else { return }
        var host = hosts[initialIndex]
        do {
            let useHTTPS = host.isPaired && (host.serverCertPEM?.isEmpty == false)
            let resolved = try await httpClient.fetchServerInfoResolved(host: host, useHTTPS: useHTTPS)
            guard !Task.isCancelled, !demoMode else { return }
            // apply to the current entry so a rename or pairing that landed during the request survives
            if let index = hosts.firstIndex(where: { $0.id == hostID }) {
                hosts[index].apply(serverInfo: resolved.info, authenticatedOverHTTPS: useHTTPS)
                host = hosts[index]
                persistHosts()
            } else {
                host.apply(serverInfo: resolved.info, authenticatedOverHTTPS: useHTTPS)
            }
            if host.isPaired {
                await loadApps(for: host)
            }
            await refreshExternalAddressIfNeeded(
                hostID: hostID,
                reachedEndpoint: resolved.endpoint,
                externalPort: resolved.info.externalPort
            )
        } catch {
            if Self.isCancellation(error) || demoMode {
                return
            }
            if host.isPaired {
                do {
                    let resolved = try await httpClient.fetchServerInfoResolved(host: host, useHTTPS: false)
                    guard !Task.isCancelled, !demoMode else { return }
                    // a timeout or a dropped handshake over https says nothing about the pairing,
                    // only a host turning the client away does
                    if let index = hosts.firstIndex(where: { $0.id == hostID }) {
                        hosts[index].apply(serverInfo: resolved.info, authenticatedOverHTTPS: false)
                        if Self.hostRejectedClient(error), hosts[index].serverCertPEM == host.serverCertPEM {
                            hosts[index].isPaired = false
                            hosts[index].pairedWithClientUniqueId = nil
                            hosts[index].pairedWithClientCert = nil
                        }
                        persistHosts()
                    }
                    await refreshExternalAddressIfNeeded(
                        hostID: hostID,
                        reachedEndpoint: resolved.endpoint,
                        externalPort: resolved.info.externalPort
                    )
                    return
                } catch {
                    if Self.isCancellation(error) || demoMode {
                        return
                    }
                }
            }
            if let index = hosts.firstIndex(where: { $0.id == hostID }) {
                hosts[index].state = .offline
                settingsStore.saveHosts(hosts)
            }
        }
    }

    public nonisolated static func hostRejectedClient(_ error: Error) -> Bool {
        switch error as? StreamError {
        case .notPaired:
            return true
        case .serverError(let code, _):
            return code == 401 || code == 403
        default:
            return false
        }
    }

    private func refreshExternalAddressIfNeeded(
        hostID: UUID,
        reachedEndpoint: HostAddress,
        externalPort: Int?
    ) async {
        guard !demoMode,
              !inFlightStunHostIDs.contains(hostID),
              reachedEndpoint.isLocal,
              settings.networkMode != .remote,
              let current = hosts.first(where: { $0.id == hostID }),
              current.manualExternalAddress == nil else {
            return
        }

        let path = await pathProbe()
        guard !Task.isCancelled, !demoMode else { return }
        let previousKey = lastPathNetworkKeyByHostID[hostID]
        let networkChanged = previousKey != nil && !path.networkKey.isEmpty && previousKey != path.networkKey
        if !path.networkKey.isEmpty {
            lastPathNetworkKeyByHostID[hostID] = path.networkKey
        }

        guard StunExternalAddressPolicy.shouldRun(
            host: current,
            reachedEndpoint: reachedEndpoint,
            networkMode: settings.networkMode,
            path: path,
            now: Date(),
            networkChanged: networkChanged
        ) else {
            return
        }

        inFlightStunHostIDs.insert(hostID)
        defer { inFlightStunHostIDs.remove(hostID) }

        let wanIP = await stunLookup.findExternalIPv4(server: .default, timeout: 4.0)
        guard !Task.isCancelled, !demoMode, let index = hosts.firstIndex(where: { $0.id == hostID }) else { return }
        let port = externalPort ?? hosts[index].httpPort
        _ = StunExternalAddressPolicy.applyResult(wanIP, port: port, to: &hosts[index], now: Date())
        persistHosts()
    }

    public func loadApps(for host: Host) async {
        guard !demoMode, host.isPaired else { return }
        loadingAppsHostIDs.insert(host.id)
        defer { loadingAppsHostIDs.remove(host.id) }

        do {
            let apps = try await httpClient.fetchAppList(host: host)
            guard !Task.isCancelled, !demoMode else { return }
            appsByHostID[host.id] = apps
            settingsStore.saveCachedApps(appsByHostID)
            refreshShortcutParametersIfNeeded()
        } catch {
            if Self.isCancellation(error) || demoMode {
                return
            }
            if let streamError = error as? StreamError {
                bannerError = streamError
            } else {
                bannerError = .hostOffline(hostName: host.name)
            }
        }
    }

    private static func isCancellation(_ error: Error) -> Bool {
        if Task.isCancelled || error is CancellationError {
            return true
        }
        if let streamError = error as? StreamError, streamError == .cancelled {
            return true
        }
        return false
    }

    public func loadBoxArtIfNeeded(host: Host, app: StreamApp) async {
        guard !demoMode, host.isPaired else { return }
        let key = boxArtKey(hostID: host.id, appID: app.id)
        if boxArtByKey[key] != nil || inFlightBoxArtKeys.contains(key) {
            return
        }
        inFlightBoxArtKeys.insert(key)
        defer { inFlightBoxArtKeys.remove(key) }

        if let cached = BoxArtDiskCache.load(key: key) {
            boxArtByKey[key] = cached
            return
        }

        do {
            let data = try await httpClient.fetchAppAsset(host: host, appId: app.id)
            guard !demoMode else { return }
            if let image = BoxArtDiskCache.decodeImage(from: data) {
                boxArtByKey[key] = image
                BoxArtDiskCache.save(data: data, key: key)
            }
        } catch {
            // Missing box art is common for custom apps; fall back to placeholder artwork.
        }
    }

    public func boxArtCGImage(hostID: UUID, appID: Int) -> CGImage? {
        boxArtByKey[boxArtKey(hostID: hostID, appID: appID)]
    }

    public func completePairing(for hostID: UUID, outcome: PairingOutcome) {
        guard let index = hosts.firstIndex(where: { $0.id == hostID }) else { return }
        hosts[index].apply(serverInfo: outcome.serverInfo, authenticatedOverHTTPS: false)
        hosts[index].serverCertPEM = outcome.serverCertPEM
        hosts[index].isPaired = true
        hosts[index].pairedWithClientUniqueId = identityStore.loadExistingUniqueId()
        hosts[index].pairedWithClientCert = identityStore.loadExistingCertFingerprint()
        hosts[index].state = .online
        persistHosts()

        let updated = hosts[index]
        Task {
            await loadApps(for: updated)
        }
    }

    public var activeStreamSummary: StreamSummary? {
        guard let activeStream else { return nil }
        return StreamSummary(
            windowID: activeStream.ownerWindowID,
            hostID: activeStream.host.id,
            hostName: activeStream.host.name,
            appID: activeStream.app.id,
            appTitle: activeStream.app.title
        )
    }

    public func registerWindow(_ id: UUID) {
        if !openWindowIDs.contains(id) {
            openWindowIDs.insert(id, at: 0)
        }
        if activeWindowID == nil {
            activeWindowID = id
        }
    }

    public func activateWindow(_ id: UUID) {
        openWindowIDs.removeAll { $0 == id }
        openWindowIDs.insert(id, at: 0)
        activeWindowID = id
    }

    public func unregisterWindow(_ id: UUID) {
        openWindowIDs.removeAll { $0 == id }
        if activeWindowID == id {
            activeWindowID = openWindowIDs.first
        }
        if modalWindowID == id {
            modalWindowID = nil
        }
        if streamDisplayTarget == .window(id), activeStream != nil {
            endActiveStream()
        }
    }

    public func isModalTarget(windowID: UUID) -> Bool {
        let target = modalWindowID ?? activeWindowID ?? openWindowIDs.first
        return target == nil || target == windowID
    }

    public func presentAddHost(in windowID: UUID? = nil) {
        modalWindowID = windowID ?? activeWindowID
        isShowingAddHost = true
    }

    public func presentSettings(in windowID: UUID? = nil) {
        modalWindowID = windowID ?? activeWindowID
        isShowingSettings = true
    }

    public func presentPairing(for host: Host, in windowID: UUID? = nil) {
        modalWindowID = windowID ?? activeWindowID
        pairingTargetHost = host
    }

    public func bootstrapIfNeeded() -> Bool {
        guard !hasBootstrapped else { return false }
        hasBootstrapped = true
        return true
    }

    public func ensureSession(for context: ActiveStreamContext) -> MoonlightSession {
        if activeSessionContextID == context.id, let activeSession {
            return activeSession
        }
        let created = MoonlightSession(httpClient: httpClient)
        activeSession = created
        activeSessionContextID = context.id
        return created
    }

    public func endActiveStream() {
        let session = activeSession
        let hostID = activeStream?.host.id
        activeSession = nil
        activeSessionContextID = nil
        activeStream = nil
        syncExternalDisplayPresentation()
        if let session, session.state != .idle {
            session.disconnect()
        }
        refreshAfterStreamEnd(hostID: hostID)
    }

    public func endActiveStreamAndWait() async {
        let session = activeSession
        let hostID = activeStream?.host.id
        activeSession = nil
        activeSessionContextID = nil
        activeStream = nil
        syncExternalDisplayPresentation()
        if let session, session.state != .idle {
            await session.disconnectAndWait()
        }
        refreshAfterStreamEnd(hostID: hostID)
    }

    public func clearEndedStream(id: UUID) {
        guard activeStream?.id == id else { return }
        let hostID = activeStream?.host.id
        activeSession = nil
        activeSessionContextID = nil
        activeStream = nil
        syncExternalDisplayPresentation()
        refreshAfterStreamEnd(hostID: hostID)
    }

    public func markRunning(hostID: UUID, appID: Int) {
        guard let index = hosts.firstIndex(where: { $0.id == hostID }) else { return }
        hosts[index].currentGameId = appID
    }

    // the app keeps running on the host after a disconnect, and a refused or
    // failed start leaves the guess from markRunning wrong, so ask the host
    private func refreshAfterStreamEnd(hostID: UUID?) {
        guard let hostID, !demoMode else { return }
        Task { @MainActor [weak self] in
            await self?.refreshHost(hostID)
        }
    }

    public func updateExternalDisplayAvailable(_ available: Bool) {
        guard isPadDevice && !hasHinge else {
            updateExternalDisplay(nil)
            return
        }
        guard available else {
            updateExternalDisplay(nil)
            return
        }
        if let existing = externalDisplay, !existing.isMirroring {
            return
        }
        // Fallback metrics until the external display scene reports its exact screen bounds.
        let fallback = ExternalDisplayDescriptor(
            isExternalNonInteractiveRole: true,
            isMirroring: false,
            pixelSize: CGSize(width: 1920, height: 1080),
            scale: 1,
            maxFPS: 60,
            supportsHDR: false
        )
        updateExternalDisplay(fallback)
    }

    public func handleExternalDisplayMetrics(_ descriptor: ExternalDisplayDescriptor, for context: ActiveStreamContext) {
        updateExternalDisplay(descriptor)
        guard activeStream?.id == context.id,
              streamDisplayTarget == .externalDisplay else { return }
        startSessionForExternalDisplay(context)
    }

    public func updateExternalDisplay(_ descriptor: ExternalDisplayDescriptor?) {
        externalDisplay = descriptor
        guard let activeStream else {
            syncExternalDisplayPresentation()
            return
        }
        if let descriptor {
            let nextTarget = ExternalDisplayRoutingPolicy.onExternalDisplayConnected(
                isPad: isPadDevice,
                hasHinge: hasHinge,
                currentTarget: streamDisplayTarget,
                externalDisplay: descriptor,
                sessionActive: true
            )
            if nextTarget != streamDisplayTarget {
                streamDisplayTarget = nextTarget
                syncExternalDisplayPresentation()
            } else if streamDisplayTarget == .externalDisplay && descriptor.isMirroring {
                streamDisplayTarget = .window(activeStream.ownerWindowID ?? openWindowIDs.first)
                syncExternalDisplayPresentation()
            }
        } else {
            switch ExternalDisplayRoutingPolicy.onExternalDisplayDisconnected(
                currentTarget: streamDisplayTarget,
                originWindowID: activeStream.ownerWindowID,
                openWindowIDs: openWindowIDs,
                sessionActive: true
            ) {
            case .none:
                syncExternalDisplayPresentation()
            case .moveToWindow(let targetWindowID):
                streamDisplayTarget = .window(targetWindowID)
                syncExternalDisplayPresentation()
            case .endWithMessage:
                endActiveStream()
                statusNotice = "External display disconnected. The stream has ended."
            }
        }
    }

    public func moveStreamToWindow(_ windowID: UUID) {
        guard activeStream != nil else { return }
        streamDisplayTarget = .window(windowID)
        syncExternalDisplayPresentation()
    }

    private func startStream(host: Host, app: StreamApp, isResume: Bool, fromWindowID: UUID?) {
        let context = ActiveStreamContext(host: host, app: app, isResume: isResume, ownerWindowID: fromWindowID)
        let target = ExternalDisplayRoutingPolicy.target(
            isPad: isPadDevice,
            hasHinge: hasHinge,
            originWindowID: fromWindowID,
            externalDisplay: externalDisplay
        )
        activeStream = context
        markRunning(hostID: host.id, appID: app.id)
        streamDisplayTarget = target
        if target == .externalDisplay {
            _ = ensureSession(for: context)
            if demoStream {
                startSessionForExternalDisplay(context)
            }
        }
        syncExternalDisplayPresentation()
    }

    private func startSessionForExternalDisplay(_ context: ActiveStreamContext) {
        let session = ensureSession(for: context)
        guard session.state == .idle else { return }
        if demoStream {
            #if DEBUG
            if demoRefused {
                session.enterDemoEnded(.serverError(code: 599, message: "MOONSHINE_SERVER_BUSY"))
            } else if demoPortsBlocked {
                session.enterDemoEnded(
                    StreamError.from(terminationCode: ML_ERROR_NO_VIDEO_TRAFFIC),
                    isRemoteOrTunnel: settings.networkMode == .remote
                )
            }
            #endif
            if session.state == .idle {
                let width = Int(externalDisplay?.pixelSize.width ?? demoStreamPixels.width)
                let height = Int(externalDisplay?.pixelSize.height ?? demoStreamPixels.height)
                session.enterDemoStreaming(width: width, height: height)
            }
            return
        }
        let nativeSize = externalDisplay?.pixelSize ?? scenePixelSize
        let supportsHDR = externalDisplay?.supportsHDR ?? displaySupportsHDR
        session.start(
            host: context.host,
            app: context.app,
            settings: settingsForStream(nativePixels: nativeSize),
            nativeSize: nativeSize,
            safeAreaSize: nil,
            displaySupportsHDR: supportsHDR,
            isResume: context.isResume
        )
    }

    private func syncExternalDisplayPresentation() {
        if streamDisplayTarget == .externalDisplay, activeStream != nil {
            #if canImport(UIKit)
            UIApplication.shared.isIdleTimerDisabled = true
            #endif
            StreamPointerState.shared.setExternalDisplay(true)
        } else {
            StreamPointerState.shared.setExternalDisplay(false)
            #if canImport(UIKit)
            if activeStream == nil {
                UIApplication.shared.isIdleTimerDisabled = false
            }
            #endif
        }
    }

    public func closeStreamIfOwned(by windowID: UUID) {
        guard activeStream != nil,
              ExternalDisplayRoutingPolicy.showsInWindow(target: streamDisplayTarget, windowID: windowID) else {
            return
        }
        endActiveStream()
    }

    public func launchOrResume(host: Host, app: StreamApp, fromWindowID: UUID? = nil) {
        guard host.isPaired else {
            modalWindowID = fromWindowID ?? activeWindowID
            bannerError = .notPaired(hostName: host.name)
            return
        }
        if case .askToEndCurrent(let current) = StreamConcurrencyPolicy.decision(
            active: activeStreamSummary,
            requestedFromWindowID: fromWindowID,
            hostID: host.id,
            appID: app.id
        ) {
            modalWindowID = fromWindowID ?? activeWindowID
            pendingStreamReplacement = PendingStreamReplacement(
                current: current,
                targetHost: host,
                targetApp: app,
                requestingWindowID: fromWindowID
            )
            return
        }
        switch RunningSessionPolicy.decision(host: host, app: app, apps: appsByHostID[host.id] ?? []) {
        case .launch:
            startStream(host: host, app: app, isResume: false, fromWindowID: fromWindowID)
        case .resume:
            startStream(host: host, app: app, isResume: true, fromWindowID: fromWindowID)
        case .switchApps(let runningTitle):
            modalWindowID = fromWindowID ?? activeWindowID
            pendingSwitch = PendingAppSwitch(
                host: host,
                app: app,
                runningTitle: runningTitle,
                requestingWindowID: fromWindowID
            )
        }
    }

#if os(iOS)
    /// Shared entry point for starlight:// URLs and App Intents so both routes stay identical to a tap.
    @discardableResult
    public func handleRoute(
        _ route: StarlightRoute,
        fromWindowID: UUID? = nil,
        confirmLaunch: Bool = false
    ) async -> StarlightRouteOutcome {
        let targetWindow = fromWindowID ?? activeWindowID
        switch route {
        case .openHost(let hostQuery):
            guard let host = StarlightRouteResolver.findHost(matching: hostQuery, in: hosts) else {
                modalWindowID = targetWindow
                statusNotice = "Could not find a PC named \"\(hostQuery)\" in Starlight."
                return .unknownHost(hostQuery)
            }
            selectedHostID = host.id
            return .openedHost(host.id)

        case .startStream(let hostQuery, let appQuery):
            guard let initialHost = StarlightRouteResolver.findHost(matching: hostQuery, in: hosts) else {
                modalWindowID = targetWindow
                statusNotice = "Could not find a PC named \"\(hostQuery)\" in Starlight."
                return .unknownHost(hostQuery)
            }
            selectedHostID = initialHost.id

            guard initialHost.isPaired else {
                modalWindowID = targetWindow
                bannerError = .notPaired(hostName: initialHost.name)
                return .notPaired(hostName: initialHost.name)
            }

            var host = initialHost
            var apps = appsByHostID[host.id] ?? []
            if apps.isEmpty && !demoMode {
                await refreshHost(host.id)
                host = hosts.first(where: { $0.id == initialHost.id }) ?? initialHost
                apps = appsByHostID[host.id] ?? []
            }

            guard let app = StarlightRouteResolver.findApp(matching: appQuery, in: apps) else {
                modalWindowID = targetWindow
                if !host.isPaired {
                    bannerError = .notPaired(hostName: host.name)
                    return .notPaired(hostName: host.name)
                }
                if host.state == .offline && apps.isEmpty {
                    bannerError = .hostOffline(hostName: host.name)
                    return .hostOffline(hostName: host.name)
                }
                statusNotice = "Could not find \"\(appQuery)\" on \(host.name)."
                return .unknownApp(hostName: host.name, appQuery: appQuery)
            }

            if case .askToEndCurrent(let current) = StreamConcurrencyPolicy.decision(
                active: activeStreamSummary,
                requestedFromWindowID: targetWindow,
                hostID: host.id,
                appID: app.id
            ) {
                launchOrResume(host: host, app: app, fromWindowID: targetWindow)
                return .promptedReplaceStream(
                    currentHostName: current.hostName,
                    currentAppTitle: current.appTitle,
                    targetHostID: host.id,
                    targetAppID: app.id
                )
            }

            switch RunningSessionPolicy.decision(host: host, app: app, apps: apps) {
            case .launch, .resume:
                if confirmLaunch {
                    modalWindowID = targetWindow
                    pendingRouteLaunch = PendingRouteLaunch(host: host, app: app, windowID: targetWindow)
                    return .promptedLaunch(hostID: host.id, appID: app.id)
                }
                launchOrResume(host: host, app: app, fromWindowID: targetWindow)
                return .startedStream(hostID: host.id, appID: app.id)
            case .switchApps(let runningTitle):
                launchOrResume(host: host, app: app, fromWindowID: targetWindow)
                return .promptedSwitch(hostID: host.id, runningTitle: runningTitle, targetAppID: app.id)
            }
        }
    }

    public func handleOpenURL(_ url: URL, fromWindowID: UUID? = nil, confirmLaunch: Bool = true) async {
        switch StarlightURLParser.parse(url) {
        case .success(let route):
            _ = await handleRoute(route, fromWindowID: fromWindowID, confirmLaunch: confirmLaunch)
        case .failure(let error):
            modalWindowID = fromWindowID ?? activeWindowID
            statusNotice = error.userMessage
        }
    }

    public func ensureCachedAppsLoadedForIntents() async {
        guard !demoMode else { return }
        let hasAnyCachedApps = appsByHostID.values.contains { !$0.isEmpty }
        guard !hasAnyCachedApps else { return }
        for host in hosts where host.isPaired {
            await loadApps(for: host)
        }
    }

#else
    public func ensureCachedAppsLoadedForIntents() async {
        guard !demoMode else { return }
        let cached = settingsStore.loadCachedApps()
        for (hostID, apps) in cached where appsByHostID[hostID]?.isEmpty != false {
            appsByHostID[hostID] = apps
        }
    }

    @discardableResult
    public func handleOpenURL(_ url: URL) async -> StarlightRouteOutcome? {
        switch StarlightURLParser.parse(url) {
        case .success(let route):
            return await handleRoute(route, confirmLaunch: true)
        case .failure(let error):
            statusNotice = error.userMessage
            return nil
        }
    }

    @discardableResult
    public func handleRoute(_ route: StarlightRoute, confirmLaunch: Bool = false) async -> StarlightRouteOutcome {
        switch route {
        case .openHost(let hostQuery):
            guard let host = StarlightRouteResolver.findHost(matching: hostQuery, in: hosts) else {
                statusNotice = "Couldn't find a saved PC matching \"\(hostQuery)\"."
                return .unknownHost(hostQuery)
            }
            selectedHostID = host.id
            return .openedHost(host.id)

        case .startStream(let hostQuery, let appQuery):
            guard let host = StarlightRouteResolver.findHost(matching: hostQuery, in: hosts) else {
                statusNotice = "Couldn't find a saved PC matching \"\(hostQuery)\"."
                return .unknownHost(hostQuery)
            }
            selectedHostID = host.id

            guard host.isPaired else {
                pairingTargetHost = host
                statusNotice = "\(host.name) is not paired yet. Pair it to start streaming."
                return .notPaired(hostName: host.name)
            }

            let initialApps = appsByHostID[host.id] ?? []
            if StarlightRouteResolver.findApp(matching: appQuery, in: initialApps) == nil, !demoMode {
                await refreshHost(host.id)
            }

            let latestHost = hosts.first(where: { $0.id == host.id }) ?? host
            guard latestHost.isPaired else {
                pairingTargetHost = latestHost
                statusNotice = "\(latestHost.name) is not paired yet. Pair it to start streaming."
                return .notPaired(hostName: latestHost.name)
            }
            if latestHost.state == .offline {
                statusNotice = "\(latestHost.name) is offline."
                return .hostOffline(hostName: latestHost.name)
            }

            let apps = appsByHostID[latestHost.id] ?? []
            guard let app = StarlightRouteResolver.findApp(matching: appQuery, in: apps) else {
                statusNotice = "Couldn't find \"\(appQuery)\" on \(latestHost.name)."
                return .unknownApp(hostName: latestHost.name, appQuery: appQuery)
            }

            if let current = activeStream {
                if current.host.id == latestHost.id && current.app.id == app.id {
                    return .startedStream(hostID: latestHost.id, appID: app.id)
                }
                let quitsActiveHostApp = (current.host.id == latestHost.id)
                let quitsTargetHostAppTitle: String?
                if !quitsActiveHostApp, latestHost.currentGameId != 0, latestHost.currentGameId != app.id {
                    quitsTargetHostAppTitle = apps.first(where: { $0.id == latestHost.currentGameId })?.title
                        ?? "the running app"
                } else {
                    quitsTargetHostAppTitle = nil
                }
                pendingRouteReplacement = PendingRouteReplacement(
                    activeStream: current,
                    targetHost: latestHost,
                    targetApp: app,
                    quitsActiveHostApp: quitsActiveHostApp,
                    quitsTargetHostAppTitle: quitsTargetHostAppTitle
                )
                return .promptedReplaceStream(
                    currentHostName: current.host.name,
                    currentAppTitle: current.app.title,
                    targetHostID: latestHost.id,
                    targetAppID: app.id
                )
            }

            if latestHost.currentGameId != 0 && latestHost.currentGameId != app.id {
                let runningTitle = apps.first(where: { $0.id == latestHost.currentGameId })?.title
                    ?? "the running app"
                pendingRouteSwitch = PendingRouteSwitch(
                    host: latestHost,
                    app: app,
                    runningTitle: runningTitle
                )
                return .promptedSwitch(hostID: latestHost.id, runningTitle: runningTitle, targetAppID: app.id)
            }

            if confirmLaunch {
                pendingRouteLaunch = PendingRouteLaunch(host: latestHost, app: app)
                return .promptedLaunch(hostID: latestHost.id, appID: app.id)
            }
            launchOrResume(host: latestHost, app: app)
            return .startedStream(hostID: latestHost.id, appID: app.id)
        }
    }

#endif

    public func confirmPendingStreamReplacement() async {
        guard let pending = pendingStreamReplacement else { return }
        pendingStreamReplacement = nil
        await endActiveStreamAndWait()
        let latestHost = hosts.first(where: { $0.id == pending.targetHost.id }) ?? pending.targetHost
        launchOrResume(host: latestHost, app: pending.targetApp, fromWindowID: pending.requestingWindowID)
    }

    /// Quits what the host is running, then starts the app the user asked for.
    /// A quit that fails leaves the banner error and starts nothing; a host that
    /// is still busy after a good quit says so.
    public func confirmPendingSwitch() async {
        guard let pending = pendingSwitch else { return }
        pendingSwitch = nil
        await quitRunningApp(on: pending.host)
        await refreshHost(pending.host.id)
        guard let updated = hosts.first(where: { $0.id == pending.host.id }) else { return }
        guard updated.currentGameId == 0 else {
            if bannerError == nil {
                statusNotice = "\(updated.name) still has an app running. Try again in a moment."
            }
            return
        }
        launchOrResume(host: updated, app: pending.app, fromWindowID: pending.requestingWindowID)
    }

    public func quitRunningApp(on host: Host) async {
        if demoMode {
            markRunning(hostID: host.id, appID: 0)
            return
        }
        do {
            _ = try await httpClient.cancelApp(host: host)
            if let index = hosts.firstIndex(where: { $0.id == host.id }) {
                hosts[index].currentGameId = 0
                settingsStore.saveHosts(hosts)
            }
        } catch let error as StreamError {
            bannerError = error
        } catch {
            bannerError = .hostOffline(hostName: host.name)
        }
    }

    public func saveOrUpdateHost(_ host: Host) {
        if let existingIndex = hosts.firstIndex(where: { Self.isSameHost($0, host) }) {
            let existing = hosts[existingIndex]
            let merged = Self.mergeSameHost(existing: existing, incoming: host)
            hosts[existingIndex] = merged
            selectedHostID = merged.id
        } else {
            hosts.append(host)
            selectedHostID = host.id
        }
        persistHosts()
        refreshShortcutParametersIfNeeded()
    }

    // links from other apps and web pages only open a stream after the user agrees
    public func confirmPendingRouteLaunch() {
        guard let pending = pendingRouteLaunch else { return }
        pendingRouteLaunch = nil
        let host = hosts.first(where: { $0.id == pending.host.id }) ?? pending.host
        launchOrResume(host: host, app: pending.app, fromWindowID: pending.windowID)
    }

    public func confirmPendingRouteSwitch() async {
        guard let pending = pendingRouteSwitch else { return }
        pendingRouteSwitch = nil
        await quitRunningApp(on: pending.host)
        await refreshHost(pending.host.id)
        guard let latestHost = hosts.first(where: { $0.id == pending.host.id }) else { return }
        if latestHost.currentGameId != 0 {
            if bannerError == nil {
                statusNotice = "\(latestHost.name) still has an app running. Try again in a moment."
            }
            return
        }
        launchOrResume(host: latestHost, app: pending.app)
    }

    public func confirmPendingRouteReplacement() async {
        guard let pending = pendingRouteReplacement else { return }
        pendingRouteReplacement = nil
        if pending.quitsActiveHostApp {
            await quitRunningApp(on: pending.activeStream.host)
        }
        activeStream = nil
        if pending.quitsTargetHostAppTitle != nil {
            await quitRunningApp(on: pending.targetHost)
        }
        await refreshHost(pending.targetHost.id)
        guard let latestHost = hosts.first(where: { $0.id == pending.targetHost.id }) else { return }
        if (pending.quitsActiveHostApp || pending.quitsTargetHostAppTitle != nil) && latestHost.currentGameId != 0 {
            if bannerError == nil {
                statusNotice = "\(latestHost.name) still has an app running. Try again in a moment."
            }
            return
        }
        launchOrResume(host: latestHost, app: pending.targetApp)
    }

    // app shortcuts only register from the app target, so each app hands in its own refresh
    public var refreshAppShortcuts: () -> Void = {}

    private func refreshShortcutParametersIfNeeded() {
        guard !demoMode, Bundle.main.bundleURL.pathExtension == "app" else { return }
        refreshAppShortcuts()
    }

    public nonisolated static func isSameHost(_ lhs: Host, _ rhs: Host) -> Bool {
        if let left = lhs.uniqueId, let right = rhs.uniqueId, !left.isEmpty, !right.isEmpty {
            return left.caseInsensitiveCompare(right) == .orderedSame
        }
        return lhs.hasEndpoint(address: rhs.address, port: rhs.httpPort)
            || rhs.hasEndpoint(address: lhs.address, port: lhs.httpPort)
    }

    public nonisolated static func mergeSameHost(existing: Host, incoming: Host) -> Host {
        var merged = mergeReaddedHost(existing: existing, incoming: incoming)
        merged.address = existing.address
        merged.httpPort = existing.httpPort
        merged.alternateAddresses = existing.alternateAddresses
        for endpoint in [incoming.primaryEndpoint] + incoming.alternateAddresses {
            merged.addAlternate(endpoint)
        }
        return merged
    }

    public nonisolated static func mergeReaddedHost(existing: Host, incoming: Host) -> Host {
        var merged = incoming
        merged.id = existing.id
        if !merged.hasCustomName && existing.hasCustomName {
            merged.name = existing.name
            merged.hasCustomName = true
        }
        if merged.serverCertPEM == nil {
            merged.serverCertPEM = existing.serverCertPEM
        }
        if !merged.isPaired && existing.isPaired && existing.serverCertPEM != nil {
            merged.isPaired = true
        }
        if merged.pairedWithClientUniqueId == nil {
            merged.pairedWithClientUniqueId = existing.pairedWithClientUniqueId
        }
        if merged.pairedWithClientCert == nil {
            merged.pairedWithClientCert = existing.pairedWithClientCert
        }
        if merged.macAddress == nil {
            merged.macAddress = existing.macAddress
        }
        if merged.uniqueId == nil {
            merged.uniqueId = existing.uniqueId
        }
        if merged.appVersion == nil {
            merged.appVersion = existing.appVersion
        }
        if merged.gfeVersion == nil {
            merged.gfeVersion = existing.gfeVersion
        }
        if merged.serverCodecModeSupport <= Int(SCM_H264), existing.serverCodecModeSupport > Int(SCM_H264) {
            merged.serverCodecModeSupport = existing.serverCodecModeSupport
        }
        if merged.httpsPort == 47984 && existing.httpsPort != 47984 {
            merged.httpsPort = existing.httpsPort
        }
        if merged.externalAddress == nil {
            merged.externalAddress = existing.externalAddress
        }
        if merged.lastStunLookupAt == nil {
            merged.lastStunLookupAt = existing.lastStunLookupAt
        }
        return merged
    }

    private func boxArtKey(hostID: UUID, appID: Int) -> String {
        "\(hostID.uuidString)-\(appID)"
    }

    private func seedDemoHosts() {
        demoMode = true
        discovery.stop()

        let workstation = Host(
            name: "Desk PC",
            address: "192.0.2.10",
            httpPort: 47989,
            httpsPort: 47984,
            uniqueId: "A1B2C3D4E5F60001",
            macAddress: "AA:BB:CC:DD:EE:01",
            appVersion: "7.1.431.-1",
            isPaired: true,
            currentGameId: 101,
            state: .online
        )
        let livingRoom = Host(
            name: "Living Room",
            address: "192.0.2.24",
            httpPort: 47989,
            httpsPort: 47984,
            uniqueId: "A1B2C3D4E5F60002",
            macAddress: "AA:BB:CC:DD:EE:02",
            appVersion: "7.1.431.-1",
            isPaired: false,
            currentGameId: 0,
            state: .online
        )
        let studio = Host(
            name: "Studio Rig",
            address: "192.0.2.42",
            httpPort: 47989,
            httpsPort: 47984,
            uniqueId: "A1B2C3D4E5F60003",
            macAddress: "AA:BB:CC:DD:EE:03",
            appVersion: "7.1.431.-1",
            isPaired: true,
            currentGameId: 0,
            state: .offline
        )

        hosts = [workstation, livingRoom, studio]
        // open source games only, so store screenshots can show the library
        appsByHostID = [workstation.id: [
            StreamApp(id: 101, title: "Veloren", isHDRSupported: true),
            StreamApp(id: 102, title: "Desktop", isHDRSupported: true),
            StreamApp(id: 103, title: "SuperTuxKart", isHDRSupported: false),
            StreamApp(id: 104, title: "0 A.D.", isHDRSupported: true),
            StreamApp(id: 105, title: "Red Eclipse", isHDRSupported: true),
            StreamApp(id: 106, title: "Battle for Wesnoth", isHDRSupported: false),
            StreamApp(id: 107, title: "Mindustry", isHDRSupported: true),
            StreamApp(id: 108, title: "Xonotic", isHDRSupported: false),
            StreamApp(id: 109, title: "OpenTTD", isHDRSupported: true),
            StreamApp(id: 110, title: "Luanti", isHDRSupported: false)
        ]]
        hiddenAppIDsByHostID = [:]
        boxArtByKey = [:]
    }

    private func enterDemoMode() -> Host {
        seedDemoHosts()
        demoStream = true
        selectedHostID = hosts[0].id
        return hosts[0]
    }

    #if DEBUG
    public func applyLaunchArguments(_ args: [String] = ProcessInfo.processInfo.arguments) {
        guard let idx = args.firstIndex(of: "-ui-screenshot"), idx + 1 < args.count else {
            return
        }
        let screen = args[idx + 1]
        seedDemoHosts()
        let workstation = hosts[0]
        let livingRoom = hosts[1]
        if let at = args.firstIndex(of: "-demo-aspect"), at + 1 < args.count {
            let parts = args[at + 1].split(separator: ":").compactMap { Double($0) }
            if parts.count == 2, parts[1] > 0 {
                demoVideoAspect = CGFloat(parts[0] / parts[1])
                demoStreamPixels = parts[0] >= 320
                    ? CGSize(width: parts[0], height: parts[1])
                    : CGSize(width: (1080 * parts[0] / parts[1]).rounded(), height: 1080)
            }
        }
        if let at = args.firstIndex(of: "-demo-shape"), at + 1 < args.count,
           let shape = VideoShape(rawValue: args[at + 1]) {
            settings.shape = shape
            settings.innerVideo.shape = shape
        }
        if let at = args.firstIndex(of: "-demo-scaling"), at + 1 < args.count,
           let mode = VideoScalingMode(rawValue: args[at + 1]) {
            settings.videoScaling = mode
        }
        if let at = args.firstIndex(of: "-demo-controls"), at + 1 < args.count,
           let level = OnScreenControlsLevel(rawValue: args[at + 1]) {
            settings.onScreenControls = level
        }
        demoRailRevealed = args.contains("-demo-rail-revealed")
        demoRailTucked = args.contains("-demo-rail-tucked")
        demoRefused = args.contains("-demo-refused")
        demoPortsBlocked = args.contains("-demo-ports-blocked")
        demoEditControls = args.contains("-demo-edit-controls")
        if let at = args.firstIndex(of: "-demo-open-url"), at + 1 < args.count {
            demoOpenURL = URL(string: args[at + 1])
        }
        if let at = args.firstIndex(of: "-demo-network"), at + 1 < args.count,
           let mode = StreamNetworkMode(rawValue: args[at + 1]) {
            settings.networkMode = mode
        }
        if let at = args.firstIndex(of: "-demo-rail"), at + 1 < args.count,
           let mode = StreamRailMode(rawValue: args[at + 1]) {
            settings.railMode = mode
        }

        demoListing = args.contains("-demo-listing")
        // cover art stays out of the repo: <dir>/<app id>.jpg and <dir>/stream.jpg
        if let at = args.firstIndex(of: "-demo-art"), at + 1 < args.count {
            let dir = URL(fileURLWithPath: args[at + 1], isDirectory: true)
            func image(_ name: String) -> CGImage? {
                (try? Data(contentsOf: dir.appendingPathComponent(name))).flatMap(BoxArtDiskCache.decodeImage)
            }
            for app in appsByHostID[workstation.id] ?? [] {
                boxArtByKey[boxArtKey(hostID: workstation.id, appID: app.id)] = image("\(app.id).jpg")
            }
            demoStreamFrame = image("stream.jpg")
        }

        switch screen {
        case "host-list":
            selectedHostID = nil
        case "host-detail":
            selectedHostID = workstation.id
        case "add-host":
            selectedHostID = nil
            isShowingAddHost = true
        case "settings":
            selectedHostID = nil
            isShowingSettings = true
        case "pairing-pin":
            selectedHostID = nil
            pairingTargetHost = livingRoom
        case "stream":
            demoStream = true
            selectedHostID = workstation.id
            startStream(host: workstation, app: appsByHostID[workstation.id]![0], isResume: false, fromWindowID: activeWindowID)
        default:
            break
        }
    }

    public func consumeDemoOpenURL() -> URL? {
        defer { demoOpenURL = nil }
        return demoOpenURL
    }
    #endif
}

private extension Host {
    mutating func apply(serverInfo: ServerInfo, authenticatedOverHTTPS: Bool) {
        if !self.hasCustomName {
            self.name = serverInfo.hostname
        }
        self.appVersion = serverInfo.appVersion
        self.gfeVersion = serverInfo.gfeVersion
        self.uniqueId = serverInfo.uniqueId
        if let mac = serverInfo.macAddress, !mac.isEmpty {
            self.macAddress = mac
        }
        self.httpsPort = serverInfo.httpsPort
        if let external = serverInfo.externalAddress,
           let publicExternal = StunExternalAddressPolicy.filterPublicIPv4(external),
           self.manualExternalAddress == nil {
            self.externalAddress = HostAddress(address: publicExternal, port: serverInfo.externalPort ?? httpPort)
        }
        self.currentGameId = serverInfo.currentGameId
        self.serverCodecModeSupport = serverInfo.serverCodecModeSupport
        if authenticatedOverHTTPS {
            self.isPaired = serverInfo.pairStatus
        }
        self.state = .online
    }
}

private enum BoxArtDiskCache {
    private static var cacheDirectory: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("BoxArt", isDirectory: true)
    }

    static func load(key: String) -> CGImage? {
        guard let url = cacheDirectory?.appendingPathComponent("\(key).img"),
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        return decodeImage(from: data)
    }

    static func decodeImage(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    static func save(data: Data, key: String) {
        guard let dir = cacheDirectory else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("\(key).img")
        try? data.write(to: url, options: .atomic)
    }
}

public struct StreamSizes: Equatable, Sendable {
    public var metrics: StreamSceneMetrics
    public var pixelSize: CGSize
    public var nativeForStream: CGSize
    public var safePixelSize: CGSize
    public var usesDeckPicture: Bool

    public init(
        metrics: StreamSceneMetrics,
        pixelSize: CGSize,
        nativeForStream: CGSize,
        safePixelSize: CGSize,
        usesDeckPicture: Bool
    ) {
        self.metrics = metrics
        self.pixelSize = pixelSize
        self.nativeForStream = nativeForStream
        self.safePixelSize = safePixelSize
        self.usesDeckPicture = usesDeckPicture
    }
}

public struct StreamRestartPlan: Equatable, Sendable {
    public var settings: StreamSettings
    public var sizes: StreamSizes

    public init(settings: StreamSettings, sizes: StreamSizes) {
        self.settings = settings
        self.sizes = sizes
    }
}
