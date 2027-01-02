import AppIntents
import SwiftUI
import UIKit

@main
struct StarlightApp: App {
    @UIApplicationDelegateAdaptor(StarlightAppDelegate.self) private var appDelegate
    @State private var model: AppModel

    init() {
        let appModel = AppModel()
        _model = State(initialValue: appModel)
        AppDependencyManager.shared.add(dependency: appModel)
        appModel.refreshAppShortcuts = { StarlightShortcuts.updateAppShortcutParameters() }
    }

    var body: some Scene {
        WindowGroup {
            RootContentView(model: model)
        }
        .commands { LibraryCommands(model: model) }
    }
}

private struct LibraryCommands: Commands {
    let model: AppModel

    var body: some Commands {
        let context = model.shortcutContext
        CommandGroup(replacing: .newItem) {
            Button("Add Host") { model.presentAddHost() }
                .keyboardShortcut("n")
                .disabled(!context.isEnabled(.addHost))
        }
        CommandGroup(replacing: .appSettings) {
            Button("Settings") { model.presentSettings() }
                .keyboardShortcut(",")
                .disabled(!context.isEnabled(.settings))
        }
        CommandMenu("Hosts") {
            Button("Refresh Hosts") { Task { await model.refreshAllHosts() } }
                .keyboardShortcut("r")
                .disabled(!context.isEnabled(.refreshHosts))
        }
    }
}

private struct RootContentView: View {
    @Bindable var model: AppModel
    @State private var windowID = UUID()
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var selectedHostID: UUID?
    @Environment(\.displayScale) private var displayScale
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    private var selectedHost: Host? {
        guard let selectedHostID else { return nil }
        return model.hosts.first(where: { $0.id == selectedHostID })
    }

    private var windowStreamBinding: Binding<ActiveStreamContext?> {
        Binding(
            get: {
                guard let active = model.activeStream,
                      ExternalDisplayRoutingPolicy.showsInWindow(target: model.streamDisplayTarget, windowID: windowID) else {
                    return nil
                }
                return active
            },
            set: { newValue in
                if newValue == nil {
                    model.closeStreamIfOwned(by: windowID)
                }
            }
        )
    }

    private var replacementDialogTitle: String {
        guard let pending = model.pendingStreamReplacement else { return "" }
        return "End \(pending.current.appTitle) and start \(pending.targetApp.title)?"
    }

    private var libraryContent: some View {
        let scale = displayScale
        return LibraryPoseContainer {
            NavigationSplitView(columnVisibility: $columnVisibility) {
                HostListView(
                    model: model,
                    selectedHostID: $selectedHostID,
                    windowID: windowID,
                    isSplitSidebar: horizontalSizeClass == .regular
                )
            } detail: {
                if let host = selectedHost {
                    HostDetailView(host: host, model: model, windowID: windowID)
                } else {
                    ContentUnavailableView {
                        Label("Select a Host", systemImage: "desktopcomputer")
                    } description: {
                        Text("Choose a PC from the list to browse apps and start streaming.")
                    }
                }
            }
            .navigationSplitViewStyle(.balanced)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if ExternalDisplayRoutingPolicy.showsExternalPanel(
                isPad: model.isPadDevice,
                hasHinge: model.hasHinge,
                sessionActive: model.activeStream != nil,
                target: model.streamDisplayTarget
            ), let context = model.activeStream, let session = model.activeSession {
                ExternalDisplayStreamPanel(
                    context: context,
                    session: session,
                    model: model,
                    windowID: windowID
                )
            }
        }
        .background(
            DisplayCapabilitiesObserver(
                onUpdate: { maxFPS, supportsHDR in
                    if model.maxDisplayFPS != maxFPS {
                        model.maxDisplayFPS = maxFPS
                    }
                    if model.displaySupportsHDR != supportsHDR {
                        model.displaySupportsHDR = supportsHDR
                    }
                },
                onSceneDisconnect: {
                    model.unregisterWindow(windowID)
                }
            )
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
        )
        .onGeometryChange(for: StreamSceneMetrics.self) { proxy in
            StreamSceneMetrics(sizeInsideSafeArea: proxy.size, safeAreaInsets: proxy.safeAreaInsets, scale: scale)
        } action: { metrics in
            if model.activeWindowID == nil || model.activeWindowID == windowID {
                model.updateScene(metrics)
            }
        }
        .onHingeChange { _, new in
            if new.hinge != nil, !model.hasHinge { model.hasHinge = true }
        }
        .overlay {
            #if DEBUG
            if model.demoMode, !model.demoListing {
                DebugOrientationMarker()
            }
            #endif
        }
    }

