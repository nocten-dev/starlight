import XCTest
@testable import Starlight

final class InputControllerTests: XCTestCase {
    func testOnScreenControlsAvoidsOccupiedPhysicalSlotsInMultiControllerMode() {
        let noPhysical = OnScreenControlsSlotResolver.resolve(physicalMask: 0, multiController: true)
        XCTAssertEqual(noPhysical.slot, 0)
        XCTAssertEqual(noPhysical.activeMask, 0b1)

        let onePhysical = OnScreenControlsSlotResolver.resolve(physicalMask: 0b1, multiController: true)
        XCTAssertEqual(onePhysical.slot, 1)
        XCTAssertEqual(onePhysical.activeMask, 0b11)

        let slot0And2 = OnScreenControlsSlotResolver.resolve(physicalMask: 0b101, multiController: true)
        XCTAssertEqual(slot0And2.slot, 1)
        XCTAssertEqual(slot0And2.activeMask, 0b111)
    }

    func testOnScreenControlsSharesSlot0InSingleControllerMode() {
        let single = OnScreenControlsSlotResolver.resolve(physicalMask: 0b1, multiController: false)
        XCTAssertEqual(single.slot, 0)
        XCTAssertEqual(single.activeMask, 0b1)
    }
}
