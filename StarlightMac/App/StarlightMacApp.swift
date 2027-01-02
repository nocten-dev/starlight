import AppIntents
import AppKit
import StarlightCore
import SwiftUI

@MainActor
@Observable
final class MacStreamCommandBridge {
    var isStreaming = false
    var isCaptured = false
    var showStatsOverlay = false
    var onToggleCapture: (() -> Void)?
    var onToggleFullScreen: (() -> Void)?
    var onToggleStats: (() -> Void)?
    var onSendSpecialKey: ((SpecialKeyShortcut) -> Void)?
    var onRestartAtCurrentSize: (() -> Void)?
    var onDisconnect: (() -> Void)?
    var onQuitAndDisconnect: (() -> Void)?

    func reset() {
        isStreaming = false
        isCaptured = false
        onToggleCapture = nil
        onToggleFullScreen = nil
        onToggleStats = nil
        onSendSpecialKey = nil
        onRestartAtCurrentSize = nil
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
    @NSApplicationDelegateAdaptor(StarlightMacAppDelegate.self) private var appDelegate
    @State private var model: AppModel
    @State private var streamCommands = MacStreamCommandBridge()
    @State private var windowCoordinator = MacStreamWindowCoordinator()

    init() {
        let appModel = AppModel()
        _model = State(initialValue: appModel)
        AppDependencyManager.shared.add(dependency: appModel)
        appModel.refreshAppShortcuts = { StarlightShortcuts.updateAppShortcutParameters() }
    }

    private var libraryCommandsDisabled: Bool {
        windowCoordinator.showsStreamInMainWindow(hasActiveStream: model.activeStream != nil)
    }

    var body: some Scene {
        WindowGroup {
            MacRootContentView(
                model: model,
                streamCommands: streamCommands,
                windowCoordinator: windowCoordinator,
                appDelegate: appDelegate
            )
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
                .disabled(libraryCommandsDisabled)
            }

            CommandMenu("Host") {
                Button("Refresh Hosts") {
                    Task { await model.refreshAllHosts() }
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(model.refreshingHosts || libraryCommandsDisabled)

                Divider()

                Button("Wake PC") {
                    guard let host = model.selectedHost else { return }
                    Task { await model.wakeHost(host) }
                }
                .disabled(!MacHostMenuPolicy.canWake(model.selectedHost) || libraryCommandsDisabled)

                Button("Pair Host...") {
                    model.pairingTargetHost = model.selectedHost
                }
                .disabled(!MacHostMenuPolicy.canPair(model.selectedHost) || libraryCommandsDisabled)

                Button("Rename Host...") {
                    guard let host = model.selectedHost else { return }
                    model.beginRenameHost(host)
                }
                .disabled(model.selectedHost == nil || libraryCommandsDisabled)

                if MacHostMenuPolicy.canQuitRunningApp(model.selectedHost) {
                    Divider()
                    Button("Quit Running App") {
                        guard let host = model.selectedHost else { return }
                        Task { await model.quitRunningApp(on: host) }
                    }
                    .disabled(
                        libraryCommandsDisabled
                            || (streamCommands.isStreaming && model.selectedHost?.id == model.activeStream?.host.id)
                    )
                }
            }

            CommandMenu("Stream") {
                Button(streamCommands.isCaptured ? "Release Mouse & Keyboard" : "Capture Mouse & Keyboard") {
                    streamCommands.onToggleCapture?()
                }
                .keyboardShortcut("z", modifiers: [.control, .option, .shift])
                .disabled(!streamCommands.isStreaming)

                Divider()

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

                if let onRestart = streamCommands.onRestartAtCurrentSize {
                    Button("Restart at This Size", action: onRestart)
                        .disabled(!streamCommands.isStreaming)
                }

                Button("Disconnect") {
                    streamCommands.onDisconnect?()
                }
                .keyboardShortcut("q", modifiers: [.control, .option, .shift])
                .disabled(!streamCommands.isStreaming)

                Button("Quit App on PC") {
                    streamCommands.onQuitAndDisconnect?()
                }
                .disabled(!streamCommands.isStreaming)
            }
        }

        Window("Stream", id: MacStreamWindowID.stream) {
            MacStreamWindowView(
                model: model,
                streamCommands: streamCommands,
                windowCoordinator: windowCoordinator,
                appDelegate: appDelegate
            )
            .frame(
                minWidth: MacStreamWindowPolicy.minimumWindowSize.width,
                minHeight: MacStreamWindowPolicy.minimumWindowSize.height
            )
        }
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .windowResizability(.contentMinSize)
        .commandsRemoved()

        Settings {
            MacSettingsView(model: model)
        }
    }
}

private struct MacRootContentView: View {
    @Bindable var model: AppModel
    @Bindable var streamCommands: MacStreamCommandBridge
    @Bindable var windowCoordinator: MacStreamWindowCoordinator
    let appDelegate: StarlightMacAppDelegate
    @Environment(\.displayScale) private var displayScale
    @Environment(\.openURL) private var openURL
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var displayCapabilities = MacDisplayCapabilities.default
    @State private var windowContentSize: CGSize = .zero

