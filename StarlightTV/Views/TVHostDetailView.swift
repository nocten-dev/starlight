import StarlightCore
import SwiftUI

private struct TVPendingAppSwitch: Identifiable, Equatable {
    let id = UUID()
    let app: StreamApp
    let runningTitle: String
}

struct TVHostDetailView: View {
    let hostID: UUID
    @Bindable var model: AppModel
    let onRemovedHost: () -> Void

    @State private var showQuitConfirmation = false
    @State private var showRemoveConfirmation = false
    @State private var pendingSwitch: TVPendingAppSwitch?

    private let appColumns = [
        GridItem(.adaptive(minimum: 270, maximum: 320), spacing: 40, alignment: .top)
    ]

    private var host: Host? {
        model.hosts.first(where: { $0.id == hostID })
    }

    var body: some View {
        if let host {
            let apps = visibleApps(for: host)
            let runningApp = (model.appsByHostID[host.id] ?? []).first { $0.id == host.currentGameId }

            ScrollView {
                VStack(alignment: .leading, spacing: 40) {
                    headerBar(for: host)

                    if host.isPaired && host.state != .offline && host.currentGameId != 0 {
                        runningSessionBanner(host: host, runningApp: runningApp)
                    }

                    if !host.isPaired {
                        unpairedCard(host: host)
                    } else if host.state == .offline && apps.isEmpty {
                        offlineCard(host: host)
                    } else if apps.isEmpty && model.loadingAppsHostIDs.contains(host.id) {
                        HStack(spacing: 16) {
                            ProgressView()
                            Text("Loading apps from \(host.name)...")
                                .font(.title3)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 80)
                    } else if apps.isEmpty {
                        VStack(spacing: 20) {
                            Image(systemName: "square.grid.2x2")
                                .font(.system(size: 56))
                                .foregroundStyle(.secondary)
                            Text("No Apps Found")
                                .font(.title3.weight(.semibold))
                            Text("Refresh to load apps from \(host.name).")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 80)
                    } else {
                        VStack(alignment: .leading, spacing: 24) {
                            Text("Apps")
                                .font(.headline)
                                .foregroundStyle(.secondary)

                            LazyVGrid(columns: appColumns, spacing: 44) {
                                ForEach(apps) { app in
                                    TVAppCard(
                                        app: app,
                                        isRunning: host.currentGameId == app.id,
                                        boxArt: model.boxArtCGImage(hostID: host.id, appID: app.id),
                                        onSelect: { select(app: app, on: host) }
                                    )
                                    .task {
                                        await model.loadBoxArtIfNeeded(host: host, app: app)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 80)
                .padding(.vertical, 52)
            }
            .alert(
                "Quit Running App?",
                isPresented: $showQuitConfirmation
            ) {
                Button("Quit App", role: .destructive) {
                    Task { await model.quitRunningApp(on: host) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Quitting closes \(runningApp?.title ?? "the running app") on \(host.name). Any unsaved progress there will be lost.")
            }
            .alert(
                pendingSwitch.map { "Quit \($0.runningTitle) and start \($0.app.title)?" } ?? "",
                isPresented: Binding(
                    get: { pendingSwitch != nil },
                    set: { if !$0 { pendingSwitch = nil } }
                ),
                presenting: pendingSwitch
            ) { pending in
                Button("Quit and Start \(pending.app.title)", role: .destructive) {
                    Task { await confirmSwitch(pending, on: host) }
                }
                Button("Cancel", role: .cancel) {
                    pendingSwitch = nil
                }
            } message: { pending in
                Text("\(host.name) runs one stream at a time. Quitting closes \(pending.runningTitle) on \(host.name), and any unsaved progress there will be lost.")
            }
            .alert(
                "Remove PC?",
                isPresented: $showRemoveConfirmation
            ) {
                Button("Remove", role: .destructive) {
                    model.removeHost(host)
                    onRemovedHost()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Remove \(host.name) from Starlight? You can add it again later.")
            }
            .task(id: host.id) {
                guard !model.demoMode else { return }
                if host.isPaired && (model.appsByHostID[host.id]?.isEmpty ?? true) {
                    await model.refreshHost(host.id)
                }
                while !Task.isCancelled {
                    try? await Task.sleep(for: RunningSessionPolicy.refreshInterval)
                    guard !Task.isCancelled else { break }
                    if model.activeStream == nil {
                        await model.refreshHost(host.id)
                    }
                }
            }
        } else {
            ContentUnavailableView("PC Removed", systemImage: "desktopcomputer")
        }
    }

    private func headerBar(for host: Host) -> some View {
        HStack(alignment: .center, spacing: 24) {
            VStack(alignment: .leading, spacing: 6) {
                Text(host.name)
                    .font(.largeTitle.weight(.bold))
                    .lineLimit(1)
                Text(subtitleText(for: host))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            if host.state == .offline, host.macAddress != nil {
                Button {
                    Task { await model.wakeHost(host) }
                } label: {
                    Label("Wake PC", systemImage: "power")
                }
                .accessibilityIdentifier("tv-host-wake-button")
            }

            if !host.isPaired {
                Button {
                    model.pairingTargetHost = host
                } label: {
                    Label("Pair Host", systemImage: "lock.shield")
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("tv-host-pair-button")
            }

            Button {
                Task { await model.refreshHost(host.id) }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .disabled(model.loadingAppsHostIDs.contains(host.id))
            .accessibilityIdentifier("tv-host-refresh-button")

            Button(role: .destructive) {
                showRemoveConfirmation = true
            } label: {
                Label("Remove", systemImage: "trash")
            }
            .accessibilityIdentifier("tv-host-remove-button")
        }
    }

    private func subtitleText(for host: Host) -> String {
        if let external = host.resolvedExternalAddress {
            return "\(host.displayAddress) · \(external.detailLine)"
        }
        return host.displayAddress
    }

    private func runningSessionBanner(host: Host, runningApp: StreamApp?) -> some View {
        HStack(spacing: 24) {
            Image(systemName: "play.circle.fill")
                .font(.title)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text("Streaming on \(host.name)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(runningApp?.title ?? "An app that isn't in this list")
                    .font(.title3.weight(.semibold))
                    .lineLimit(1)
            }

            Spacer(minLength: 24)

            Button {
                let target = runningApp ?? StreamApp(id: host.currentGameId, title: "Running App")
                model.launchOrResume(host: host, app: target)
            } label: {
                Label("Resume", systemImage: "play.fill")
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("tv-running-resume")

            Button(role: .destructive) {
                showQuitConfirmation = true
            } label: {
                Label("Quit", systemImage: "xmark.circle")
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("tv-running-quit")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 32)
        .padding(.vertical, 24)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tv-running-banner")
    }

    private func unpairedCard(host: Host) -> some View {
        VStack(spacing: 24) {
            Image(systemName: "lock.shield")
                .font(.system(size: 56))
                .foregroundStyle(.orange)
            Text("Pair with \(host.name)")
                .font(.title2.weight(.semibold))
            Text("Pair this Apple TV with \(host.name) to see its apps and start streaming.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Button {
                model.pairingTargetHost = host
            } label: {
                Label("Start Pairing", systemImage: "lock.shield")
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 64)
    }

    private func offlineCard(host: Host) -> some View {
        VStack(spacing: 24) {
            Image(systemName: "wifi.slash")
                .font(.system(size: 56))
                .foregroundStyle(.secondary)
            Text("\(host.name) Is Offline")
                .font(.title2.weight(.semibold))
            Text("Check that the PC is awake and Sunshine or Apollo is running.")
                .font(.callout)
                .foregroundStyle(.secondary)
            if host.macAddress != nil {
                Button {
                    Task { await model.wakeHost(host) }
                } label: {
                    Label("Wake PC", systemImage: "power")
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 64)
    }

    private func visibleApps(for host: Host) -> [StreamApp] {
        let hidden = model.hiddenAppIDsByHostID[host.id] ?? []
        return (model.appsByHostID[host.id] ?? []).filter { !hidden.contains($0.id) }
    }

    private func select(app: StreamApp, on host: Host) {
        let allApps = model.appsByHostID[host.id] ?? []
        switch RunningSessionPolicy.decision(host: host, app: app, apps: allApps) {
        case .launch, .resume:
            model.launchOrResume(host: host, app: app)
        case .switchApps(let runningTitle):
            pendingSwitch = TVPendingAppSwitch(app: app, runningTitle: runningTitle)
        }
    }

    private func confirmSwitch(_ pending: TVPendingAppSwitch, on host: Host) async {
        pendingSwitch = nil
        if model.demoMode {
            model.launchOrResume(host: host, app: pending.app)
            return
        }
        await model.quitRunningApp(on: host)
        await model.refreshHost(host.id)
        guard let latest = model.hosts.first(where: { $0.id == host.id }) else { return }
        if latest.currentGameId != 0 {
            if model.bannerError == nil {
                model.statusNotice = "\(latest.name) still has an app running. Try again in a moment."
            }
            return
        }
        model.launchOrResume(host: latest, app: pending.app)
    }
}

private struct TVAppCard: View {
    let app: StreamApp
    let isRunning: Bool
    let boxArt: CGImage?
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 14) {
                ZStack(alignment: .topTrailing) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 16)
                            .fill(Color.white.opacity(0.08))

                        if let boxArt {
                            Image(decorative: boxArt, scale: 1)
                                .resizable()
                                .scaledToFill()
                        } else {
                            VStack(spacing: 14) {
                                Image(systemName: "gamecontroller.fill")
                                    .font(.system(size: 44))
                                    .foregroundStyle(.secondary)
                                Text(app.title)
                                    .font(.callout.weight(.semibold))
                                    .multilineTextAlignment(.center)
                                    .lineLimit(3)
                                    .padding(.horizontal, 16)
                            }
                        }
                    }
                    .frame(height: 220)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 16))

                    if isRunning {
                        Label("Running", systemImage: "play.fill")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(.blue, in: Capsule())
                            .foregroundStyle(.white)
                            .padding(12)
                    }
                }

                Text(app.title)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 6)
                    .padding(.bottom, 6)
            }
            .padding(14)
        }
        .buttonStyle(.card)
        .accessibilityIdentifier("tv-app-card-\(app.title)")
    }
}
