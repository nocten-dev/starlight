import SwiftUI

struct HostListView: View {
    @Bindable var model: AppModel
    @Binding var selectedHostID: UUID?
    var windowID: UUID? = nil
    var isSplitSidebar: Bool = false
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
                        model.presentAddHost(in: windowID)
                    } label: {
                        Label("Add Host", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                }
            } else {
                List(selection: $selectedHostID) {
                    if !model.hosts.isEmpty {
                        Section("Hosts") {
                            ForEach(model.hosts) { host in
                                HostRowView(host: host, apps: model.appsByHostID[host.id] ?? [])
                                    .tag(host.id)
                                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                        Button(role: .destructive) {
                                            hostPendingRemoval = host
                                        } label: {
                                            Label("Remove", systemImage: "trash")
                                        }
                                    }
                                    .swipeActions(edge: .leading, allowsFullSwipe: false) {
                                        if host.state == .offline && host.macAddress != nil {
                                            Button {
                                                Task { await model.wakeHost(host) }
                                            } label: {
                                                Label("Wake", systemImage: "power")
                                            }
                                            .tint(.green)
                                        } else if !host.isPaired {
                                            Button {
                                                model.presentPairing(for: host, in: windowID)
                                            } label: {
                                                Label("Pair", systemImage: "lock.open")
                                            }
                                            .tint(.accentColor)
                                        } else {
                                            Button {
                                                Task { await model.refreshHost(host.id) }
                                            } label: {
                                                Label("Refresh", systemImage: "arrow.clockwise")
                                            }
                                            .tint(.accentColor)
                                        }
                                    }
                                    .contextMenu {
                                        Button {
                                            selectedHostID = host.id
                                        } label: {
                                            Label("Open", systemImage: "arrow.forward.circle")
                                        }

                                        if host.state == .offline && host.macAddress != nil {
                                            Button {
                                                Task { await model.wakeHost(host) }
                                            } label: {
                                                Label("Wake PC", systemImage: "power")
                                            }
                                        }

                                        if !host.isPaired {
                                            Button {
                                                model.presentPairing(for: host, in: windowID)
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
                                            model.modalWindowID = windowID
                                            model.beginRenameHost(host)
                                        } label: {
                                            Label("Rename Host", systemImage: "pencil")
                                        }

                                        if host.currentGameId != 0 && host.isPaired {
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
                                    HStack(spacing: 12) {
                                        Image(systemName: "bonjour")
                                            .foregroundStyle(.tint)
                                            .accessibilityHidden(true)

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(discovered.name)
                                                .font(.headline)
                                                .foregroundStyle(.primary)
                                            Text(discovered.address)
                                                .font(.subheadline)
                                                .foregroundStyle(.secondary)
                                        }

                                        Spacer(minLength: 8)

                                        Label("Add", systemImage: "plus.circle.fill")
                                            .labelStyle(.iconOnly)
                                            .foregroundStyle(.tint)
                                    }
                                    .frame(minHeight: 44)
                                }
                                .accessibilityLabel("Add nearby host \(discovered.name)")
                                .accessibilityHint("Adds \(discovered.address) to your host list")
                            }
                        }
                    }
                }
                .refreshable {
                    let task = Task { await model.refreshAllHosts() }
                    await task.value
                }
            }
        }
        .navigationTitle(isSplitSidebar ? "" : "Starlight")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    model.presentSettings(in: windowID)
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
            }

            ToolbarItemGroup(placement: .topBarTrailing) {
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
                            model.presentAddHost(in: windowID)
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
            Text("Removing \(host.name) deletes it from Starlight on this device. You can add it again later.")
        }
    }
}

private struct HostRowView: View {
    let host: Host
    let apps: [StreamApp]

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: statusSymbol)
                .font(.title3)
                .foregroundStyle(statusColor)
                .frame(minWidth: 28, minHeight: 28)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(host.name)
                    .font(.headline)
                    .foregroundStyle(.primary)

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        Text(host.displayAddress)
                        Text("·")
                            .accessibilityHidden(true)
                        Text(statusSummary)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(host.displayAddress)
                        Text(statusSummary)
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)

            if host.currentGameId != 0 && host.state == .online {
                Image(systemName: "play.circle.fill")
                    .foregroundStyle(.tint)
                    .accessibilityLabel("App running")
            } else if !host.isPaired && host.state != .offline {
                Image(systemName: "lock.fill")
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Not paired")
            }
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(host.name), \(statusSummary), \(host.displayAddress)")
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
        case .offline:
            return .secondary
        case .unknown:
            return .secondary
        }
    }

    private var statusSummary: String {
        switch host.state {
        case .online:
            if !host.isPaired {
                return "Needs Pairing"
            }
            return RunningSessionPolicy.statusText(host: host, apps: apps)
        case .offline:
            return "Offline"
        case .unknown:
            return host.isPaired ? "Checking…" : "Needs Pairing"
        }
    }
}
