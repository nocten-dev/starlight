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
        .onStreamHingeChange { newHinge in
            if newHinge != nil, !model.hasHinge { model.hasHinge = true }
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
                    #if !targetEnvironment(macCatalyst)
                    columnVisibility = .detailOnly
                    #endif
                }
            }
            scheduleDebugScreenshotCaptureIfRequested()
            #endif
            model.startDiscovery()
            Task { await model.refreshAllHosts() }
        }
    }

    #if DEBUG
    private func scheduleDebugScreenshotCaptureIfRequested() {
        let args = ProcessInfo.processInfo.arguments
        guard let outIndex = args.firstIndex(of: "-ui-screenshot-out"),
              outIndex + 1 < args.count else {
            return
        }
        let outPath = args[outIndex + 1]
        var requestedSize: CGSize?
        if let sizeIndex = args.firstIndex(of: "-demo-window-size"),
           sizeIndex + 1 < args.count {
            let parts = args[sizeIndex + 1].split(separator: "x").compactMap { Double($0) }
            if parts.count == 2, parts[0] >= 320, parts[1] >= 320 {
                requestedSize = CGSize(width: parts[0], height: parts[1])
            }
        }

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            let scene = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first
            #if targetEnvironment(macCatalyst)
            if let scene, let requestedSize {
                let origin = scene.effectiveGeometry.systemFrame.origin
                let frame = CGRect(origin: origin, size: requestedSize)
                scene.requestGeometryUpdate(UIWindowScene.GeometryPreferences.Mac(systemFrame: frame)) { _ in }
                try? await Task.sleep(for: .milliseconds(600))
            }
            #endif
            try? await Task.sleep(for: .milliseconds(900))
            if let baseScene = scene,
               let baseWindow = baseScene.windows.first(where: { !$0.isHidden && $0.bounds.width > 0 && $0.bounds.height > 0 }) {
                var topVC = baseWindow.rootViewController
                while let next = topVC?.presentedViewController {
                    topVC = next
                }
                let sheetView: UIView? = {
                    guard let v = topVC?.view, v.window != nil, v.window !== baseWindow, v.bounds.width > 0 else {
                        return nil
                    }
                    return v
                }()
                let targetBounds = sheetView?.bounds ?? baseWindow.bounds
                let renderer = UIGraphicsImageRenderer(bounds: targetBounds)
                let image = renderer.image { context in
                    if let sheetView {
                        UIColor.systemBackground.setFill()
                        context.fill(targetBounds)
                        sheetView.drawHierarchy(in: targetBounds, afterScreenUpdates: true)
                    } else {
                        let visible = baseScene.windows
                            .filter { !$0.isHidden && $0.alpha > 0 }
                            .sorted { $0.windowLevel < $1.windowLevel }
                        for window in visible {
                            window.drawHierarchy(in: targetBounds, afterScreenUpdates: true)
                        }
                    }
                }
                if let png = image.pngData() {
                    try? png.write(to: URL(fileURLWithPath: outPath))
                }
            }
            exit(0)
        }
    }
    #endif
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
