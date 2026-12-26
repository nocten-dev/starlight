import XCTest
@testable import Starlight

final class DualSenseTriggerEffectTests: XCTestCase {
    private func packed(_ levels: [Int]) -> [UInt8] {
        var zones: UInt16 = 0
        var strengths: UInt32 = 0
        for (i, level) in levels.enumerated() where level > 0 {
            zones |= 1 << UInt16(i)
            strengths |= UInt32((level - 1) & 0x07) << UInt32(3 * i)
        }
        return [
            UInt8(zones & 0xFF), UInt8(zones >> 8),
            UInt8(strengths & 0xFF), UInt8((strengths >> 8) & 0xFF),
            UInt8((strengths >> 16) & 0xFF), UInt8((strengths >> 24) & 0xFF),
            0, 0, 0, 0
        ]
    }

    func testOffModeAndUnknownModesDecodeToOff() {
        let empty = [UInt8](repeating: 0, count: 10)
        XCTAssertEqual(DualSenseTriggerEffect.decode(type: 0x05, payload: empty), .off)
        XCTAssertEqual(DualSenseTriggerEffect.decode(type: 0x00, payload: empty), .off)
        // bow, galloping, machine and the old simple and limited variants have no GameController mode
        for type: UInt8 in [0x22, 0x23, 0x27, 0x01, 0x02, 0x06, 0x11, 0x12, 0xFC] {
            XCTAssertEqual(DualSenseTriggerEffect.decode(type: type, payload: packed([8, 8, 8, 8, 8, 8, 8, 8, 8, 8])), .off, "type \(type)")
        }
    }

    func testAShortPayloadNeverDecodesToAnEffect() {
        XCTAssertEqual(DualSenseTriggerEffect.decode(type: 0x21, payload: [0xFF, 0x03, 0xFF]), .off)
        XCTAssertEqual(DualSenseTriggerEffect.decode(type: 0x21, payload: []), .off)
    }

    func testFeedbackAcrossAllZonesAtFullStrength() {
        let bytes: [UInt8] = [0xFF, 0x03, 0xFF, 0xFF, 0xFF, 0x3F, 0, 0, 0, 0]
        XCTAssertEqual(
            DualSenseTriggerEffect.decode(type: 0x21, payload: bytes),
            .feedback(strengths: [Float](repeating: 1, count: 10))
        )
    }

    func testFeedbackFromAStartZoneLeavesTheEarlierZonesAtZero() {
        let levels = [0, 0, 0, 0, 0, 4, 4, 4, 4, 4]
        guard case .feedback(let strengths) = DualSenseTriggerEffect.decode(type: 0x21, payload: packed(levels)) else {
            return XCTFail("expected feedback")
        }
        XCTAssertEqual(strengths, [0, 0, 0, 0, 0, 0.5, 0.5, 0.5, 0.5, 0.5])
    }

    func testFeedbackKeepsADifferentStrengthPerZone() {
        let levels = [1, 2, 3, 4, 5, 6, 7, 8, 1, 2]
        guard case .feedback(let strengths) = DualSenseTriggerEffect.decode(type: 0x21, payload: packed(levels)) else {
            return XCTFail("expected feedback")
        }
        XCTAssertEqual(strengths, levels.map { Float($0) / 8 })
    }

    func testFeedbackWithNoActiveZoneIsOff() {
        XCTAssertEqual(DualSenseTriggerEffect.decode(type: 0x21, payload: [UInt8](repeating: 0, count: 10)), .off)
    }

    func testWeaponReadsTheStartAndEndZoneFromTheBitmask() {
        // start zone 2, end zone 6, strength 5: bits 2 and 6 are 0x44, strength is stored as 5 - 1
        let bytes: [UInt8] = [0x44, 0x00, 0x04, 0, 0, 0, 0, 0, 0, 0]
        guard case .weapon(let start, let end, let strength) = DualSenseTriggerEffect.decode(type: 0x25, payload: bytes) else {
            return XCTFail("expected weapon")
        }
        XCTAssertEqual(start, 2.0 / 9, accuracy: 0.0001)
        XCTAssertEqual(end, 6.0 / 9, accuracy: 0.0001)
        XCTAssertEqual(strength, 5.0 / 8, accuracy: 0.0001)
    }

    func testWeaponNeedsTwoDifferentZones() {
        XCTAssertEqual(DualSenseTriggerEffect.decode(type: 0x25, payload: [0x04, 0x00, 0x04, 0, 0, 0, 0, 0, 0, 0]), .off)
        XCTAssertEqual(DualSenseTriggerEffect.decode(type: 0x25, payload: [0x00, 0x00, 0x04, 0, 0, 0, 0, 0, 0, 0]), .off)
    }

    func testWeaponEndZoneOnTheHighByteIsFound() {
        // zones 2 and 8: 0x0104
        let bytes: [UInt8] = [0x04, 0x01, 0x07, 0, 0, 0, 0, 0, 0, 0]
        guard case .weapon(let start, let end, let strength) = DualSenseTriggerEffect.decode(type: 0x25, payload: bytes) else {
            return XCTFail("expected weapon")
        }
        XCTAssertEqual(start, 2.0 / 9, accuracy: 0.0001)
        XCTAssertEqual(end, 8.0 / 9, accuracy: 0.0001)
        XCTAssertEqual(strength, 1.0, accuracy: 0.0001)
    }

    func testVibrationCarriesAmplitudePerZoneAndFrequency() {
        var bytes = packed([0, 0, 0, 6, 6, 6, 6, 6, 6, 6])
        bytes[8] = 51
        guard case .vibration(let amplitudes, let frequency) = DualSenseTriggerEffect.decode(type: 0x26, payload: bytes) else {
            return XCTFail("expected vibration")
        }
        XCTAssertEqual(amplitudes, [0, 0, 0, 0.75, 0.75, 0.75, 0.75, 0.75, 0.75, 0.75])
        XCTAssertEqual(frequency, 0.2, accuracy: 0.0001)
    }

    func testVibrationWithoutFrequencyOrAmplitudeIsOff() {
        var noFrequency = packed([8, 8, 8, 8, 8, 8, 8, 8, 8, 8])
        noFrequency[8] = 0
        XCTAssertEqual(DualSenseTriggerEffect.decode(type: 0x26, payload: noFrequency), .off)

        var noAmplitude = packed([0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
        noAmplitude[8] = 100
        XCTAssertEqual(DualSenseTriggerEffect.decode(type: 0x26, payload: noAmplitude), .off)
    }

    func testEventFlagsPickWhichTriggersChange() {
        XCTAssertEqual(DualSenseTriggerEffect.Update(eventFlags: UInt8(DS_EFFECT_RIGHT_TRIGGER)), .init(eventFlags: 0x04))
        let right = DualSenseTriggerEffect.Update(eventFlags: UInt8(DS_EFFECT_RIGHT_TRIGGER))
        XCTAssertFalse(right.left)
        XCTAssertTrue(right.right)
        let left = DualSenseTriggerEffect.Update(eventFlags: UInt8(DS_EFFECT_LEFT_TRIGGER))
        XCTAssertTrue(left.left)
        XCTAssertFalse(left.right)
        let both = DualSenseTriggerEffect.Update(eventFlags: UInt8(DS_EFFECT_LEFT_TRIGGER | DS_EFFECT_RIGHT_TRIGGER))
        XCTAssertTrue(both.left && both.right)
        let none = DualSenseTriggerEffect.Update(eventFlags: 0)
        XCTAssertFalse(none.left || none.right)
    }
}
