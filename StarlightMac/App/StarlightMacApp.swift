import AppKit
import StarlightCore
import SwiftUI

@MainActor
@Observable
final class MacStreamCommandBridge {
    var isStreaming = false
    var showStatsOverlay = false
    var onToggleFullScreen: (() -> Void)?
    var onToggleStats: (() -> Void)?
    var onSendSpecialKey: ((SpecialKeyShortcut) -> Void)?
    var onDisconnect: (() -> Void)?
    var onQuitAndDisconnect: (() -> Void)?

    func reset() {
        isStreaming = false
        onToggleFullScreen = nil
        onToggleStats = nil
        onSendSpecialKey = nil
        onDisconnect = nil
        onQuitAndDisconnect = nil
    }
}

enum MacHostMenuPolicy {
    static func canWake(_ host: Host?) -> Bool {
        guard let host else { return false }
        return host.state == .offline && host.macAddress != nil
    }

    static func canPair(_ host: Host?) -> Bool {
        guard let host else { return false }
        return !host.isPaired
    }

    static func canQuitRunningApp(_ host: Host?) -> Bool {
        guard let host else { return false }
        return host.isPaired && host.state != .offline && host.currentGameId != 0
    }
}

@main
struct StarlightMacApp: App {
    @State private var model = AppModel()
    @State private var streamCommands = MacStreamCommandBridge()

    var body: some Scene {
        WindowGroup {
            MacRootContentView(model: model, streamCommands: streamCommands)
                .frame(minWidth: 760, minHeight: 500)
        }
        .defaultSize(width: 1180, height: 760)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Add Host...") {
                    model.isShowingAddHost = true
                }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(streamCommands.isStreaming)
            }

            CommandMenu("Host") {
                Button("Refresh Hosts") {
                    Task { await model.refreshAllHosts() }
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(model.refreshingHosts || streamCommands.isStreaming)

                Divider()

                Button("Wake PC") {
                    guard let host = model.selectedHost else { return }
                    Task { await model.wakeHost(host) }
                }
                .disabled(!MacHostMenuPolicy.canWake(model.selectedHost) || streamCommands.isStreaming)

                Button("Pair Host...") {
                    model.pairingTargetHost = model.selectedHost
                }
                .disabled(!MacHostMenuPolicy.canPair(model.selectedHost) || streamCommands.isStreaming)

                Button("Rename Host...") {
                    guard let host = model.selectedHost else { return }
                    model.beginRenameHost(host)
                }
                .disabled(model.selectedHost == nil || streamCommands.isStreaming)

                if MacHostMenuPolicy.canQuitRunningApp(model.selectedHost) {
                    Divider()
                    Button("Quit Running App") {
                        guard let host = model.selectedHost else { return }
                        Task { await model.quitRunningApp(on: host) }
                    }
                    .disabled(streamCommands.isStreaming)
                }
            }

            CommandMenu("Stream") {
                Button("Toggle Full Screen") {
                    streamCommands.onToggleFullScreen?()
                }
                .keyboardShortcut("f", modifiers: [.command, .control])
                .disabled(!streamCommands.isStreaming)

                Button(streamCommands.showStatsOverlay ? "Hide Performance Stats" : "Show Performance Stats") {
                    streamCommands.onToggleStats?()
                }
                .keyboardShortcut("i", modifiers: [.command, .option])
                .disabled(!streamCommands.isStreaming)

                Menu("Special Keys") {
                    Button(SpecialKeyShortcut.escape.title) {
                        streamCommands.onSendSpecialKey?(.escape)
                    }
                    Button(SpecialKeyShortcut.windows.title) {
                        streamCommands.onSendSpecialKey?(.windows)
                    }
                    Button(SpecialKeyShortcut.altTab.title) {
                        streamCommands.onSendSpecialKey?(.altTab)
                    }
                    Button(SpecialKeyShortcut.ctrlAltDelete.title) {
                        streamCommands.onSendSpecialKey?(.ctrlAltDelete)
                    }
                    Menu("Function Keys") {
                        ForEach(1...12, id: \.self) { index in
                            Button("F\(index)") {
                                streamCommands.onSendSpecialKey?(.functionKey(index))
                            }
                        }
                    }
                }
                .disabled(!streamCommands.isStreaming)

                Divider()

                Button("Disconnect") {
                    streamCommands.onDisconnect?()
                }
                .disabled(!streamCommands.isStreaming)

                Button("Quit App on PC") {
                    streamCommands.onQuitAndDisconnect?()
                }
                .disabled(!streamCommands.isStreaming)
            }
        }

        Settings {
            MacSettingsView(model: model)
        }
    }
}

