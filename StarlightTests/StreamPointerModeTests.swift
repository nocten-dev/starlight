import XCTest
@testable import Starlight

final class StreamPointerModeTests: XCTestCase {
    func testALockedPointerSendsDeltas() {
        XCTAssertEqual(StreamPointerPolicy.mode(isCaptured: true, isLocked: true), .relative)
    }

    func testAnUnlockedPointerSendsItsPosition() {
        XCTAssertEqual(StreamPointerPolicy.mode(isCaptured: true, isLocked: false), .absolute)
    }

    func testReleasedStaysReleasedWhateverTheLockSays() {
        XCTAssertEqual(StreamPointerPolicy.mode(isCaptured: false, isLocked: true), .released)
        XCTAssertEqual(StreamPointerPolicy.mode(isCaptured: false, isLocked: false), .released)
    }

    func testTheModeFollowsTheSystemLockNotTheRequest() {
        let state = StreamPointerState()
        // a fresh state has not heard from the scene yet: the pointer is the ipad's until the system says locked
        XCTAssertEqual(state.mode, .absolute)
        state.setLocked(true)
        XCTAssertEqual(state.mode, .relative)
        // slide over or a small window: the app still asks for the lock, the system refuses it
        state.setLocked(false)
        XCTAssertEqual(state.mode, .absolute)
    }

    func testReleaseAndRecaptureMoveBetweenTheModes() {
        let state = StreamPointerState()
        state.setLocked(true)
        state.setCaptured(false)
        XCTAssertEqual(state.mode, .released)
        // the system unlocks once the app stops asking, and the pointer stays the ipad's
        state.setLocked(false)
        XCTAssertEqual(state.mode, .released)
        state.setCaptured(true)
        XCTAssertEqual(state.mode, .absolute)
        state.setLocked(true)
        XCTAssertEqual(state.mode, .relative)
    }

    func testExternalDisplayUsesRelativeMouseUntilReleased() {
        XCTAssertEqual(StreamPointerPolicy.mode(isCaptured: true, isLocked: false, externalDisplay: true), .relative)
        XCTAssertEqual(StreamPointerPolicy.mode(isCaptured: false, isLocked: false, externalDisplay: true), .released)

        let state = StreamPointerState()
        state.setExternalDisplay(true)
        XCTAssertEqual(state.mode, .relative)
        state.setCaptured(false)
        XCTAssertEqual(state.mode, .released)
        state.setCaptured(true)
        XCTAssertEqual(state.mode, .relative)
        state.setExternalDisplay(false)
        XCTAssertEqual(state.mode, .absolute)
    }
}