    private func syncSceneMetrics() {
        guard windowContentSize.width > 0 || (displayCapabilities.windowContentFrameInScreen?.width ?? 0) > 0 else {
            return
        }
        let metrics = displayCapabilities.safeArea.sceneMetrics(
            windowContentSize: windowContentSize,
            windowFrameInScreen: displayCapabilities.windowContentFrameInScreen,
            isFullScreen: displayCapabilities.isFullScreen,
            scale: displayScale
        )
        model.updateScene(metrics)
    }

    var body: some View {
        Group {
            if let streamContext = model.activeStream,
               windowCoordinator.showsStreamInMainWindow(hasActiveStream: true) {
                MacStreamView(
                    context: streamContext,
                    model: model,
                    streamCommands: streamCommands,
                    displayCapabilities: displayCapabilities,
                    windowCoordinator: windowCoordinator
                ) {
                    windowCoordinator.clearStream(ifMatches: streamContext.id)
                    model.clearEndedStream(id: streamContext.id)
                }
                .id(streamContext.id)
            } else {
                NavigationSplitView(columnVisibility: $columnVisibility) {
                    MacHostListView(model: model)
                        .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 320)
                } detail: {
                    if let host = model.selectedHost {
                        MacHostDetailView(
                            host: host,
                            model: model,
                            windowCoordinator: windowCoordinator
                        )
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
        .background(
            MacDisplayCapabilitiesObserver { caps in
                if displayCapabilities != caps {
                    displayCapabilities = caps
                }
                if model.maxDisplayFPS != caps.maxFPS {
                    model.maxDisplayFPS = caps.maxFPS
                }
                if model.displaySupportsHDR != caps.supportsHDR {
                    model.displaySupportsHDR = caps.supportsHDR
                }
                syncSceneMetrics()
            }
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
        )
        .onGeometryChange(for: CGSize.self) { proxy in
            proxy.size
        } action: { size in
            windowContentSize = size
            syncSceneMetrics()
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
        .modifier(MacRouteDialogsModifier(model: model, onConfirmReplacement: confirmRouteReplacement))
        .onOpenURL { url in
            Task { await model.handleOpenURL(url) }
        }
        .onAppear {
            appDelegate.windowCoordinator = windowCoordinator
            #if DEBUG
            model.applyLaunchArguments()
            if ProcessInfo.processInfo.arguments.contains("-demo-new-window") {
                model.settings.openStreamInNewWindow = true
            }
            #endif
            windowCoordinator.syncExternalStream(
                model.activeStream,
                openInNewWindow: model.settings.openStreamInNewWindow,
                openStreamWindow: { openWindow(id: MacStreamWindowID.stream) },
                dismissStreamWindow: { dismissWindow(id: MacStreamWindowID.stream) }
            )
            #if DEBUG
            scheduleMacDebugScreenshotIfRequested()
            #endif
            model.startCloudSync()
            model.startDiscovery()
            Task { await model.refreshAllHosts() }
        }
        .onChange(of: model.activeStream?.id) { _, _ in
            windowCoordinator.syncExternalStream(
                model.activeStream,
                openInNewWindow: model.settings.openStreamInNewWindow,
                openStreamWindow: { openWindow(id: MacStreamWindowID.stream) },
                dismissStreamWindow: { dismissWindow(id: MacStreamWindowID.stream) }
            )
        }
    }

    private func confirmRouteReplacement(_ pending: PendingRouteReplacement) async {
        model.pendingRouteReplacement = nil
        var startedNew = false
        await windowCoordinator.endActiveStreamForReplacement(
            quitApp: pending.quitsActiveHostApp,
            model: model
        )
        defer {
            windowCoordinator.finishReplacement(
                startedNewStream: startedNew,
                dismissStreamWindow: { dismissWindow(id: MacStreamWindowID.stream) }
            )
        }
        if pending.quitsTargetHostAppTitle != nil {
            await model.quitRunningApp(on: pending.targetHost)
            await model.refreshHost(pending.targetHost.id)
        }
        guard let latestHost = model.hosts.first(where: { $0.id == pending.targetHost.id }) else { return }
        if (pending.quitsActiveHostApp || pending.quitsTargetHostAppTitle != nil) && latestHost.currentGameId != 0 {
            if model.bannerError == nil {
                model.statusNotice = "\(latestHost.name) still has an app running. Try again in a moment."
            }
            return
        }
        model.launchOrResume(host: latestHost, app: pending.targetApp)
        if let active = model.activeStream {
            startedNew = true
            windowCoordinator.beginStream(
                active,
                openInNewWindow: model.settings.openStreamInNewWindow,
                openStreamWindow: { openWindow(id: MacStreamWindowID.stream) },
                dismissStreamWindow: { dismissWindow(id: MacStreamWindowID.stream) }
            )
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
            let targetWindow = NSApp.windows.first(where: { $0.isVisible && $0.isSheet })
                ?? windowCoordinator.streamWindow
                ?? mainWindow
            if let targetWindow, let targetView = targetWindow.contentView {
                targetView.layoutSubtreeIfNeeded()

                if let inspectIndex = args.firstIndex(of: "-ui-inspect-out"),
                   inspectIndex + 1 < args.count {
                    let inspectArg = args[inspectIndex + 1]
                    let inspectURL = inspectArg.contains("/")
                        ? URL(fileURLWithPath: inspectArg)
                        : FileManager.default.temporaryDirectory.appendingPathComponent(inspectArg)
                    let visibleSummary = NSApp.windows
                        .filter { $0.isVisible }
                        .map { "visibleWindow title=\($0.title.debugDescription) frame=\($0.frame) content=\($0.contentView?.bounds.size ?? .zero)" }
                        .joined(separator: "\n")
                    let report = visibleSummary + "\n" + Self.inspectWindowTree(targetWindow)
                    try? report.write(to: inspectURL, atomically: true, encoding: .utf8)
                }

                let captureView = targetView.superview ?? targetView
                captureView.layoutSubtreeIfNeeded()
                let bounds = captureView.bounds
                let scale: CGFloat = 2.0
                let pixelW = max(1, Int((bounds.width * scale).rounded()))
                let pixelH = max(1, Int((bounds.height * scale).rounded()))
                if let rep = NSBitmapImageRep(
                    bitmapDataPlanes: nil,
                    pixelsWide: pixelW,
                    pixelsHigh: pixelH,
                    bitsPerSample: 8,
                    samplesPerPixel: 4,
                    hasAlpha: true,
                    isPlanar: false,
                    colorSpaceName: .deviceRGB,
                    bytesPerRow: 0,
                    bitsPerPixel: 0
                ) {
                    rep.size = bounds.size
                    NSGraphicsContext.saveGraphicsState()
                    if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
                        NSGraphicsContext.current = ctx
                        targetWindow.effectiveAppearance.performAsCurrentDrawingAppearance {
                            NSColor.windowBackgroundColor.setFill()
                            bounds.fill()
                        }
                        if let layer = captureView.layer {
                            layer.render(in: ctx.cgContext)
                        } else {
                            captureView.cacheDisplay(in: bounds, to: rep)
                        }
                    }
                    NSGraphicsContext.restoreGraphicsState()
                    if let png = rep.representation(using: .png, properties: [:]) {
                        try? png.write(to: outURL)
                    }
                }
            }
            exit(0)
        }
    }

    private static func inspectWindowTree(_ window: NSWindow) -> String {
        var lines: [String] = []
        lines.append("window title=\(window.title.debugDescription) subtitle=\(window.subtitle.debugDescription) frame=\(window.frame) isSheet=\(window.isSheet) appearance=\(window.effectiveAppearance.name.rawValue)")
        if let toolbar = window.toolbar {
            let items = toolbar.items.map { "\($0.itemIdentifier.rawValue):\($0.label)" }
            lines.append("toolbar count=\(toolbar.items.count) visible=\(toolbar.isVisible) items=\(items)")
        } else {
            lines.append("toolbar=nil")
        }

        func walkViews(_ view: NSView, depth: Int) {
            guard depth < 18 else { return }
            let indent = String(repeating: "  ", count: depth)
            let cls = String(describing: type(of: view))
            let frame = NSStringFromRect(view.convert(view.bounds, to: nil))
            if let table = view as? NSTableView {
                lines.append("\(indent)\(cls) rows=\(table.numberOfRows) frame=\(frame)")
            } else if let field = view as? NSTextField, !field.stringValue.isEmpty {
                lines.append("\(indent)\(cls) text=\(field.stringValue.debugDescription) frame=\(frame)")
            } else if let button = view as? NSButton, (!button.title.isEmpty || !(button.accessibilityLabel() ?? "").isEmpty) {
                lines.append("\(indent)\(cls) title=\(button.title.debugDescription) label=\((button.accessibilityLabel() ?? "").debugDescription) frame=\(frame)")
            }
            for sub in view.subviews {
                walkViews(sub, depth: depth + 1)
            }
        }
        if let rootView = window.contentView?.superview ?? window.contentView {
            walkViews(rootView, depth: 0)
        }
        return lines.joined(separator: "\n") + "\n"
    }
    #endif
}

private struct MacStreamWindowView: View {
    @Bindable var model: AppModel
    @Bindable var streamCommands: MacStreamCommandBridge
    @Bindable var windowCoordinator: MacStreamWindowCoordinator
    let appDelegate: StarlightMacAppDelegate

    @Environment(\.dismissWindow) private var dismissWindow
    @State private var displayCapabilities = MacDisplayCapabilities.default
    @State private var streamWindow: NSWindow?
    @State private var sizedStreamID: UUID?

    private func prepareWindow(_ window: NSWindow, for context: ActiveStreamContext) {
        streamWindow = window
        windowCoordinator.streamWindow = window
        window.title = "\(context.app.title) · \(context.host.name)"

        let screen = window.screen ?? NSScreen.main
        if let screen {
            let caps = MacDisplayCapabilities.from(screen: screen, window: window)
            if displayCapabilities != caps {
                displayCapabilities = caps
            }
            if sizedStreamID != context.id {
                let targetPixels = MacStreamWindowPolicy.targetStreamPixelSize(
                    settings: model.settings,
                    screenNativePixels: caps.safeArea.nativePixelSize,
                    screenSafeAreaPixels: caps.safeArea.safeAreaPixelSize
                )
                let targetSize = MacStreamWindowPolicy.initialWindowSize(
                    streamPixelSize: targetPixels,
                    backingScale: screen.backingScaleFactor,
                    visibleScreenSize: screen.visibleFrame.size
                )
                let shouldCenter = (sizedStreamID == nil)
                window.resizeStreamContent(to: targetSize, centerOnScreen: shouldCenter)
                sizedStreamID = context.id
                displayCapabilities = MacDisplayCapabilities.from(screen: screen, window: window)
            }
        } else if sizedStreamID != context.id {
            sizedStreamID = context.id
        }
    }

    var body: some View {
        Group {
            if let context = model.activeStream,
               windowCoordinator.presentation == .separateWindow {
                if sizedStreamID == context.id {
                    MacStreamView(
                        context: context,
                        model: model,
                        streamCommands: streamCommands,
                        displayCapabilities: displayCapabilities,
                        windowCoordinator: windowCoordinator,
                        managesWindowTitle: true
                    ) {
                        let switching = windowCoordinator.isSwitchingStream
                        let terminating = windowCoordinator.isTerminating
                        windowCoordinator.clearStream(ifMatches: context.id)
                        model.clearEndedStream(id: context.id)
                        if !switching && !terminating {
                            dismissWindow(id: MacStreamWindowID.stream)
                        }
                    }
                    .id(context.id)
                } else {
                    Color.black
                        .ignoresSafeArea()
                }
            } else {
                Color.black
                    .ignoresSafeArea()
            }
        }
        .background(
            MacDisplayCapabilitiesObserver { caps in
                if displayCapabilities != caps {
                    displayCapabilities = caps
                }
                if model.maxDisplayFPS != caps.maxFPS {
                    model.maxDisplayFPS = caps.maxFPS
                }
                if model.displaySupportsHDR != caps.supportsHDR {
                    model.displaySupportsHDR = caps.supportsHDR
                }
            }
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
        )
        .background(
            MacWindowLookupView { window in
                streamWindow = window
                windowCoordinator.streamWindow = window
                if let context = model.activeStream,
                   windowCoordinator.presentation == .separateWindow {
                    prepareWindow(window, for: context)
                }
            }
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
        )
        .onAppear {
            appDelegate.windowCoordinator = windowCoordinator
            if model.activeStream == nil || windowCoordinator.presentation != .separateWindow {
                if !windowCoordinator.isSwitchingStream {
                    dismissWindow(id: MacStreamWindowID.stream)
                }
            } else if let context = model.activeStream, let window = streamWindow {
                prepareWindow(window, for: context)
            }
        }
        .onChange(of: model.activeStream?.id) { _, _ in
            if let context = model.activeStream,
               windowCoordinator.presentation == .separateWindow {
                if let window = streamWindow {
                    prepareWindow(window, for: context)
                }
            } else if !windowCoordinator.isSwitchingStream {
                sizedStreamID = nil
                dismissWindow(id: MacStreamWindowID.stream)
            }
        }
        .onDisappear {
            sizedStreamID = nil
            if windowCoordinator.streamWindow === streamWindow {
                windowCoordinator.streamWindow = nil
            }
            streamWindow = nil
        }
    }
}

private struct MacRouteDialogsModifier: ViewModifier {
    @Bindable var model: AppModel
    let onConfirmReplacement: @MainActor (PendingRouteReplacement) async -> Void

    private func replacementPrompt(for pending: PendingRouteReplacement) -> MacStreamReplacementPrompt {
        MacStreamWindowPolicy.replacementPrompt(
            activeHostName: pending.activeStream.host.name,
            activeAppTitle: pending.activeStream.app.title,
            targetHostName: pending.targetHost.name,
            targetAppTitle: pending.targetApp.title,
            quitsActiveHostApp: pending.quitsActiveHostApp,
            quitsTargetHostApp: pending.quitsTargetHostAppTitle
        )
    }

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                model.pendingRouteLaunch.map { "Start \($0.app.title) on \($0.host.name)?" } ?? "",
                isPresented: Binding(
                    get: { model.pendingRouteLaunch != nil },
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
            .confirmationDialog(
                model.pendingRouteSwitch.map { "Quit \($0.runningTitle) and start \($0.app.title)?" } ?? "",
                isPresented: Binding(
                    get: { model.pendingRouteSwitch != nil },
                    set: { if !$0 { model.pendingRouteSwitch = nil } }
                ),
                titleVisibility: .visible,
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
            .confirmationDialog(
                model.pendingRouteReplacement.map { replacementPrompt(for: $0).title } ?? "",
                isPresented: Binding(
                    get: { model.pendingRouteReplacement != nil },
                    set: { if !$0 { model.pendingRouteReplacement = nil } }
                ),
                titleVisibility: .visible,
                presenting: model.pendingRouteReplacement
            ) { pending in
                let prompt = replacementPrompt(for: pending)
                Button(prompt.confirmButtonTitle, role: prompt.isDestructive ? .destructive : nil) {
                    Task { await onConfirmReplacement(pending) }
                }
                Button("Cancel", role: .cancel) {
                    model.pendingRouteReplacement = nil
                }
            } message: { pending in
                Text(replacementPrompt(for: pending).message)
            }
    }
}
