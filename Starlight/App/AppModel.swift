import CoreGraphics
import Foundation
import Observation
import UIKit

struct ActiveStreamContext: Identifiable, Equatable {
    let id = UUID()
    let host: Host
    let app: StreamApp
    let isResume: Bool
    var ownerWindowID: UUID? = nil
}

struct PendingAppSwitch: Identifiable, Equatable {
    let id = UUID()
    let host: Host
    let app: StreamApp
    let runningTitle: String
    var requestingWindowID: UUID? = nil
}

struct PendingStreamReplacement: Identifiable, Equatable {
    let id = UUID()
    let current: StreamSummary
    let targetHost: Host
    let targetApp: StreamApp
    let requestingWindowID: UUID?
}

@MainActor
@Observable
final class AppModel {
    var hosts: [Host] = []
    var selectedHostID: UUID?
    var settings: StreamSettings
    private(set) var currentScene: StreamSceneMetrics?
    var hasHinge = false
    private(set) var lastSeenScenes: [StreamScreen: StreamSceneMetrics] = [:]
    var maxDisplayFPS: Int = 120
    var displaySupportsHDR: Bool = true

    var appsByHostID: [UUID: [StreamApp]] = [:]
    var hiddenAppIDsByHostID: [UUID: Set<Int>] = [:]
    var boxArtByKey: [String: UIImage] = [:]
    var loadingAppsHostIDs: Set<UUID> = []
    var refreshingHosts = false

