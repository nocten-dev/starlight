import XCTest
@testable import Starlight

final class SmokeTests: XCTestCase {
    func testMoonlightStageName() {
        let name = String(cString: LiGetStageName(STAGE_RTSP_HANDSHAKE))
        XCTAssertEqual(name, "RTSP handshake")
    }
}
