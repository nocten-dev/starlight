import CoreGraphics
import StarlightCore
import SwiftUI

enum MacLibraryGridMetrics {
    static let spacing: CGFloat = 16
    static let margin: CGFloat = 20
    static let idealTileWidth: CGFloat = 156

    static func columnCount(forWidth available: CGFloat) -> Int {
        guard available > 0 else { return 4 }
        let raw = Int(((available + spacing) / (idealTileWidth + spacing)).rounded(.down))
        return max(2, min(raw, 8))
    }
}

struct MacHostDetailView: View {
    let host: Host
    @Bindable var model: AppModel

    @State private var searchText = ""
    @State private var showHiddenApps = false
    @State private var showQuitConfirmation = false
    @State private var pendingSwitchApp: StreamApp?
    @State private var gridWidth: CGFloat = 0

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

    private var columnCount: Int {
        MacLibraryGridMetrics.columnCount(forWidth: gridWidth)
    }

    var body: some View {
        Group {
            if !host.isPaired {
                ContentUnavailableView {
                    Label("Pairing Required", systemImage: "lock.shield")
                } description: {
                    Text("Pair this Mac with \(host.name) before viewing apps or starting a stream.")
                } actions: {
                    Button {
                        model.pairingTargetHost = host
                    } label: {
                        Label("Pair with \(host.name)", systemImage: "lock.open")
                    }
                    .buttonStyle(.borderedProminent)
                }
            } else if host.state == .offline && allApps.isEmpty {
                ContentUnavailableView {
                    Label("Host Offline", systemImage: "wifi.exclamationmark")
                } description: {
                    Text("\(host.name) could not be reached at \(host.displayAddress). Check that the PC is awake and Sunshine or Moonshine is running.")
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
                ProgressView("Loading apps...")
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
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if host.currentGameId != 0 {
                            runningSessionBanner
                        }

                        let columns = Array(
                            repeating: GridItem(.flexible(), spacing: MacLibraryGridMetrics.spacing, alignment: .top),
                            count: columnCount
                        )
                        LazyVGrid(columns: columns, spacing: MacLibraryGridMetrics.spacing) {
                            ForEach(visibleApps) { app in
                                let isHidden = model.isAppHidden(app.id, on: host.id)
                                MacAppTileView(
                                    app: app,
                                    isRunning: host.currentGameId == app.id,
                                    isHidden: isHidden,
                                    boxArt: model.boxArtCGImage(hostID: host.id, appID: app.id),
                                    onSelect: {
                                        select(app)
                                    },
                                    onQuit: {
                                        showQuitConfirmation = true
                                    },
                                    onToggleHidden: {
                                        model.setAppHidden(!isHidden, appId: app.id, on: host.id)
                                    }
                                )
                                .task(id: app.id) {
                                    await model.loadBoxArtIfNeeded(host: host, app: app)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, MacLibraryGridMetrics.margin)
                    .padding(.vertical, 16)
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.width - 2 * MacLibraryGridMetrics.margin } action: {
                    gridWidth = $0
                }
            }
        }
        .navigationTitle(host.name)
        .navigationSubtitle(host.displayAddress)
        .toolbarTitleMenu {
            Button {
                model.beginRenameHost(host)
            } label: {
                Label("Rename Host", systemImage: "pencil")
            }
        }
        .searchable(text: $searchText, prompt: "Search apps")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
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
                            model.pairingTargetHost = host
                        } label: {
                            Label("Pair Host", systemImage: "lock.shield")
                        }
                    case .resumeApp:
                        Button {
                            let target = runningApp ?? StreamApp(id: host.currentGameId, title: "Running App")
                            model.launchOrResume(host: host, app: target)
                        } label: {
                            Label("Resume Running App", systemImage: "play.fill")
                        }
                    case .quitApp:
                        Button {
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
                                systemImage: showHiddenApps ? "eye.slash" : "eye"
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
        .task(id: "status-\(host.id)") {
            // keep the running state current while the library is open, so a session
            // left on the host (or started from another device) shows without a manual refresh
            while !Task.isCancelled {
                try? await Task.sleep(for: MacRunningSessionPolicy.refreshInterval)
                guard !Task.isCancelled, host.isPaired, model.activeStream == nil else { continue }
                await model.refreshHost(host.id)
            }
        }
        .task(id: host.id) {
            if host.isPaired && (model.appsByHostID[host.id]?.isEmpty ?? true) {
                await model.loadApps(for: host)
            }
        }
        .confirmationDialog(
            "Quit Running App",
            isPresented: $showQuitConfirmation,
            titleVisibility: .visible
        ) {
            Button("Quit App on \(host.name)", role: .destructive) {
                Task { await model.quitRunningApp(on: host) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Quitting closes the current game or desktop session on \(host.name). Any unsaved progress will be lost.")
        }
        .confirmationDialog(
            switchDialogTitle,
            isPresented: Binding(
                get: { pendingSwitchApp != nil },
                set: { if !$0 { pendingSwitchApp = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingSwitchApp
        ) { app in
            Button("Quit and Start \(app.title)", role: .destructive) {
                Task { await quitThenLaunch(app) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("\(host.name) runs one stream at a time. Quitting closes \(runningTitleText) on \(host.name), and any unsaved progress there will be lost.")
        }
    }

    private var runningTitleText: String {
        MacRunningSessionPolicy.runningTitle(host: host, apps: allApps) ?? "the running app"
    }

    private var switchDialogTitle: String {
        guard let app = pendingSwitchApp else { return "" }
        return "Quit \(runningTitleText) and start \(app.title)?"
    }

    private func select(_ app: StreamApp) {
        switch MacRunningSessionPolicy.decision(host: host, app: app, apps: allApps) {
        case .launch, .resume:
            model.launchOrResume(host: host, app: app)
        case .switchApps:
            pendingSwitchApp = app
        }
    }

    private func quitThenLaunch(_ app: StreamApp) async {
        await model.quitRunningApp(on: host)
        await model.refreshHost(host.id)
        guard let updated = model.hosts.first(where: { $0.id == host.id }),
              updated.currentGameId == 0 else { return }
        model.launchOrResume(host: updated, app: app)
    }

    private var runningSessionBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "play.circle.fill")
                .font(.title2)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("Streaming on \(host.name)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(runningApp?.title ?? "An app that isn't in this list")
                    .font(.headline)
            }

            Spacer(minLength: 12)

            Button {
                let target = runningApp ?? StreamApp(id: host.currentGameId, title: "Running App")
                model.launchOrResume(host: host, app: target)
            } label: {
                Label("Resume", systemImage: "play.fill")
            }
            .buttonStyle(.borderedProminent)

            Button(role: .destructive) {
                showQuitConfirmation = true
            } label: {
                Label("Quit", systemImage: "xmark.circle")
            }
            .buttonStyle(.bordered)
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5)
        )
    }
}

private struct MacAppTileView: View {
    let app: StreamApp
    let isRunning: Bool
    let isHidden: Bool
    let boxArt: CGImage?
    let onSelect: () -> Void
    let onQuit: () -> Void
    let onToggleHidden: () -> Void

    var body: some View {
        Button(action: onSelect) {
            ZStack {
                if let boxArt {
                    Image(decorative: boxArt, scale: 1)
                        .resizable()
                        .scaledToFill()
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "gamecontroller.fill")
                            .font(.title)
                            .foregroundStyle(.secondary)
                        Text(app.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.center)
                            .lineLimit(3)
                            .padding(.horizontal, 10)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .controlBackgroundColor))
                }
            }
            .frame(maxWidth: .infinity)
            .aspectRatio(3.0 / 4.0, contentMode: .fit)
            .clipped()
            .overlay(alignment: .topTrailing) {
                if isRunning {
                    Image(systemName: "play.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.white, Color.accentColor)
                        .padding(8)
                } else if isHidden {
                    Image(systemName: "eye.slash.fill")
                        .font(.caption)
                        .padding(6)
                        .background(.ultraThinMaterial, in: Circle())
                        .padding(8)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(
                        isRunning ? Color.accentColor : Color(nsColor: .separatorColor),
                        lineWidth: isRunning ? 2 : 0.5
                    )
            )
            .opacity(isHidden ? 0.6 : 1.0)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                onSelect()
            } label: {
                Label(isRunning ? "Resume" : "Launch", systemImage: "play.fill")
            }

            if isRunning {
                Button(role: .destructive) {
                    onQuit()
                } label: {
                    Label("Quit App", systemImage: "xmark.circle")
                }
            }

            Divider()

            Button {
                onToggleHidden()
            } label: {
                Label(
                    isHidden ? "Show App" : "Hide App",
                    systemImage: isHidden ? "eye" : "eye.slash"
                )
            }
        }
    }
}
