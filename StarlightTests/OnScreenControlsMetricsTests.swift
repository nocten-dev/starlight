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

    func testOverlayPadShrinksOnShortScreensOnly() {
        XCTAssertEqual(OnScreenControlsMetrics.overlayScale(for: CGSize(width: 610, height: 466)), 0.8)
        XCTAssertEqual(OnScreenControlsMetrics.overlayScale(for: CGSize(width: 883, height: 669)), 1)
    }

    func testPortraitShoulderGapMatchesDeckScale() {
        let innerControls = CGRect(x: 0, y: 463, width: 669, height: 488)
        let (left, right) = OnScreenControlsMetrics.portraitShoulderPairFrames(in: innerControls)
        let gap = OnScreenControlsMetrics.portraitShoulderGap(in: innerControls)
        XCTAssertEqual(left.maxX, gap.minX, accuracy: 0.001)
        XCTAssertEqual(right.minX, gap.maxX, accuracy: 0.001)
        XCTAssertGreaterThan(gap.width, 325)
        XCTAssertLessThan(gap.width, 340)
        XCTAssertEqual(gap.height, 44 * OnScreenControlsMetrics.deckScale(for: innerControls.size), accuracy: 0.001)

        let outerControls = CGRect(x: 0, y: 319, width: 466, height: 359)
        let outerGap = OnScreenControlsMetrics.portraitShoulderGap(in: outerControls)
        XCTAssertGreaterThan(outerGap.width, 210)
        XCTAssertLessThan(outerGap.width, 225)
    }
}