private struct MacRootContentView: View {
    @Bindable var model: AppModel
    @Bindable var streamCommands: MacStreamCommandBridge
    @Environment(\.displayScale) private var displayScale
    @Environment(\.openURL) private var openURL
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        let scale = displayScale
        Group {
            if let streamContext = model.activeStream {
                MacStreamPlaceholderView(context: streamContext, model: model) {
                    model.activeStream = nil
                }
            } else {
                NavigationSplitView(columnVisibility: $columnVisibility) {
                    MacHostListView(model: model)
                        .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 320)
                } detail: {
                    if let host = model.selectedHost {
                        MacHostDetailView(host: host, model: model)
                    } else {
                        ContentUnavailableView {
                            Label("Select a Host", systemImage: "desktopcomputer")
                        } description: {
                            Text("Choose a PC from the sidebar to browse apps and start streaming.")
                        }
                    }
                }
                .navigationSplitViewStyle(.balanced)
            }
        }
        .onGeometryChange(for: StreamSceneMetrics.self) { proxy in
            StreamSceneMetrics(
                nativePixels: CGSize(width: proxy.size.width * scale, height: proxy.size.height * scale),
                leadingInsetPixels: 0,
                trailingInsetPixels: 0,
                scale: scale
            )
        } action: { metrics in
            model.updateScene(metrics)
        }
        .sheet(isPresented: $model.isShowingAddHost) {
            MacAddHostSheet(model: model)
        }
        .sheet(item: $model.pairingTargetHost) { host in
            MacPairingSheet(host: host, model: model)
        }
        .sheet(isPresented: $model.isShowingSettings) {
            MacSettingsView(model: model, showsDoneButton: true)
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
            scheduleMacDebugScreenshotIfRequested()
            #endif
            model.startDiscovery()
            Task { await model.refreshAllHosts() }
        }
    }

    #if DEBUG
    private func scheduleMacDebugScreenshotIfRequested() {
        let args = ProcessInfo.processInfo.arguments
        guard let outIndex = args.firstIndex(of: "-ui-screenshot-out"),
              outIndex + 1 < args.count else {
            return
        }
        let outArg = args[outIndex + 1]
        let outURL = outArg.contains("/")
            ? URL(fileURLWithPath: outArg)
            : FileManager.default.temporaryDirectory.appendingPathComponent(outArg)
        var requestedSize: CGSize?
        if let sizeIndex = args.firstIndex(of: "-demo-window-size"),
           sizeIndex + 1 < args.count {
            let parts = args[sizeIndex + 1].split(separator: "x").compactMap { Double($0) }
            if parts.count == 2, parts[0] >= 400, parts[1] >= 400 {
                requestedSize = CGSize(width: parts[0], height: parts[1])
            }
        }

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(700))
            let mainWindow = NSApp.windows.first(where: { $0.isVisible && !$0.isSheet })
            if let mainWindow, let requestedSize {
                mainWindow.setContentSize(requestedSize)
                try? await Task.sleep(for: .milliseconds(500))
            }
            try? await Task.sleep(for: .milliseconds(700))
            let targetWindow = NSApp.windows.first(where: { $0.isVisible && $0.isSheet }) ?? mainWindow
            if let targetView = targetWindow?.contentView {
                targetView.layoutSubtreeIfNeeded()
                let bounds = targetView.bounds
                if let rep = targetView.bitmapImageRepForCachingDisplay(in: bounds) {
                    targetView.cacheDisplay(in: bounds, to: rep)
                    if let png = rep.representation(using: .png, properties: [:]) {
                        try? png.write(to: outURL)
                    }
                }
            }
            exit(0)
        }
    }
    #endif
}

private struct MacStreamPlaceholderView: View {
    let context: ActiveStreamContext
    @Bindable var model: AppModel
    let onClose: () -> Void

    var body: some View {
        ZStack {
            Color.black
            VStack(spacing: 14) {
                Text(context.app.title)
                    .font(.title2.bold())
                    .foregroundStyle(.white)
                Text(context.host.name)
                    .foregroundStyle(.secondary)
                Button("Disconnect", action: onClose)
                    .buttonStyle(.borderedProminent)
            }
        }
    }
}
