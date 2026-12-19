import XCTest
@testable import Starlight

final class LibraryGridTests: XCTestCase {
    func testColumnCountGrowsWithWidthAndNeverDropsBelowTwo() {
        XCTAssertEqual(LibraryGridMetrics.columnCount(forWidth: 0), 2)
        XCTAssertEqual(LibraryGridMetrics.columnCount(forWidth: 200), 2)
        XCTAssertEqual(LibraryGridMetrics.columnCount(forWidth: 360), 3)
        XCTAssertEqual(LibraryGridMetrics.columnCount(forWidth: 629), 5)
        XCTAssertEqual(LibraryGridMetrics.columnCount(forWidth: 4000), LibraryGridMetrics.maximumColumns)
    }

    func testTilesStayAtLeastTheMinimumWidth() {
        for width in stride(from: 200.0, through: 1100.0, by: 7.0) {
            let columns = CGFloat(LibraryGridMetrics.columnCount(forWidth: width))
            let tile = (width - (columns - 1) * LibraryGridMetrics.spacing) / columns
            if columns > 2 {
                XCTAssertGreaterThanOrEqual(tile, LibraryGridMetrics.minimumTileWidth, "width \(width)")
            }
        }
    }
}