    var body: some View {
        let isModalWindow = model.isModalTarget(windowID: windowID)
        return libraryContent
        .sheet(isPresented: Binding(
            get: { isModalWindow && model.isShowingAddHost },
            set: { if !$0 { model.isShowingAddHost = false } }
        )) {
            AddHostSheet(model: model, windowID: windowID) { added in
                selectedHostID = added.id
            }
        }
        .sheet(isPresented: Binding(
            get: { isModalWindow && model.isShowingSettings },
            set: { if !$0 { model.isShowingSettings = false } }
        )) {
            SettingsView(model: model)
        }
        .sheet(item: Binding(
            get: { isModalWindow ? model.pairingTargetHost : nil },
            set: { if $0 == nil { model.pairingTargetHost = nil } }
        )) { host in
            PairingSheet(host: host, model: model)
        }
        .background(
            StreamFullScreenPresenter(item: windowStreamBinding) { streamContext, onClose in
                StreamView(context: streamContext, model: model, onClose: onClose)
            }
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
        )
        .confirmationDialog(
            replacementDialogTitle,
            isPresented: Binding(
                get: { isModalWindow && windowStreamBinding.wrappedValue == nil && model.pendingStreamReplacement != nil },
                set: { if !$0 { model.pendingStreamReplacement = nil } }
            ),
            titleVisibility: .visible,
            presenting: model.pendingStreamReplacement
        ) { _ in
            Button("End Current Stream and Start", role: .destructive) {
                Task { await model.confirmPendingStreamReplacement() }
            }
            Button("Cancel", role: .cancel) {
                model.pendingStreamReplacement = nil
            }
        } message: { pending in
            Text("Starlight runs one stream at a time. Ending \(pending.current.appTitle) on \(pending.current.hostName) disconnects that window without quitting the app on the PC.")
        }
        .modifier(RouteLaunchDialog(model: model, isModalWindow: isModalWindow))
        .alert(
            model.bannerError?.title ?? "Error",
            isPresented: Binding(
                get: { isModalWindow && model.bannerError != nil },
                set: { if !$0 { model.bannerError = nil } }
            ),
            presenting: model.bannerError
        ) { _ in
            Button("OK", role: .cancel) {
                model.bannerError = nil
            }
        } message: { error in
            Text(error.localizedDescription)
        }
        .alert(
            model.networkTestResult?.title ?? "Network Test",
            isPresented: Binding(
                get: { isModalWindow && model.networkTestResult != nil },
                set: { if !$0 { model.networkTestResult = nil } }
            ),
            presenting: model.networkTestResult
        ) { result in
            if case .portsBlocked = result.outcome {
                Button("Connection Help") {
                    openURL(NetworkTester.helpURL)
                    model.networkTestResult = nil
                }
            }
            Button("OK", role: .cancel) {
                model.networkTestResult = nil
            }
        } message: { result in
            Text(result.summary)
        }
        .alert(
            "Rename Host",
            isPresented: Binding(
                get: { isModalWindow && model.hostPendingRename != nil },
                set: { if !$0 { model.hostPendingRename = nil } }
            ),
            presenting: model.hostPendingRename
        ) { host in
            TextField("Host name", text: $model.renameHostDraft)
            Button("Save") {
                model.renameHost(host.id, to: model.renameHostDraft)
                model.hostPendingRename = nil
            }
            .disabled(model.renameHostDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) {
                model.hostPendingRename = nil
            }
        } message: { host in
            Text("Enter a display name for \(host.displayAddress).")
        }
        .alert(
            "Host Status",
            isPresented: Binding(
                get: { isModalWindow && model.statusNotice != nil },
                set: { if !$0 { model.statusNotice = nil } }
            ),
            presenting: model.statusNotice
        ) { _ in
            Button("OK", role: .cancel) {
                model.statusNotice = nil
            }
        } message: { notice in
            Text(notice)
        }
        .sceneAccessory {
            if model.isPadDevice && !model.hasHinge {
                ExternalNonInteractiveAccessory(
                    isEnabled: Binding(
                        get: { model.activeStream != nil && model.streamDisplayTarget == .externalDisplay },
                        set: { _ in }
                    )
                ) {
                    if let context = model.activeStream, let session = model.activeSession {
                        ExternalStreamDisplayView(
                            context: context,
                            session: session,
                            model: model
                        )
                    } else {
                        Color.black.ignoresSafeArea()
                    }
                }
                .onAvailabilityChange { available in
                    model.updateExternalDisplayAvailable(available)
                }
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                model.activateWindow(windowID)
            }
        }
        .onChange(of: selectedHostID) { _, newID in
            if model.activeWindowID == windowID {
                model.selectedHostID = newID
            }
        }
        .onChange(of: model.selectedHostID) { _, newID in
            if isModalWindow && selectedHostID != newID {
                selectedHostID = newID
                if newID != nil {
                    columnVisibility = .detailOnly
                }
            }
        }
        .onOpenURL { url in
            Task { await model.handleOpenURL(url, fromWindowID: windowID) }
        }
        .onAppear {
            model.registerWindow(windowID)
            if model.bootstrapIfNeeded() {
                #if DEBUG
                model.applyLaunchArguments()
                #endif
                model.startCloudSync()
                model.startDiscovery()
                Task { await model.refreshAllHosts() }
            }
            if selectedHostID == nil {
                selectedHostID = model.selectedHostID
            }
            #if DEBUG
            if model.demoMode, selectedHost != nil, !model.demoStream {
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(400))
                    columnVisibility = .detailOnly
                }
            }
            if let demoURL = model.consumeDemoOpenURL() {
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(450))
                    await model.handleOpenURL(demoURL, fromWindowID: windowID, confirmLaunch: false)
                }
            }
            #endif
        }
    }
}

