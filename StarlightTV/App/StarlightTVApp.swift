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
            TVRootPlaceholderView(model: model)
                .onOpenURL { url in
                    Task { await model.handleOpenURL(url) }
                }
        }
    }
}

private struct TVRootPlaceholderView: View {
    @Bindable var model: AppModel

    var body: some View {
        NavigationStack {
            Text("Starlight")
                .font(.largeTitle)
                .onAppear {
                    #if DEBUG
                    model.applyLaunchArguments()
                    #endif
                }
        }
    }
}
