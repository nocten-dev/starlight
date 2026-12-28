import AppIntents
import StarlightCore

struct StarlightShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartStreamIntent(),
            phrases: [
                "Stream \(\.$app) with \(.applicationName)",
                "Start \(\.$app) in \(.applicationName)",
                "Stream with \(.applicationName)"
            ],
            shortTitle: "Start Stream",
            systemImageName: "play.tv"
        )
        AppShortcut(
            intent: OpenHostIntent(),
            phrases: [
                "Open \(\.$target) in \(.applicationName)",
                "Show \(\.$target) in \(.applicationName)"
            ],
            shortTitle: "Open PC",
            systemImageName: "desktopcomputer"
        )
    }
}
