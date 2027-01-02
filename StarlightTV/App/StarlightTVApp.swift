import AppIntents
import AVFoundation
import StarlightCore
import SwiftUI
import UIKit

@main
struct StarlightTVApp: App {
    @State private var model: AppModel

    init() {
        let appModel = AppModel()
        _model = State(initialValue: appModel)
        AppDependencyManager.shared.add(dependency: appModel)
    }

    var body: some Scene {
        WindowGroup {
            TVRootView(model: model)
                .onOpenURL { url in
                    Task { await model.handleOpenURL(url) }
                }
        }
    }
}

private enum TVDestination: Hashable {
    case host(UUID)
    case settings
}

private struct TVRootView: View {
    @Bindable var model: AppModel
    @State private var path: [TVDestination] = []

    var body: some View {
        ZStack {
            NavigationStack(path: $path) {
                TVHostGridView(
                    model: model,
                    onSelectHost: { host in
                        model.selectedHostID = host.id
                        path.append(.host(host.id))
                    },
                    onOpenSettings: {
                        path.append(.settings)
                    }
                )
                .navigationDestination(for: TVDestination.self) { destination in
                    switch destination {
                    case .host(let hostID):
                        TVHostDetailView(hostID: hostID, model: model) {
                            path.removeAll()
                        }
                    case .settings:
                        TVSettingsView(model: model)
                    }
                }
            }
            .opacity(model.activeStream == nil ? 1 : 0)
            .allowsHitTesting(model.activeStream == nil)
            .disabled(model.activeStream != nil)
            .accessibilityHidden(model.activeStream != nil)

            if let streamContext = model.activeStream {
                TVStreamView(context: streamContext, model: model) {
                    model.clearEndedStream(id: streamContext.id)
                }
                .id(streamContext.id)
            }
        }
        .background(
            TVDisplayCapabilitiesObserver { pixelSize, maxFPS, supportsHDR in
                if pixelSize.width > 0, pixelSize.height > 0 {
                    model.updateScene(
                        StreamSceneMetrics(
                            nativePixels: pixelSize,
                            leadingInsetPixels: 0,
                            trailingInsetPixels: 0
                        )
                    )
                }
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
        .sheet(isPresented: $model.isShowingAddHost) {
            TVAddHostView(model: model)
        }
        .sheet(item: $model.pairingTargetHost) { host in
            TVPairingView(host: host, model: model)
        }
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
        .modifier(TVRouteDialogsModifier(model: model))
        .onAppear {
            #if DEBUG
            model.applyLaunchArguments()
            if model.demoMode {
                if model.isShowingSettings {
                    model.isShowingSettings = false
                    path = [.settings]
                } else if let selected = model.selectedHostID {
                    path = [.host(selected)]
                }
            }
            #endif
            model.startCloudSync()
            model.startDiscovery()
            Task { await model.refreshAllHosts() }
        }
    }
}

private struct TVRouteDialogsModifier: ViewModifier {
    @Bindable var model: AppModel

    func body(content: Content) -> some View {
        content
            .alert(
                model.pendingRouteLaunch.map { "Start \($0.app.title) on \($0.host.name)?" } ?? "",
                isPresented: Binding(
                    get: { model.pendingRouteLaunch != nil },
                    set: { if !$0 { model.pendingRouteLaunch = nil } }
                ),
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
            .alert(
                model.pendingRouteSwitch.map { "Quit \($0.runningTitle) and start \($0.app.title)?" } ?? "",
                isPresented: Binding(
                    get: { model.pendingRouteSwitch != nil },
                    set: { if !$0 { model.pendingRouteSwitch = nil } }
                ),
                presenting: model.pendingRouteSwitch
            ) { pending in
                Button("Quit and Start \(pending.app.title)", role: .destructive) {
                    Task { await model.confirmPendingRouteSwitch() }
                }
                Button("Cancel", role: .cancel) {
                    model.pendingRouteSwitch = nil
                }
            } message: { pending in
                Text("\(pending.host.name) runs one stream at a time. Quitting closes \(pending.runningTitle) on \(pending.host.name), and any unsaved progress there will be lost.")
            }
            .alert(
                model.pendingRouteReplacement.map { "Switch stream to \($0.targetApp.title)?" } ?? "",
                isPresented: Binding(
                    get: { model.pendingRouteReplacement != nil },
                    set: { if !$0 { model.pendingRouteReplacement = nil } }
                ),
                presenting: model.pendingRouteReplacement
            ) { pending in
                let destructive = pending.quitsActiveHostApp || pending.quitsTargetHostAppTitle != nil
                Button(
                    destructive ? "Quit and Start \(pending.targetApp.title)" : "Switch to \(pending.targetApp.title)",
                    role: destructive ? .destructive : nil
                ) {
                    Task { await model.confirmPendingRouteReplacement() }
                }
                Button("Cancel", role: .cancel) {
                    model.pendingRouteReplacement = nil
                }
            } message: { pending in
                if pending.quitsActiveHostApp {
                    Text("This will quit \(pending.activeStream.app.title) on \(pending.activeStream.host.name) and start \(pending.targetApp.title).")
                } else if let running = pending.quitsTargetHostAppTitle {
                    Text("This will disconnect from \(pending.activeStream.host.name), quit \(running) on \(pending.targetHost.name), and start \(pending.targetApp.title).")
                } else {
                    Text("This will disconnect from \(pending.activeStream.host.name) and start \(pending.targetApp.title) on \(pending.targetHost.name).")
                }
            }
    }
}

private struct TVDisplayCapabilitiesObserver: UIViewRepresentable {
    let onUpdate: (CGSize, Int, Bool) -> Void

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
        var onUpdate: ((CGSize, Int, Bool) -> Void)?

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
            let nativeSize = screen.nativeBounds.size
            let maxFPS = max(60, screen.maximumFramesPerSecond)
            let supportsHDR = AVPlayer.eligibleForHDRPlayback
            onUpdate?(nativeSize, maxFPS, supportsHDR)
        }
    }
}
