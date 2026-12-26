import StarlightCore
import SwiftUI

struct TVHostGridView: View {
    @Bindable var model: AppModel
    let onSelectHost: (Host) -> Void
    let onOpenSettings: () -> Void

    @State private var hostPendingRemoval: Host?

    private let columns = [
        GridItem(.adaptive(minimum: 460, maximum: 560), spacing: 48, alignment: .top)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 44) {
                headerBar

                if model.hosts.isEmpty {
                    emptyHostsCard
                } else {
                    VStack(alignment: .leading, spacing: 24) {
                        Text("Saved PCs")
                            .font(.headline)
                            .foregroundStyle(.secondary)

                        LazyVGrid(columns: columns, spacing: 40) {
                            ForEach(model.hosts) { host in
                                TVHostCard(
                                    host: host,
                                    statusText: hostStatusText(for: host),
                                    statusColor: hostStatusColor(for: host),
                                    onSelect: {
                                        if host.isPaired {
                                            onSelectHost(host)
                                        } else {
                                            model.pairingTargetHost = host
                                        }
                                    }
                                )
                                .contextMenu {
                                    if !host.isPaired {
                                        Button {
                                            model.pairingTargetHost = host
                                        } label: {
                                            Label("Pair Host", systemImage: "lock.shield")
                                        }
                                    } else {
                                        Button {
                                            onSelectHost(host)
                                        } label: {
                                            Label("Open Apps", systemImage: "square.grid.2x2")
                                        }
                                    }
                                    if host.state == .offline, host.macAddress != nil {
                                        Button {
                                            Task { await model.wakeHost(host) }
                                        } label: {
                                            Label("Wake PC", systemImage: "power")
                                        }
                                    }
                                    Button(role: .destructive) {
                                        hostPendingRemoval = host
                                    } label: {
                                        Label("Remove PC", systemImage: "trash")
                                    }
                                }
                            }
                        }
                    }
                }

                let nearby = model.undiscoveredNearbyHosts()
                if !nearby.isEmpty {
                    VStack(alignment: .leading, spacing: 24) {
                        Text("Nearby PCs")
                            .font(.headline)
                            .foregroundStyle(.secondary)

                        LazyVGrid(columns: columns, spacing: 40) {
                            ForEach(nearby) { discovered in
                                Button {
                                    Task { await model.addDiscoveredHost(discovered) }
                                } label: {
                                    HStack(spacing: 20) {
                                        Image(systemName: "plus.circle.fill")
                                            .font(.title2)
                                            .foregroundStyle(.tint)
                                        VStack(alignment: .leading, spacing: 6) {
                                            Text(discovered.name)
                                                .font(.title3.weight(.semibold))
                                                .lineLimit(1)
                                            Text(discovered.address)
                                                .font(.callout)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                        Text("Add")
                                            .font(.callout.weight(.semibold))
                                            .foregroundStyle(.tint)
                                    }
                                    .padding(28)
                                    .frame(maxWidth: .infinity, minHeight: 140, alignment: .leading)
                                }
                                .buttonStyle(.card)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 80)
            .padding(.vertical, 52)
        }
        .alert(
            "Remove PC?",
            isPresented: Binding(
                get: { hostPendingRemoval != nil },
                set: { if !$0 { hostPendingRemoval = nil } }
            ),
            presenting: hostPendingRemoval
        ) { host in
            Button("Remove", role: .destructive) {
                model.removeHost(host)
                hostPendingRemoval = nil
            }
            Button("Cancel", role: .cancel) {
                hostPendingRemoval = nil
            }
        } message: { host in
            Text("Remove \(host.name) from Starlight? You can add it again later.")
        }
    }

    private var headerBar: some View {
        HStack(alignment: .center, spacing: 24) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Starlight")
                    .font(.largeTitle.weight(.bold))
                Text("Select a PC to browse apps and start streaming.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                model.isShowingAddHost = true
            } label: {
                Label("Add PC", systemImage: "plus")
            }
            .accessibilityIdentifier("tv-add-host-button")

            Button {
                Task { await model.refreshAllHosts() }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .disabled(model.refreshingHosts)
            .accessibilityIdentifier("tv-refresh-hosts-button")

            Button {
                onOpenSettings()
            } label: {
                Label("Settings", systemImage: "gearshape")
            }
            .accessibilityIdentifier("tv-settings-button")
        }
        .focusSection()
    }

    private var emptyHostsCard: some View {
        VStack(spacing: 24) {
            Image(systemName: "desktopcomputer")
                .font(.system(size: 64))
                .foregroundStyle(.secondary)
            Text("No PCs Saved Yet")
                .font(.title2.weight(.semibold))
            Text("Add a gaming PC running Sunshine, Apollo, or GeForce Experience by address, or wait for nearby hosts to appear.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 780)
            Button {
                model.isShowingAddHost = true
            } label: {
                Label("Add PC by Address", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 80)
    }

    private func hostStatusText(for host: Host) -> String {
        switch host.state {
        case .offline:
            return "Offline"
        case .unknown:
            return host.isPaired ? "Checking..." : "Not Paired"
        case .online:
            if !host.isPaired {
                return "Not Paired"
            }
            return RunningSessionPolicy.statusText(
                host: host,
                apps: model.appsByHostID[host.id] ?? []
            )
        }
    }

    private func hostStatusColor(for host: Host) -> Color {
        switch host.state {
        case .offline:
            return .secondary
        case .unknown:
            return .secondary
        case .online:
            if !host.isPaired {
                return .orange
            }
            return host.currentGameId != 0 ? .blue : .green
        }
    }
}

private struct TVHostCard: View {
    let host: Host
    let statusText: String
    let statusColor: Color
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .center, spacing: 14) {
                    Image(systemName: "desktopcomputer")
                        .font(.title2)
                        .foregroundStyle(host.state == .offline ? .secondary : .primary)

                    Spacer()

                    HStack(spacing: 8) {
                        Circle()
                            .fill(statusColor)
                            .frame(width: 12, height: 12)
                        Text(statusText)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(statusColor.opacity(0.18), in: Capsule())
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text(host.name)
                        .font(.title3.weight(.bold))
                        .lineLimit(1)
                    Text(host.displayAddress)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                HStack {
                    Label(
                        host.isPaired ? "Paired" : "Select to Pair",
                        systemImage: host.isPaired ? "checkmark.shield.fill" : "lock.shield"
                    )
                    .font(.caption)
                    .foregroundStyle(host.isPaired ? Color.secondary : Color.orange)
                    Spacer()
                }
            }
            .padding(28)
            .frame(maxWidth: .infinity, minHeight: 200, alignment: .leading)
        }
        .buttonStyle(.card)
        .accessibilityIdentifier("tv-host-card-\(host.name)")
    }
}
