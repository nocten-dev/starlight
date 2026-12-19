import SwiftUI

@main
struct StarlightApp: App {
    var body: some Scene {
        WindowGroup {
            NavigationStack {
                ContentUnavailableView(
                    "No Hosts Yet",
                    systemImage: "desktopcomputer",
                    description: Text("Add a PC running Sunshine or Moonshine to start streaming.")
                )
                .navigationTitle("Starlight")
            }
        }
    }
}
