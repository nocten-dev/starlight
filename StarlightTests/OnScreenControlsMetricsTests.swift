import XCTest
@testable import Starlight

final class OnScreenControlsMetricsTests: XCTestCase {
    func testDeckScaleFillsTheLimitingSideOfTheDeck() {
        XCTAssertEqual(OnScreenControlsMetrics.deckScale(for: CGSize(width: 669, height: 455)), 455.0 / 330.0, accuracy: 0.001)
        XCTAssertEqual(OnScreenControlsMetrics.deckScale(for: CGSize(width: 400, height: 900)), 1.25, accuracy: 0.001)
    }

    func testDeckScaleStaysInAThumbFriendlyRange() {
        XCTAssertEqual(OnScreenControlsMetrics.deckScale(for: CGSize(width: 669, height: 900)), 1.5)
        XCTAssertEqual(OnScreenControlsMetrics.deckScale(for: CGSize(width: 200, height: 200)), 0.75)
    }

    func testDeckAtTheReferenceSizeIsUnscaled() {
        XCTAssertEqual(OnScreenControlsMetrics.deckScale(for: OnScreenControlsMetrics.deckReferenceSize), 1)
    }
}
