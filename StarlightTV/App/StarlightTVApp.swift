import AppIntents
import StarlightCore
import SwiftUI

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
                    if let host = model.hosts.first(where: { $0.id == hostID }) {
                        Text(host.name)
                            .font(.largeTitle)
                    } else {
                        ContentUnavailableView("Host Removed", systemImage: "desktopcomputer")
                    }
                case .settings:
                    Text("Settings")
                        .font(.largeTitle)
                }
            }
        }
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
