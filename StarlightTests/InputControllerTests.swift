import GameController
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

    func testSingleControllerModeKeepsSlot0ActiveUntilLastControllerDetaches() {
        var table = ControllerSlotTable<String>()
        let first = table.attach("padA", multiController: false)
        let second = table.attach("padB", multiController: false)

        XCTAssertEqual(first?.slot, 0)
        XCTAssertEqual(second?.slot, 0)
        XCTAssertEqual(table.activeMask, 0b1)
        XCTAssertEqual(table.connectedCount, 2)

        let detachFirst = table.detach("padA")
        XCTAssertEqual(detachFirst?.slot, 0)
        XCTAssertEqual(detachFirst?.slotEmptied, false)
        XCTAssertEqual(detachFirst?.newPrimary, "padB")
        XCTAssertEqual(table.activeMask, 0b1)
        XCTAssertEqual(table.connectedCount, 1)

        let detachSecond = table.detach("padB")
        XCTAssertEqual(detachSecond?.slot, 0)
        XCTAssertEqual(detachSecond?.slotEmptied, true)
        XCTAssertNil(detachSecond?.newPrimary)
        XCTAssertEqual(table.activeMask, 0)
        XCTAssertEqual(table.connectedCount, 0)
    }

    func testHardwareKeyboardMapsNumpadFunctionAndSystemKeys() {
        XCTAssertEqual(HardwareKeyboardMouseInput.win32VirtualKey(for: .keypad0)?.0, 0x60)
        XCTAssertEqual(HardwareKeyboardMouseInput.win32VirtualKey(for: .keypadEnter)?.0, 0x0D)
        XCTAssertEqual(HardwareKeyboardMouseInput.win32VirtualKey(for: .keypadEnter)?.1, true)
        XCTAssertEqual(HardwareKeyboardMouseInput.win32VirtualKey(for: .F13)?.0, 0x7C)
        XCTAssertEqual(HardwareKeyboardMouseInput.win32VirtualKey(for: .F20)?.0, 0x83)
        XCTAssertEqual(HardwareKeyboardMouseInput.win32VirtualKey(for: .printScreen)?.0, 0x2C)
        XCTAssertEqual(HardwareKeyboardMouseInput.win32VirtualKey(for: .scrollLock)?.0, 0x91)
        XCTAssertEqual(HardwareKeyboardMouseInput.win32VirtualKey(for: .pause)?.0, 0x13)
    }

    func testHardwareKeyboardMapsISOKeysAsNormalizedPositionalVKs() {
        XCTAssertEqual(
            HardwareKeyboardMouseInput.mappedKey(for: .nonUSBackslash),
            MappedHardwareKey(vk: 0xE2, isExtended: false, flags: 0)
        )
        XCTAssertEqual(
            HardwareKeyboardMouseInput.mappedKey(for: .nonUSPound),
            MappedHardwareKey(vk: 0xDC, isExtended: false, flags: 0)
        )
        XCTAssertEqual(
            HardwareKeyboardMouseInput.mappedKey(for: .backslash),
            MappedHardwareKey(vk: 0xDC, isExtended: false, flags: 0)
        )
        XCTAssertEqual(
            HardwareKeyboardMouseInput.mappedKey(for: .quote),
            MappedHardwareKey(vk: 0xDE, isExtended: false, flags: 0)
        )
    }

    func testHardwareKeyboardMapsJISAndIMEKeysWithNonNormalizedOnlyForExtraJISKeys() {
        let nonNormalized = CChar(SS_KBE_FLAG_NON_NORMALIZED)
        XCTAssertEqual(
            HardwareKeyboardMouseInput.mappedKey(for: .international1),
            MappedHardwareKey(vk: 0xE2, isExtended: false, flags: nonNormalized)
        )
        XCTAssertEqual(
            HardwareKeyboardMouseInput.mappedKey(for: .international3),
            MappedHardwareKey(vk: 0xDC, isExtended: false, flags: nonNormalized)
        )
        XCTAssertEqual(
            HardwareKeyboardMouseInput.mappedKey(for: .international2),
            MappedHardwareKey(vk: 0xF2, isExtended: false, flags: 0)
        )
        XCTAssertEqual(
            HardwareKeyboardMouseInput.mappedKey(for: .international4),
            MappedHardwareKey(vk: 0x1C, isExtended: false, flags: 0)
        )
        XCTAssertEqual(
            HardwareKeyboardMouseInput.mappedKey(for: .international5),
            MappedHardwareKey(vk: 0x1D, isExtended: false, flags: 0)
        )
        XCTAssertEqual(
            HardwareKeyboardMouseInput.mappedKey(for: .LANG1),
            MappedHardwareKey(vk: 0x1C, isExtended: false, flags: 0)
        )
        XCTAssertEqual(
            HardwareKeyboardMouseInput.mappedKey(for: .LANG2),
            MappedHardwareKey(vk: 0x1D, isExtended: false, flags: 0)
        )
    }
}
