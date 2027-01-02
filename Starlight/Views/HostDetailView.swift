import SwiftUI

struct HostDetailView: View {
    let host: Host
    @Bindable var model: AppModel
    var windowID: UUID? = nil

    @State private var searchText = ""
    @State private var showHiddenApps = false
    @State private var showQuitConfirmation = false
    @State private var controllerFocusID: Int?
    @State private var controllerPoller = LibraryControllerPoller()
    @Environment(\.scenePhase) private var scenePhase
    private static let scrollTopID = "library-top"

    private var allApps: [StreamApp] {
        model.appsByHostID[host.id] ?? []
    }

    private var visibleApps: [StreamApp] {
        let filteredHidden = showHiddenApps
            ? allApps
            : allApps.filter { !model.isAppHidden($0.id, on: host.id) }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return filteredHidden }
        return filteredHidden.filter { $0.title.localizedCaseInsensitiveContains(query) }
    }

    private var runningApp: StreamApp? {
        guard host.currentGameId != 0 else { return nil }
        return allApps.first(where: { $0.id == host.currentGameId })
    }

    private var resumeTarget: StreamApp {
        runningApp ?? StreamApp(id: host.currentGameId, title: "Running App")
    }

    @State private var gridWidth: CGFloat = 0

    private var columnCount: Int {
        LibraryGridMetrics.columnCount(forWidth: gridWidth)
    }

    var body: some View {
        Group {
            if !host.isPaired {
                ContentUnavailableView {
                    Label("Pairing Required", systemImage: "lock.shield")
                } description: {
                    Text("Pair this device with \(host.name) before viewing apps or starting a stream.")
                } actions: {
                    Button {
                        model.presentPairing(for: host, in: windowID)
                    } label: {
                        Label("Pair with \(host.name)", systemImage: "lock.open")
                    }
                    .buttonStyle(.borderedProminent)
                }
            } else if host.state == .offline && allApps.isEmpty {
                ContentUnavailableView {
                    Label("Host Offline", systemImage: "wifi.exclamationmark")
                } description: {
                    if let external = host.resolvedExternalAddress {
                        Text("\(host.name) could not be reached at \(host.displayAddress). Check that the PC is awake and Sunshine or Moonshine is running.\n\(external.detailLine)")
                    } else {
                        Text("\(host.name) could not be reached at \(host.displayAddress). Check that the PC is awake and Sunshine or Moonshine is running.")
                    }
                } actions: {
                    HStack(spacing: 12) {
                        if host.macAddress != nil {
                            Button {
                                Task { await model.wakeHost(host) }
                            } label: {
                                Label("Wake PC", systemImage: "power")
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        Button {
                            Task { await model.refreshHost(host.id) }
                        } label: {
                            Label("Try Again", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(.bordered)
                    }
                }
            } else if model.loadingAppsHostIDs.contains(host.id) && allApps.isEmpty {
                ProgressView("Loading apps…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if visibleApps.isEmpty {
                if !searchText.isEmpty {
                    ContentUnavailableView.search(text: searchText)
                } else if !allApps.isEmpty && !showHiddenApps {
                    ContentUnavailableView {
                        Label("All Apps Hidden", systemImage: "eye.slash")
                    } description: {
                        Text("Every app on \(host.name) is currently hidden.")
                    } actions: {
                        Button {
                            showHiddenApps = true
                        } label: {
                            Label("Show Hidden Apps", systemImage: "eye")
                        }
                        .buttonStyle(.borderedProminent)
                    }
                } else {
                    ContentUnavailableView {
                        Label("No Apps Found", systemImage: "square.grid.2x2")
                    } description: {
                        Text("Configure applications in Sunshine or Moonshine on \(host.name), then refresh.")
                    } actions: {
                        Button {
                            Task { await model.loadApps(for: host) }
                        } label: {
                            Label("Refresh Apps", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            if let external = host.resolvedExternalAddress {
                                Label(external.detailLine, systemImage: "globe")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }

                            if host.currentGameId != 0 {
                                runningSessionBanner
                            }

                            let columns = Array(
                                repeating: GridItem(.flexible(), spacing: LibraryGridMetrics.spacing, alignment: .top),
                                count: columnCount
                            )
                            LazyVGrid(columns: columns, spacing: LibraryGridMetrics.spacing) {
                                ForEach(visibleApps) { app in
                                    let isHidden = model.isAppHidden(app.id, on: host.id)
                                    AppTileView(
                                        host: host,
                                        app: app,
                                        isRunning: host.currentGameId == app.id,
                                        isHidden: isHidden,
                                        isControllerFocused: controllerFocusID == app.id,
                                        boxArt: model.boxArtImage(hostID: host.id, appID: app.id),
                                        onSelect: {
                                            model.launchOrResume(host: host, app: app, fromWindowID: windowID)
                                        },
                                        onQuit: {
                                            showQuitConfirmation = true
                                        },
                                        onToggleHidden: {
                                            model.setAppHidden(!isHidden, appId: app.id, on: host.id)
                                        }
                                    )
                                    .id(app.id)
                                    .task(id: app.id) {
                                        await model.loadBoxArtIfNeeded(host: host, app: app)
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, LibraryGridMetrics.margin)
                        .padding(.vertical, 12)
                        .id(Self.scrollTopID)
                    }
                    .onChange(of: controllerFocusID) { _, id in
                        guard let id, let index = visibleApps.firstIndex(where: { $0.id == id }) else { return }
                        withAnimation(.easeOut(duration: 0.15)) {
                            // the first row brings the running banner back into view too
                            if index < columnCount {
                                proxy.scrollTo(Self.scrollTopID, anchor: .top)
                            } else {
                                proxy.scrollTo(id, anchor: nil)
                            }
                        }
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.width - 2 * LibraryGridMetrics.margin } action: {
                    gridWidth = $0
                }
                .refreshable {
                    let task = Task { await model.refreshHost(host.id) }
                    await task.value
                }
            }
        }
        .navigationTitle(host.name)
        .navigationSubtitle(host.displayAddress)
        .toolbarTitleMenu {
            Button {
                model.modalWindowID = windowID
                model.beginRenameHost(host)
            } label: {
                Label("Rename Host", systemImage: "pencil")
            }
        }
        .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search apps")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                ForEach(
                    HostRailPolicy.hostDetailItems(
                        for: host,
                        hiddenAppCount: model.hiddenCount(for: host.id),
                        showingHiddenApps: showHiddenApps,
                        isRefreshing: model.refreshingHosts
                    )
                ) { item in
                    switch item {
                    case .wakePC:
                        Button {
                            Task { await model.wakeHost(host) }
                        } label: {
                            Label("Wake PC", systemImage: "power")
                        }
                    case .pairHost:
                        Button {
                            model.presentPairing(for: host, in: windowID)
                        } label: {
                            Label("Pair Host", systemImage: "lock.shield")
                        }
                    case .resumeApp:
                        Button {
                            model.launchOrResume(host: host, app: resumeTarget, fromWindowID: windowID)
                        } label: {
                            Label("Resume App", systemImage: "play.fill")
                        }
                    case .quitApp:
                        Button(role: .destructive) {
                            showQuitConfirmation = true
                        } label: {
                            Label("Quit Running App", systemImage: "xmark.circle")
                        }
                    case .toggleHiddenApps:
                        Button {
                            showHiddenApps.toggle()
                        } label: {
                            Label(
                                showHiddenApps ? "Hide Hidden Apps" : "Show Hidden Apps",
                                systemImage: showHiddenApps ? "eye.fill" : "eye.slash"
                            )
                        }
                    case .refresh:
                        Button {
                            Task { await model.refreshHost(host.id) }
                        } label: {
                            Label("Refresh", systemImage: "arrow.clockwise")
                        }
                    }
                }
            }
        }
        .confirmationDialog(
            "Quit Running App",
            isPresented: $showQuitConfirmation,
            titleVisibility: .visible
        ) {
            Button("Quit App", role: .destructive) {
                Task { await model.quitRunningApp(on: host) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Quitting closes the active app on \(host.name). Any unsaved progress in the game may be lost.")
        }
        .confirmationDialog(
            switchDialogTitle,
            isPresented: Binding(
                get: {
                    let isTarget = windowID.map { model.isModalTarget(windowID: $0) } ?? true
                    return isTarget && model.pendingSwitch != nil
                },
                set: { if !$0 { model.pendingSwitch = nil } }
            ),
            titleVisibility: .visible,
            presenting: model.pendingSwitch
        ) { pending in
            Button("Quit and Start \(pending.app.title)", role: .destructive) {
                Task { await model.confirmPendingSwitch() }
            }
            Button("Cancel", role: .cancel) {}
        } message: { pending in
            Text("\(pending.host.name) runs one stream at a time. Quitting closes \(pending.runningTitle) on \(pending.host.name), and any unsaved progress there will be lost.")
        }
        .task(id: "status-\(host.id)") {
            // picks up a session left on the host or started from another device
            let hostID = host.id
            while !Task.isCancelled {
                try? await Task.sleep(for: RunningSessionPolicy.refreshInterval)
                guard !Task.isCancelled,
                      model.hosts.first(where: { $0.id == hostID })?.isPaired == true,
                      model.activeStream == nil else { continue }
                await model.refreshHost(hostID)
            }
        }
        .onAppear {
            updateControllerPoller()
        }
        .onChange(of: controllerBrowsingAllowed) {
            updateControllerPoller()
        }
        .onChange(of: controllerPoller.queued) {
            for command in controllerPoller.drain() {
                handleControllerCommand(command)
            }
        }
        .onChange(of: controllerPoller.hasController) { _, connected in
            if !connected { controllerFocusID = nil }
        }
        .onDisappear {
            controllerPoller.stop()
        }
        .onChange(of: host.id) {
            controllerFocusID = nil
        }
        .task(id: host.id) {
            if host.isPaired && (model.appsByHostID[host.id]?.isEmpty ?? true) {
                await model.refreshHost(host.id)
            }
        }
    }

    /// Off while anything else owns the controller or the screen: a stream, a dialog, a sheet or another window.
    private var controllerBrowsingAllowed: Bool {
        guard model.settings.controllerBrowsing, host.isPaired, scenePhase == .active else { return false }
        if let windowID, let active = model.activeWindowID, active != windowID { return false }
        return model.activeStream == nil
            && model.pendingSwitch == nil
            && model.pendingStreamReplacement == nil
            && model.pendingRouteLaunch == nil
            && model.bannerError == nil
            && model.pairingTargetHost == nil
            && model.hostPendingRename == nil
            && !model.isShowingSettings
            && !model.isShowingAddHost
            && !showQuitConfirmation
    }

    private func updateControllerPoller() {
        controllerPoller.swapConfirmAndBack = model.settings.swapABXYButtons
        if controllerBrowsingAllowed {
            controllerPoller.start()
        } else {
            controllerPoller.stop()
        }
    }

    private func handleControllerCommand(_ command: LibraryCommand) {
        let apps = visibleApps
        let focus = controllerFocusID.flatMap { id in apps.firstIndex { $0.id == id } }
        let startIndex = runningApp.flatMap { running in apps.firstIndex { $0.id == running.id } }
        let outcome = LibraryGridNavigation.apply(
            command,
            focus: focus,
            count: apps.count,
            columns: columnCount,
            startIndex: startIndex
        )
        controllerFocusID = outcome.focus.map { apps[$0].id }
        if let launch = outcome.launch {
            model.launchOrResume(host: host, app: apps[launch], fromWindowID: windowID)
        }
    }

    private var switchDialogTitle: String {
        guard let pending = model.pendingSwitch else { return "" }
        return "Quit \(pending.runningTitle) and start \(pending.app.title)?"
    }

    private var runningSessionBanner: some View {
        let title = runningApp?.title ?? "An app that isn't in this list"
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                runningInfo(title: title)
                Spacer(minLength: 8)
                runningActions
            }
            VStack(alignment: .leading, spacing: 12) {
                runningInfo(title: title)
                runningActions
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(Color(.separator), lineWidth: 0.5)
        )
    }

    private func runningInfo(title: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "play.circle.fill")
                .font(.title2)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Currently Running")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.headline)
            }
        }
    }

    private var runningActions: some View {
        HStack(spacing: 10) {
            Button {
                model.launchOrResume(host: host, app: resumeTarget, fromWindowID: windowID)
            } label: {
                Label("Resume", systemImage: "play.fill")
            }
            .buttonStyle(.borderedProminent)
            .frame(minHeight: 44)

            Button(role: .destructive) {
                showQuitConfirmation = true
            } label: {
                Label("Quit", systemImage: "xmark.circle")
            }
            .buttonStyle(.bordered)
            .frame(minHeight: 44)
        }
    }
}

private struct AppTileView: View {
    let host: Host
    let app: StreamApp
    let isRunning: Bool
    let isHidden: Bool
    let isControllerFocused: Bool
    let boxArt: UIImage?
    let onSelect: () -> Void
    let onQuit: () -> Void
    let onToggleHidden: () -> Void

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .topTrailing) {
                    Color.clear
                        .aspectRatio(LibraryGridMetrics.tileAspect, contentMode: .fit)
                        .overlay {
                            artwork
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .strokeBorder(isRunning ? Color.accentColor : Color(.separator), lineWidth: isRunning ? 2 : 0.5)
                        )
                        .opacity(isHidden ? 0.55 : 1.0)

                    if isRunning {
                        Label("Running", systemImage: "play.fill")
                            .labelStyle(.iconOnly)
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                            .padding(6)
                            .background(Color.accentColor, in: Circle())
                            .padding(8)
                    } else if isHidden {
                        Label("Hidden", systemImage: "eye.slash.fill")
                            .labelStyle(.iconOnly)
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                            .padding(6)
                            .background(Color.secondary, in: Circle())
                            .padding(8)
                    }
                }

            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay {
                if isControllerFocused {
                    RoundedRectangle(cornerRadius: 15)
                        .strokeBorder(Color.accentColor, lineWidth: 3)
                        .padding(-5)
                }
            }
            .scaleEffect(isControllerFocused ? 1.04 : 1)
            .animation(.easeOut(duration: 0.12), value: isControllerFocused)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(action: onSelect) {
                Label(isRunning ? "Resume \(app.title)" : "Launch \(app.title)", systemImage: "play.fill")
            }
            if isRunning {
                Button(role: .destructive, action: onQuit) {
                    Label("Quit App", systemImage: "xmark.circle")
                }
            }
            Divider()
            Button(action: onToggleHidden) {
                Label(
                    isHidden ? "Unhide App" : "Hide App",
                    systemImage: isHidden ? "eye" : "eye.slash"
                )
            }
        }
        .accessibilityLabel(isRunning ? "\(app.title), currently running" : (isHidden ? "\(app.title), hidden" : app.title))
        .accessibilityHint(isRunning ? "Resumes streaming \(app.title)" : "Launches \(app.title) on \(host.name)")
    }

    @ViewBuilder
    private var artwork: some View {
        if let boxArt {
            Image(uiImage: boxArt)
                .resizable()
                .scaledToFill()
        } else {
            ZStack {
                Color(.secondarySystemGroupedBackground)
                VStack(spacing: 10) {
                    Image(systemName: "gamecontroller.fill")
                        .font(.title)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text(app.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isHidden ? .secondary : .primary)
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                        .minimumScaleFactor(0.8)
                }
                .padding(10)
            }
        }
    }
}

enum LibraryGridMetrics {
    static let spacing: CGFloat = 14
    static let margin: CGFloat = 20
    static let tileAspect: CGFloat = 2.0 / 3.0
    static let minimumTileWidth: CGFloat = 104
    static let maximumColumns = 6

    static func columnCount(forWidth width: CGFloat) -> Int {
        guard width > 0 else { return 2 }
        let fit = Int(((width + spacing) / (minimumTileWidth + spacing)).rounded(.down))
        return min(maximumColumns, max(2, fit))
    }
}
