import AppKit
import StarlightCore
import SwiftUI
import XCTest
@testable import Starlight

@MainActor
final class MacStreamWindowLayoutTests: XCTestCase {
    func testWindowedPictureIsNotCoveredByTheTitleBar() async throws {
        let suite = "MacStreamWindowLayoutTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let identityStore = ClientIdentityStore(service: suite)
        defer {
            identityStore.deleteAll()
            defaults.removePersistentDomain(forName: suite)
        }
        let model = AppModel(settingsStore: SettingsStore(defaults: defaults), identityStore: identityStore)
        model.applyLaunchArguments(["-ui-screenshot", "stream", "-demo-aspect", "16:9", "-demo-shape", "widescreen"])
        let context = try XCTUnwrap(model.activeStream)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 752),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: MacStreamView(
            context: context, model: model, streamCommands: MacStreamCommandBridge(), onClose: {}
        ))
        window.orderFront(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(500))
        window.contentView?.layoutSubtreeIfNeeded()

        let content = try XCTUnwrap(window.contentView)
        let picture = try XCTUnwrap(Self.find(MacSampleBufferHostView.self, in: content))
        let frame = picture.convert(picture.bounds, to: nil)
        XCTAssertLessThan(window.contentLayoutRect.height, content.bounds.height, "the title bar must overlap the content")
        XCTAssertEqual(frame.maxY, window.contentLayoutRect.maxY, accuracy: 1)
        XCTAssertEqual(frame.minY, 0, accuracy: 1)
        XCTAssertEqual(frame.width, content.bounds.width, accuracy: 1)
    }

    private static func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        if let match = view as? T { return match }
        for child in view.subviews {
            if let match = find(type, in: child) { return match }
        }
        return nil
    }
}