    var isShowingAddHost = false
    var isShowingSettings = false
    var pairingTargetHost: Host?
    var hostPendingRename: Host?
    var renameHostDraft = ""
    var activeStream: ActiveStreamContext? {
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
    var pendingSwitch: PendingAppSwitch?
    var pendingStreamReplacement: PendingStreamReplacement?
    var bannerError: StreamError?
    var statusNotice: String?

    private(set) var openWindowIDs: [UUID] = []
    private(set) var activeWindowID: UUID?
    var modalWindowID: UUID?
    private(set) var activeSession: MoonlightSession?
    private var activeSessionContextID: UUID?
    var streamDisplayTarget: StreamDisplayTarget = .window(nil)
    private(set) var externalDisplay: ExternalDisplayDescriptor?
    let isPadDevice: Bool
    private var hasBootstrapped = false

    var shortcutContext: KeyboardShortcutContext {
        KeyboardShortcutContext(
            streamActive: activeStream != nil,
            addHostShowing: isShowingAddHost,
            settingsShowing: isShowingSettings,
            pairingShowing: pairingTargetHost != nil
        )
    }

    var isRunningNetworkTest = false
    var networkTestResult: NetworkTestResult?

    let discovery = HostDiscovery()
    let identityStore: ClientIdentityStore
    let httpClient: HostHTTPClient
    let pairingService: PairingService

    private let settingsStore: SettingsStore
    private let cloudSync: CloudSyncStore
    private let stunLookup: any StunExternalAddressLookup
    private let pathProbe: @Sendable () async -> StreamPathSnapshot
    @ObservationIgnored nonisolated(unsafe) private var cloudObserver: NSObjectProtocol?
    private var inFlightBoxArtKeys: Set<String> = []
    private var inFlightStunHostIDs: Set<UUID> = []
    private var lastPathNetworkKeyByHostID: [UUID: String] = [:]
    private(set) var demoMode = false
    private(set) var demoStream = false
    private(set) var demoRefused = false
    private(set) var demoPortsBlocked = false
    private(set) var demoEditControls = false
    private(set) var demoOpenURL: URL?
    private(set) var demoVideoAspect: CGFloat = 16.0 / 9.0
    private(set) var demoStreamPixels = CGSize(width: 1920, height: 1080)
    private(set) var demoRailRevealed = false

    init(
        settingsStore: SettingsStore = SettingsStore(),
        identityStore: ClientIdentityStore = ClientIdentityStore(),
        transport: any HostTransport = NWHostTransport(),
        isPadDevice: Bool = UIDevice.current.userInterfaceIdiom == .pad,
        stunLookup: any StunExternalAddressLookup = LimelightStunClient(),
        pathProbe: @escaping @Sendable () async -> StreamPathSnapshot = { await StreamPathProbe.currentPath() },
        cloudBacking: any CloudKeyValueBacking = UbiquitousKeyValueBacking()
    ) {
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

    func startCloudSync() {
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

    func syncWithCloud(now: Date = Date()) {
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
        settingsStore.saveHosts(hosts)
        guard !demoMode else { return }
        cloudSync.recordLocalHostsChanged(
            hosts: hosts,
            removedHostIDs: removedHostIDs,
            localClientUniqueId: identityStore.loadExistingUniqueId(),
            localClientCert: identityStore.loadExistingCertFingerprint(),
            syncEnabled: settings.iCloudSyncEnabled
        )
    }

    var selectedHost: Host? {
        guard let selectedHostID else { return nil }
        return hosts.first(where: { $0.id == selectedHostID })
    }

    var clientUniqueIdPreview: String {
        (try? identityStore.loadOrCreate().uniqueId) ?? "Unavailable"
    }

    func updateSettings(_ newSettings: StreamSettings) {
        let wasSyncEnabled = settings.iCloudSyncEnabled
        var clamped = newSettings
        clamped.clamp()
        settings = clamped
        settingsStore.saveSettings(clamped)
        guard !demoMode else { return }
        if !wasSyncEnabled && clamped.iCloudSyncEnabled {
            syncWithCloud()
        } else {
            cloudSync.recordLocalSettingsChanged(clamped, syncEnabled: clamped.iCloudSyncEnabled)
        }
    }

    func updateControlLayoutConfig(_ config: OnScreenControlsConfiguration) {
        var clamped = config
        clamped.clamp()
        settings.controlLayoutConfig = clamped
        var persisted = settingsStore.loadSettings()
        persisted.controlLayoutConfig = clamped
        settingsStore.saveSettings(persisted)
    }

    func updateDuoPosePreset(
        for key: DuoPosePresetKey,
        deckMode: StreamDeckMode? = nil,
        touchMode: TouchInputMode? = nil
    ) {
        settings.duoPosePresets.update(deckMode: deckMode, touchMode: touchMode, for: key)
        guard !demoMode else { return }
        var persisted = settingsStore.loadSettings()
        persisted.duoPosePresets.update(deckMode: deckMode, touchMode: touchMode, for: key)
        settingsStore.saveSettings(persisted)
    }

    func updateScene(_ metrics: StreamSceneMetrics) {
        guard metrics.nativePixels.width > 0, metrics.nativePixels.height > 0 else { return }
        if currentScene != metrics { currentScene = metrics }
    }

    func recordStreamScene(_ metrics: StreamSceneMetrics) {
        let screen = StreamScreen.classify(nativePixels: metrics.nativePixels)
        guard screen.accepts(metrics), lastSeenScenes[screen] != metrics else { return }
        lastSeenScenes[screen] = metrics
        settingsStore.saveScenes(lastSeenScenes)
    }

    var scenePixelSize: CGSize {
        currentScene?.nativePixels ?? CGSize(width: 1920, height: 1080)
    }

    var sceneSafeAreaPixelSize: CGSize {
        currentScene.map { safeAreaPixels(for: $0) } ?? scenePixelSize
    }

    private var railBesidePicture: Bool { settings.railMode != .off }

    func safeAreaPixels(for metrics: StreamSceneMetrics) -> CGSize {
        guard hasHinge else { return metrics.streamSafeSize(screen: nil, railBeside: railBesidePicture) }
        let screen = StreamScreen.classify(nativePixels: metrics.nativePixels)
        let source = metrics.isLandscape ? metrics : (lastSeenScenes[screen] ?? screen.tableMetrics)
        return source.streamSafeSize(screen: screen, railBeside: railBesidePicture)
    }

    func deckPicturePixels(for metrics: StreamSceneMetrics, fold: StreamFold? = nil) -> CGSize? {
        hasHinge ? metrics.deckPicturePixels(fold: fold) : nil
    }

    func screenSizes(for screen: StreamScreen, scene sceneOverride: StreamSceneMetrics? = nil) -> StreamScreenSizes {
        let sizes = StreamScreenSizes(screen: screen, seen: lastSeenScenes[screen], railBeside: railBesidePicture)
        guard screen == .inner, let scene = sceneOverride ?? currentScene, let deck = deckPicturePixels(for: scene) else { return sizes }
        return StreamScreenSizes(native: deck, safeArea: sizes.safeArea)
    }

    func streamSizes(for metrics: StreamSceneMetrics, fold: StreamFold?) -> StreamSizes {
        let pixelSize = CGSize(
            width: max(metrics.nativePixels.width, 320 * metrics.scale),
            height: max(metrics.nativePixels.height, 240 * metrics.scale)
        )
        let safeArea = safeAreaPixels(for: metrics)
        let safePixelSize = CGSize(
            width: max(safeArea.width, 320 * metrics.scale),
            height: max(safeArea.height, 240 * metrics.scale)
        )
        let deck = deckPicturePixels(for: metrics, fold: fold)
        return StreamSizes(
            metrics: metrics,
            pixelSize: pixelSize,
            nativeForStream: deck ?? pixelSize,
            safePixelSize: safePixelSize,
            usesDeckPicture: deck != nil
        )
    }

    func restartPlan(
        metrics: StreamSceneMetrics,
        fold: StreamFold?,
        pose: StreamPose,
        streamWidth: Int,
        streamHeight: Int
    ) -> StreamRestartPlan? {
        let sizes = streamSizes(for: metrics, fold: fold)
        if hasHinge {
            guard pose == .upright || pose == .laptop, sizes.usesDeckPicture else { return nil }
        }
        let settings = settingsForStream(nativePixels: sizes.pixelSize)
        let target = settings.resolution.dimensions(
            nativeSize: sizes.nativeForStream,
            safeAreaSize: sizes.safePixelSize,
            customWidth: settings.customWidth,
            customHeight: settings.customHeight
        )
        guard StreamRestartPolicy.offersRestart(
            currentWidth: streamWidth,
            currentHeight: streamHeight,
            targetWidth: target.width,
            targetHeight: target.height
        ) else { return nil }
        return StreamRestartPlan(settings: settings, sizes: sizes)
    }

    func settingsForStream(nativePixels: CGSize) -> StreamSettings {
        guard hasHinge else { return settings }
        return settings.applying(StreamScreen.classify(nativePixels: nativePixels))
    }

    var currentResolutionDimensions: (width: Int, height: Int) {
        settings.resolution.dimensions(
            nativeSize: scenePixelSize,
            safeAreaSize: sceneSafeAreaPixelSize,
            customWidth: settings.customWidth,
            customHeight: settings.customHeight
        )
    }

    func startDiscovery() {
        guard !demoMode else { return }
        discovery.start()
    }

    func stopDiscovery() {
        discovery.stop()
    }

    func undiscoveredNearbyHosts() -> [DiscoveredHost] {
        let savedAddresses = Set(hosts.flatMap(\.endpoints).map { $0.address.lowercased() })
        return discovery.discoveredHosts.filter { !savedAddresses.contains($0.address.lowercased()) }
    }

    func addHost(address rawAddress: String, httpPort: Int, customName: String?) async throws -> Host {
        let trimmed = rawAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains(" "),
              !trimmed.contains("/"),
              httpPort > 0 && httpPort <= 65535 else {
            throw StreamError.invalidAddress(rawAddress)
        }

        let custom = customName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasCustom = (custom?.isEmpty == false)
        let displayName = hasCustom ? custom! : trimmed

        var host = Host(name: displayName, hasCustomName: hasCustom, address: trimmed, httpPort: httpPort)
        do {
            let info = try await httpClient.fetchServerInfo(host: host, useHTTPS: false)
            host.apply(serverInfo: info, authenticatedOverHTTPS: false)
        } catch {
            host.state = .offline
        }

        saveOrUpdateHost(host)
        return hosts.first { $0.id == selectedHostID } ?? host
    }

    func beginRenameHost(_ host: Host) {
        renameHostDraft = host.name
        hostPendingRename = host
    }

    func renameHost(_ hostID: UUID, to newName: String) {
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

    func addDiscoveredHost(_ discovered: DiscoveredHost) async {
        let host = Host(name: discovered.name, address: discovered.address, httpPort: discovered.port)
        saveOrUpdateHost(host)
        await refreshHost(host.id)
    }

    func removeHost(_ host: Host) {
        hosts.removeAll { $0.id == host.id }
        appsByHostID.removeValue(forKey: host.id)
        hiddenAppIDsByHostID.removeValue(forKey: host.id)
        lastPathNetworkKeyByHostID.removeValue(forKey: host.id)
        if selectedHostID == host.id {
            selectedHostID = hosts.first?.id
        }
        persistHosts(removedHostIDs: [host.id])
        settingsStore.saveCachedApps(appsByHostID)
        settingsStore.saveHiddenApps(hiddenAppIDsByHostID)
        refreshShortcutParametersIfNeeded()
    }

    func wakeHost(_ host: Host) async {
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

    func runNetworkTest() async {
        guard !isRunningNetworkTest else { return }
        isRunningNetworkTest = true
        defer { isRunningNetworkTest = false }
        networkTestResult = await NetworkTester.run()
    }

    func isAppHidden(_ appId: Int, on hostID: UUID) -> Bool {
        hiddenAppIDsByHostID[hostID]?.contains(appId) ?? false
    }

    func hiddenCount(for hostID: UUID) -> Int {
        hiddenAppIDsByHostID[hostID]?.count ?? 0
    }

    func setAppHidden(_ hidden: Bool, appId: Int, on hostID: UUID) {
        var set = hiddenAppIDsByHostID[hostID] ?? []
        if hidden {
            set.insert(appId)
        } else {
            set.remove(appId)
        }
        hiddenAppIDsByHostID[hostID] = set
        settingsStore.saveHiddenApps(hiddenAppIDsByHostID)
    }

    func refreshAllHosts() async {
        guard !demoMode else { return }
        refreshingHosts = true
        defer { refreshingHosts = false }
        let ids = hosts.map(\.id)
        for id in ids {
            await refreshHost(id)
        }
    }

    func refreshHost(_ hostID: UUID) async {
        guard !demoMode, let initialIndex = hosts.firstIndex(where: { $0.id == hostID }) else { return }
        var host = hosts[initialIndex]
        do {
            let useHTTPS = host.isPaired && (host.serverCertPEM?.isEmpty == false)
            let resolved = try await httpClient.fetchServerInfoResolved(host: host, useHTTPS: useHTTPS)
            guard !Task.isCancelled else { return }
            host.apply(serverInfo: resolved.info, authenticatedOverHTTPS: useHTTPS)
            if let index = hosts.firstIndex(where: { $0.id == hostID }) {
                hosts[index] = host
                persistHosts()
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
            if Self.isCancellation(error) {
                return
            }
            if host.isPaired {
                do {
                    let resolved = try await httpClient.fetchServerInfoResolved(host: host, useHTTPS: false)
                    guard !Task.isCancelled else { return }
                    host.apply(serverInfo: resolved.info, authenticatedOverHTTPS: false)
                    // a timeout or a dropped handshake over https says nothing about the pairing,
                    // only a host turning the client away does
                    if Self.hostRejectedClient(error) {
                        host.isPaired = false
                        host.pairedWithClientUniqueId = nil
                        host.pairedWithClientCert = nil
                    }
                    if let index = hosts.firstIndex(where: { $0.id == hostID }) {
                        hosts[index] = host
                        persistHosts()
                    }
                    await refreshExternalAddressIfNeeded(
                        hostID: hostID,
                        reachedEndpoint: resolved.endpoint,
                        externalPort: resolved.info.externalPort
                    )
                    return
                } catch {
                    if Self.isCancellation(error) {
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

    nonisolated static func hostRejectedClient(_ error: Error) -> Bool {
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
        guard !Task.isCancelled else { return }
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
        guard !Task.isCancelled, let index = hosts.firstIndex(where: { $0.id == hostID }) else { return }
        let port = externalPort ?? hosts[index].httpPort
        _ = StunExternalAddressPolicy.applyResult(wanIP, port: port, to: &hosts[index], now: Date())
        persistHosts()
    }

    func loadApps(for host: Host) async {
        guard !demoMode, host.isPaired else { return }
        loadingAppsHostIDs.insert(host.id)
        defer { loadingAppsHostIDs.remove(host.id) }

        do {
            let apps = try await httpClient.fetchAppList(host: host)
            guard !Task.isCancelled else { return }
            appsByHostID[host.id] = apps
            settingsStore.saveCachedApps(appsByHostID)
            refreshShortcutParametersIfNeeded()
        } catch {
            if Self.isCancellation(error) {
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

    func loadBoxArtIfNeeded(host: Host, app: StreamApp) async {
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
            if let image = UIImage(data: data) {
                boxArtByKey[key] = image
                BoxArtDiskCache.save(data: data, key: key)
            }
        } catch {
            // Missing box art is common for custom apps; fall back to placeholder artwork.
        }
    }

    func boxArtImage(hostID: UUID, appID: Int) -> UIImage? {
        boxArtByKey[boxArtKey(hostID: hostID, appID: appID)]
    }

    func completePairing(for hostID: UUID, outcome: PairingOutcome) {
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

    var activeStreamSummary: StreamSummary? {
        guard let activeStream else { return nil }
        return StreamSummary(
            windowID: activeStream.ownerWindowID,
            hostID: activeStream.host.id,
            hostName: activeStream.host.name,
            appID: activeStream.app.id,
            appTitle: activeStream.app.title
        )
    }

    func registerWindow(_ id: UUID) {
        if !openWindowIDs.contains(id) {
            openWindowIDs.insert(id, at: 0)
        }
        if activeWindowID == nil {
            activeWindowID = id
        }
    }

    func activateWindow(_ id: UUID) {
        openWindowIDs.removeAll { $0 == id }
        openWindowIDs.insert(id, at: 0)
        activeWindowID = id
    }

    func unregisterWindow(_ id: UUID) {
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

    func isModalTarget(windowID: UUID) -> Bool {
        let target = modalWindowID ?? activeWindowID ?? openWindowIDs.first
        return target == nil || target == windowID
    }

    func presentAddHost(in windowID: UUID? = nil) {
        modalWindowID = windowID ?? activeWindowID
        isShowingAddHost = true
    }

    func presentSettings(in windowID: UUID? = nil) {
        modalWindowID = windowID ?? activeWindowID
        isShowingSettings = true
    }

    func presentPairing(for host: Host, in windowID: UUID? = nil) {
        modalWindowID = windowID ?? activeWindowID
        pairingTargetHost = host
    }

    func bootstrapIfNeeded() -> Bool {
        guard !hasBootstrapped else { return false }
        hasBootstrapped = true
        return true
    }

    func ensureSession(for context: ActiveStreamContext) -> MoonlightSession {
        if activeSessionContextID == context.id, let activeSession {
            return activeSession
        }
        let created = MoonlightSession(httpClient: httpClient)
        activeSession = created
        activeSessionContextID = context.id
        return created
    }

    func endActiveStream() {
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

    func endActiveStreamAndWait() async {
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

    func clearEndedStream(id: UUID) {
        guard activeStream?.id == id else { return }
        let hostID = activeStream?.host.id
        activeSession = nil
        activeSessionContextID = nil
        activeStream = nil
        syncExternalDisplayPresentation()
        refreshAfterStreamEnd(hostID: hostID)
    }

    func markRunning(hostID: UUID, appID: Int) {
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

    func updateExternalDisplayAvailable(_ available: Bool) {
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

    func handleExternalDisplayMetrics(_ descriptor: ExternalDisplayDescriptor, for context: ActiveStreamContext) {
        updateExternalDisplay(descriptor)
        guard activeStream?.id == context.id,
              streamDisplayTarget == .externalDisplay else { return }
        startSessionForExternalDisplay(context)
    }

    func updateExternalDisplay(_ descriptor: ExternalDisplayDescriptor?) {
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

    func moveStreamToWindow(_ windowID: UUID) {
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
        #if DEBUG
        if demoStream {
            if demoRefused {
                session.enterDemoEnded(.serverError(code: 599, message: "MOONSHINE_SERVER_BUSY"))
            } else if demoPortsBlocked {
                session.enterDemoEnded(
                    StreamError.from(terminationCode: ML_ERROR_NO_VIDEO_TRAFFIC),
                    isRemoteOrTunnel: settings.networkMode == .remote
                )
            } else {
                let width = Int(externalDisplay?.pixelSize.width ?? demoStreamPixels.width)
                let height = Int(externalDisplay?.pixelSize.height ?? demoStreamPixels.height)
                session.enterDemoStreaming(width: width, height: height)
            }
            return
        }
        #endif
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
            UIApplication.shared.isIdleTimerDisabled = true
            StreamPointerState.shared.setExternalDisplay(true)
        } else {
            StreamPointerState.shared.setExternalDisplay(false)
            if activeStream == nil {
                UIApplication.shared.isIdleTimerDisabled = false
            }
        }
    }

    func closeStreamIfOwned(by windowID: UUID) {
        guard activeStream != nil,
              ExternalDisplayRoutingPolicy.showsInWindow(target: streamDisplayTarget, windowID: windowID) else {
            return
        }
        endActiveStream()
    }

    func launchOrResume(host: Host, app: StreamApp, fromWindowID: UUID? = nil) {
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

    /// Shared entry point for starlight:// URLs and App Intents so both routes stay identical to a tap.
    @discardableResult
    func handleRoute(_ route: StarlightRoute, fromWindowID: UUID? = nil) async -> StarlightRouteOutcome {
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
                launchOrResume(host: host, app: app, fromWindowID: targetWindow)
                return .startedStream(hostID: host.id, appID: app.id)
            case .switchApps(let runningTitle):
                launchOrResume(host: host, app: app, fromWindowID: targetWindow)
                return .promptedSwitch(hostID: host.id, runningTitle: runningTitle, targetAppID: app.id)
            }
        }
    }

    func handleOpenURL(_ url: URL, fromWindowID: UUID? = nil) async {
        switch StarlightURLParser.parse(url) {
        case .success(let route):
            _ = await handleRoute(route, fromWindowID: fromWindowID)
        case .failure(let error):
            modalWindowID = fromWindowID ?? activeWindowID
            statusNotice = error.userMessage
        }
    }

    func ensureCachedAppsLoadedForIntents() async {
        guard !demoMode else { return }
        let hasAnyCachedApps = appsByHostID.values.contains { !$0.isEmpty }
        guard !hasAnyCachedApps else { return }
        for host in hosts where host.isPaired {
            await loadApps(for: host)
        }
    }

    func confirmPendingStreamReplacement() async {
        guard let pending = pendingStreamReplacement else { return }
        pendingStreamReplacement = nil
        await endActiveStreamAndWait()
        let latestHost = hosts.first(where: { $0.id == pending.targetHost.id }) ?? pending.targetHost
        launchOrResume(host: latestHost, app: pending.targetApp, fromWindowID: pending.requestingWindowID)
    }

    /// Quits what the host is running, then starts the app the user asked for.
    /// A quit that fails leaves the banner error and starts nothing; a host that
    /// is still busy after a good quit says so.
    func confirmPendingSwitch() async {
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

    func quitRunningApp(on host: Host) async {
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

    func saveOrUpdateHost(_ host: Host) {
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

    private func refreshShortcutParametersIfNeeded() {
        guard !demoMode else { return }
        StarlightShortcuts.updateAppShortcutParameters()
    }

    nonisolated static func isSameHost(_ lhs: Host, _ rhs: Host) -> Bool {
        if let left = lhs.uniqueId, let right = rhs.uniqueId, !left.isEmpty, !right.isEmpty {
            return left.caseInsensitiveCompare(right) == .orderedSame
        }
        return lhs.hasEndpoint(address: rhs.address, port: rhs.httpPort)
            || rhs.hasEndpoint(address: lhs.address, port: lhs.httpPort)
    }

    nonisolated static func mergeSameHost(existing: Host, incoming: Host) -> Host {
        var merged = mergeReaddedHost(existing: existing, incoming: incoming)
        merged.address = existing.address
        merged.httpPort = existing.httpPort
        merged.alternateAddresses = existing.alternateAddresses
        for endpoint in [incoming.primaryEndpoint] + incoming.alternateAddresses {
            merged.addAlternate(endpoint)
        }
        return merged
    }

    nonisolated static func mergeReaddedHost(existing: Host, incoming: Host) -> Host {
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

    #if DEBUG
    func applyLaunchArguments(_ args: [String] = ProcessInfo.processInfo.arguments) {
        guard let idx = args.firstIndex(of: "-ui-screenshot"), idx + 1 < args.count else {
            return
        }
        let screen = args[idx + 1]
        demoMode = true
        discovery.stop()
        if let at = args.firstIndex(of: "-demo-aspect"), at + 1 < args.count {
            let parts = args[at + 1].split(separator: ":").compactMap { Double($0) }
            if parts.count == 2, parts[1] > 0 {
                demoVideoAspect = CGFloat(parts[0] / parts[1])
                demoStreamPixels = parts[0] >= 320
                    ? CGSize(width: parts[0], height: parts[1])
                    : CGSize(width: (1080 * parts[0] / parts[1]).rounded(), height: 1080)
            }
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
        appsByHostID[workstation.id] = [
            StreamApp(id: 101, title: "Steam Big Picture", isHDRSupported: true),
            StreamApp(id: 102, title: "Desktop", isHDRSupported: true),
            StreamApp(id: 103, title: "Hades II", isHDRSupported: false),
            StreamApp(id: 104, title: "Cyberpunk 2077", isHDRSupported: true),
            StreamApp(id: 105, title: "Elden Ring", isHDRSupported: true),
            StreamApp(id: 106, title: "Baldur's Gate 3", isHDRSupported: false),
            StreamApp(id: 107, title: "Forza Horizon 5", isHDRSupported: true),
            StreamApp(id: 108, title: "Hollow Knight", isHDRSupported: false),
            StreamApp(id: 109, title: "Doom Eternal", isHDRSupported: true),
            StreamApp(id: 110, title: "Disco Elysium", isHDRSupported: false)
        ]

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

    func consumeDemoOpenURL() -> URL? {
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

    static func load(key: String) -> UIImage? {
        guard let url = cacheDirectory?.appendingPathComponent("\(key).img"),
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        return UIImage(data: data)
    }

    static func save(data: Data, key: String) {
        guard let dir = cacheDirectory else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("\(key).img")
        try? data.write(to: url, options: .atomic)
    }
}

struct StreamSizes {
    var metrics: StreamSceneMetrics
    var pixelSize: CGSize
    var nativeForStream: CGSize
    var safePixelSize: CGSize
    var usesDeckPicture: Bool
}

struct StreamRestartPlan {
    var settings: StreamSettings
    var sizes: StreamSizes
}
