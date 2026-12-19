import XCTest

@MainActor
final class LibraryPoseUITests: PoseUITestCase {
    override var launchScreen: String { "host-detail" }

    private var firstApp: XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Steam Big Picture'")).firstMatch
    }

    private var interactiveElements: [XCUIElement] {
        let types: [XCUIElement.ElementType] = [.button, .cell, .textField, .searchField, .switch, .slider, .link]
        return types.flatMap { app.descendants(matching: $0).allElementsBoundByIndex }
    }

    func testLibraryUprightLooksDeliberate() throws {
        try enter(angle: .pi, portrait: true, ready: firstApp)
        snapshot("library-upright")

        let tiles = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Hades II' OR label CONTAINS 'Cyberpunk' OR label CONTAINS 'Desktop' OR label BEGINSWITH 'Steam Big Picture'"))
        let frames = tiles.allElementsBoundByIndex.map(\.frame).filter { $0.width > 40 && $0.height > 40 }
        let search = app.searchFields.firstMatch
        if search.exists {
            for frame in frames {
                XCTAssertFalse(frame.intersects(search.frame.insetBy(dx: 1, dy: 1)), "search overlaps a tile")
            }
        }
        for frame in frames {
            XCTAssertGreaterThanOrEqual(frame.minX, 0)
            XCTAssertLessThanOrEqual(frame.maxX, window.maxX + 1)
        }
    }

    func testLibraryLaptopKeepsEverythingOnTheRaisedHalf() throws {
        try enter(angle: 1.8, portrait: true, ready: firstApp)
        snapshot("library-laptop")

        let fold = window.midY
        let below = interactiveElements.filter {
            $0.exists && $0.frame.height > 0 && $0.frame.minY > fold + 1 && $0.isHittable
        }
        XCTAssertTrue(
            below.isEmpty,
            "interactive elements below the fold: \(below.map { "\($0.elementType.rawValue) \($0.label) \($0.frame)" })"
        )
    }
}