// Kept out of RootContentView.body, which is at the type checker's limit.
private struct RouteLaunchDialog: ViewModifier {
    let model: AppModel
    let isModalWindow: Bool

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                model.pendingRouteLaunch.map { "Start \($0.app.title) on \($0.host.name)?" } ?? "",
                isPresented: Binding(
                    get: { isModalWindow && model.pendingRouteLaunch != nil },
                    set: { if !$0 { model.pendingRouteLaunch = nil } }
                ),
                titleVisibility: .visible,
                presenting: model.pendingRouteLaunch
            ) { pending in
                Button("Start \(pending.app.title)") {
                    model.confirmPendingRouteLaunch()
                }
                Button("Cancel", role: .cancel) {
                    model.pendingRouteLaunch = nil
                }
            } message: { _ in
                Text("A link opened Starlight and asked to start this stream.")
            }
    }
}

private struct DisplayCapabilitiesObserver: UIViewRepresentable {
    let onUpdate: (Int, Bool) -> Void
    let onSceneDisconnect: () -> Void

    func makeUIView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.onUpdate = onUpdate
        view.onSceneDisconnect = onSceneDisconnect
        return view
    }

    func updateUIView(_ uiView: ObserverView, context: Context) {
        uiView.onUpdate = onUpdate
        uiView.onSceneDisconnect = onSceneDisconnect
        uiView.reportCapabilities()
    }

    final class ObserverView: UIView {
        var onUpdate: ((Int, Bool) -> Void)?
        var onSceneDisconnect: (() -> Void)?
        private weak var observedScene: UIWindowScene?
        private var disconnectToken: NSObjectProtocol?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            attachSceneObserverIfNeeded()
            reportCapabilities()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            reportCapabilities()
        }

        private func attachSceneObserverIfNeeded() {
            guard let scene = window?.windowScene, observedScene !== scene else { return }
            if let disconnectToken {
                NotificationCenter.default.removeObserver(disconnectToken)
            }
            observedScene = scene
            disconnectToken = NotificationCenter.default.addObserver(
                forName: UIScene.didDisconnectNotification,
                object: scene,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.onSceneDisconnect?()
                }
            }
        }

        func reportCapabilities() {
            guard let screen = window?.windowScene?.screen else { return }
            let maxFPS = max(60, screen.maximumFramesPerSecond)
            let supportsHDR = screen.potentialEDRHeadroom > 1.0
            onUpdate?(maxFPS, supportsHDR)
        }
    }
}
