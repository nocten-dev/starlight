import SwiftUI
import UIKit

@main
struct StarlightApp: App {
    @UIApplicationDelegateAdaptor(StarlightAppDelegate.self) private var appDelegate
    @State private var model = AppModel()
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some Scene {
        WindowGroup {
            RootContentView(model: model, columnVisibility: $columnVisibility)
        }
        .commands { LibraryCommands(model: model) }
    }
}

private struct LibraryCommands: Commands {
    let model: AppModel

    var body: some Commands {
        let context = model.shortcutContext
        CommandGroup(replacing: .newItem) {
            Button("Add Host") { model.isShowingAddHost = true }
                .keyboardShortcut("n")
                .disabled(!context.isEnabled(.addHost))
        }
        CommandGroup(replacing: .appSettings) {
            Button("Settings") { model.isShowingSettings = true }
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
    @Binding var columnVisibility: NavigationSplitViewVisibility
    @Environment(\.displayScale) private var displayScale
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.openURL) private var openURL

    var body: some View {
        let scale = displayScale
        return LibraryPoseContainer {
            NavigationSplitView(columnVisibility: $columnVisibility) {
                HostListView(model: model, isSplitSidebar: horizontalSizeClass == .regular)
            } detail: {
                if let host = model.selectedHost {
                    HostDetailView(host: host, model: model)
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
        .background(
            DisplayCapabilitiesObserver { maxFPS, supportsHDR in
                if model.maxDisplayFPS != maxFPS {
                    model.maxDisplayFPS = maxFPS
                }
                if model.displaySupportsHDR != supportsHDR {
                    model.displaySupportsHDR = supportsHDR
                }
            }
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
        )
        .onGeometryChange(for: StreamSceneMetrics.self) { proxy in
            StreamSceneMetrics(sizeInsideSafeArea: proxy.size, safeAreaInsets: proxy.safeAreaInsets, scale: scale)
        } action: { metrics in
            model.updateScene(metrics)
        }
        .onHingeChange { _, new in
            if new.hinge != nil, !model.hasHinge { model.hasHinge = true }
        }
        .overlay {
            #if DEBUG
            if model.demoMode {
                DebugOrientationMarker()
            }
            #endif
        }
        .sheet(isPresented: $model.isShowingAddHost) {
            AddHostSheet(model: model)
        }
        .sheet(isPresented: $model.isShowingSettings) {
            SettingsView(model: model)
        }
        .sheet(item: $model.pairingTargetHost) { host in
            PairingSheet(host: host, model: model)
        }
        .background(
            StreamFullScreenPresenter(item: $model.activeStream) { streamContext, onClose in
                StreamView(context: streamContext, model: model, onClose: onClose)
            }
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
        )
        .alert(
            model.bannerError?.title ?? "Error",
            isPresented: Binding(
                get: { model.bannerError != nil },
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
                get: { model.networkTestResult != nil },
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
                get: { model.hostPendingRename != nil },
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
                get: { model.statusNotice != nil },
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
        .onAppear {
            #if DEBUG
            model.applyLaunchArguments()
            if model.demoMode, model.selectedHost != nil {
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(400))
                    columnVisibility = .detailOnly
                }
            }
            #endif
            model.startDiscovery()
            Task { await model.refreshAllHosts() }
        }
    }
}

private struct DisplayCapabilitiesObserver: UIViewRepresentable {
    let onUpdate: (Int, Bool) -> Void

    func makeUIView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.onUpdate = onUpdate
        return view
    }

    func updateUIView(_ uiView: ObserverView, context: Context) {
        uiView.onUpdate = onUpdate
        uiView.reportCapabilities()
    }

    final class ObserverView: UIView {
        var onUpdate: ((Int, Bool) -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            reportCapabilities()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            reportCapabilities()
        }

        func reportCapabilities() {
            guard let screen = window?.windowScene?.screen else { return }
            let maxFPS = max(60, screen.maximumFramesPerSecond)
            let supportsHDR = screen.potentialEDRHeadroom > 1.0
            onUpdate?(maxFPS, supportsHDR)
        }
    }
}
