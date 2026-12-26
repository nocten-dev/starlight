import StarlightCore
import XCTest
@testable import Starlight

final class TVSmokeTests: XCTestCase {
    @MainActor
    func testAppModelInitializesOnTVOS() throws {
        let suite = "starlight.tv.smoke.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let model = AppModel(
            settingsStore: SettingsStore(defaults: defaults),
            identityStore: ClientIdentityStore(ephemeral: try ClientIdentityStore.generateEphemeral())
        )
        XCTAssertTrue(model.hosts.isEmpty)
        XCTAssertEqual(model.settings.videoScaling, .fit)
    }
}
