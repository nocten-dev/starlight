import StarlightCore
import SwiftUI

struct MacHostListView: View {
    @Bindable var model: AppModel
    @State private var hostPendingRemoval: Host?

    var body: some View {
        Group {
            if model.hosts.isEmpty && model.undiscoveredNearbyHosts().isEmpty {
                ContentUnavailableView {
                    Label("No Hosts Yet", systemImage: "desktopcomputer")
                } description: {
                    Text("Add a PC running Sunshine or Moonshine, or wait for nearby hosts on your network.")
                } actions: {
                    Button {
                        model.isShowingAddHost = true
                    } label: {
                        Label("Add Host", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                }
            } else {
                List(selection: $model.selectedHostID) {
                    if !model.hosts.isEmpty {
                        Section("Hosts") {
                            ForEach(model.hosts) { host in
                                MacHostRowView(host: host, apps: model.appsByHostID[host.id] ?? [])
                                    .tag(host.id)
                                    .contextMenu {
                                        Button {
                                            model.selectedHostID = host.id
                                        } label: {
                                            Label("Open", systemImage: "arrow.forward.circle")
                                        }

                                        if MacHostMenuPolicy.canWake(host) {
                                            Button {
                                                Task { await model.wakeHost(host) }
                                            } label: {
                                                Label("Wake PC", systemImage: "power")
                                            }
                                        }

                                        if MacHostMenuPolicy.canPair(host) {
                                            Button {
                                                model.pairingTargetHost = host
                                            } label: {
                                                Label("Pair Host", systemImage: "lock.shield")
                                            }
                                        }

                                        Button {
                                            Task { await model.refreshHost(host.id) }
                                        } label: {
                                            Label("Refresh Status", systemImage: "arrow.clockwise")
                                        }

                                        Button {
                                            model.beginRenameHost(host)
                                        } label: {
                                            Label("Rename Host", systemImage: "pencil")
                                        }

                                        if MacHostMenuPolicy.canQuitRunningApp(host) {
                                            Button(role: .destructive) {
                                                Task { await model.quitRunningApp(on: host) }
                                            } label: {
                                                Label("Quit Running App", systemImage: "xmark.circle")
                                            }
                                        }

                                        Divider()

                                        Button(role: .destructive) {
                                            hostPendingRemoval = host
                                        } label: {
                                            Label("Remove Host", systemImage: "trash")
                                        }
                                    }
                            }
                        }
                    }

                    let nearby = model.undiscoveredNearbyHosts()
                    if !nearby.isEmpty {
                        Section("Nearby on Network") {
                            ForEach(nearby) { discovered in
                                Button {
                                    Task { await model.addDiscoveredHost(discovered) }
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "bonjour")
                                            .foregroundStyle(.tint)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(discovered.name)
                                                .font(.headline)
                                                .foregroundStyle(.primary)
                                            Text(discovered.address)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer(minLength: 6)
                                        Image(systemName: "plus.circle.fill")
                                            .foregroundStyle(.tint)
                                    }
                                    .padding(.vertical, 2)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .listStyle(.sidebar)
            }
        }
        .navigationTitle("Starlight")
        .toolbar {
            ToolbarItemGroup {
                ForEach(
                    HostRailPolicy.hostListTrailingItems(
                        hostCount: model.hosts.count,
                        isRefreshing: model.refreshingHosts
                    )
                ) { item in
                    switch item {
                    case .refresh:
                        Button {
                            Task { await model.refreshAllHosts() }
                        } label: {
                            Label("Refresh Hosts", systemImage: "arrow.clockwise")
                        }
                    case .addHost:
                        Button {
                            model.isShowingAddHost = true
                        } label: {
                            Label("Add Host", systemImage: "plus")
                        }
                    case .settings:
                        EmptyView()
                    }
                }
            }
        }
        .confirmationDialog(
            "Remove Host",
            isPresented: Binding(
                get: { hostPendingRemoval != nil },
                set: { if !$0 { hostPendingRemoval = nil } }
            ),
            titleVisibility: .visible,
            presenting: hostPendingRemoval
        ) { host in
            Button("Remove \(host.name)", role: .destructive) {
                model.removeHost(host)
                hostPendingRemoval = nil
            }
            Button("Cancel", role: .cancel) {
                hostPendingRemoval = nil
            }
        } message: { host in
            Text("Removing \(host.name) deletes it from Starlight on this Mac. You can add it again later.")
        }
    }
}

private struct MacHostRowView: View {
    let host: Host
    let apps: [StreamApp]

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: statusSymbol)
                .font(.title3)
                .foregroundStyle(statusColor)
                .frame(width: 24)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(host.name)
                    .font(.headline)
                    .lineLimit(1)
                Text("\(host.displayAddress) · \(statusSummary)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if host.currentGameId != 0 && host.state == .online {
                Image(systemName: "play.circle.fill")
                    .foregroundStyle(.tint)
            } else if !host.isPaired && host.state != .offline {
                Image(systemName: "lock.fill")
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
    }

    private var statusSymbol: String {
        switch host.state {
        case .online:
            return host.isPaired ? "desktopcomputer" : "lock.desktopcomputer"
        case .offline:
            return "desktopcomputer.trianglebadge.exclamationmark"
        case .unknown:
            return "desktopcomputer"
        }
    }

    private var statusColor: Color {
        switch host.state {
        case .online:
            return host.isPaired ? .accentColor : .orange
        case .offline, .unknown:
            return .secondary
        }
    }

    private var statusSummary: String {
        switch host.state {
        case .online:
            if !host.isPaired {
                return "Needs Pairing"
            }
            return MacRunningSessionPolicy.statusText(host: host, apps: apps)
        case .offline:
            return "Offline"
        case .unknown:
            return host.isPaired ? "Checking..." : "Needs Pairing"
        }
    }
}
