import XCTest
@testable import Starlight

final class KeyboardShortcutPolicyTests: XCTestCase {
    func testLibraryShortcutsAreOnWhenNothingElseIsOpen() {
        let context = KeyboardShortcutContext()
        for shortcut in LibraryShortcut.allCases {
            XCTAssertTrue(context.isEnabled(shortcut), "\(shortcut)")
        }
    }

    func testNoLibraryShortcutFiresDuringAStream() {
        let context = KeyboardShortcutContext(streamActive: true)
        for shortcut in LibraryShortcut.allCases {
            XCTAssertFalse(context.isEnabled(shortcut), "\(shortcut)")
        }
    }

    func testAStreamWinsOverEveryOtherState() {
        let context = KeyboardShortcutContext(
            streamActive: true,
            addHostShowing: false,
            settingsShowing: true,
            pairingShowing: true
        )
        XCTAssertFalse(context.isEnabled(.refreshHosts))
    }

    func testASheetBlocksOpeningAnotherOneButNotARefresh() {
        let sheets = [
            KeyboardShortcutContext(addHostShowing: true),
            KeyboardShortcutContext(settingsShowing: true),
            KeyboardShortcutContext(pairingShowing: true)
        ]
        for context in sheets {
            XCTAssertFalse(context.isEnabled(.addHost), "\(context)")
            XCTAssertFalse(context.isEnabled(.settings), "\(context)")
            XCTAssertTrue(context.isEnabled(.refreshHosts), "\(context)")
        }
    }

    @MainActor
    func testTheModelReportsItsOwnState() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "starlight.shortcuts.\(UUID().uuidString)"))
        let identityStore = ClientIdentityStore(service: "com.patrickhere.starlight.shortcuts.\(UUID().uuidString)")
        addTeardownBlock { identityStore.deleteAll() }
        let model = AppModel(settingsStore: SettingsStore(defaults: defaults), identityStore: identityStore)
        XCTAssertEqual(model.shortcutContext, KeyboardShortcutContext())

        model.isShowingSettings = true
        XCTAssertEqual(model.shortcutContext, KeyboardShortcutContext(settingsShowing: true))
        model.isShowingSettings = false

        let host = Host(name: "Desk PC", address: "192.0.2.80")
        model.activeStream = ActiveStreamContext(host: host, app: StreamApp(id: 1, title: "Desktop", isHDRSupported: false), isResume: false)
        XCTAssertTrue(model.shortcutContext.streamActive)
        XCTAssertFalse(model.shortcutContext.isEnabled(.addHost))
        model.activeStream = nil
        XCTAssertTrue(model.shortcutContext.isEnabled(.addHost))
    }
}
