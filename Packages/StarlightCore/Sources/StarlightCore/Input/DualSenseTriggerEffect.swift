import Foundation
import GameController

/// One adaptive trigger effect, decoded from the raw dualsense trigger bytes the host sends through
/// `ConnListenerSetAdaptiveTriggers`. the host forwards the effect block of the dualsense output
/// report as is: a mode byte plus `DS_EFFECT_PAYLOAD_SIZE` (10) parameter bytes per trigger.
///
/// positions are the ten trigger zones scaled to 0...1 (zone / 9), strengths and amplitudes are the
/// eight levels scaled to 0...1 (level / 8), frequency is a byte scaled to 0...1 (value / 255). that
/// is the same scale GameController itself uses when it turns a `setMode...` call into these bytes,
/// so decoding is the inverse of what the api encodes.
///
/// layout per mode (payload only, the mode byte is passed separately):
/// - feedback 0x21: [0,1] zone bitmask (bit i = zone i active), [2...5] 3 bits of strength-1 per zone
/// - weapon 0x25: [0,1] bitmask with the start and the end zone set, [2] strength-1
/// - vibration 0x26: like feedback for the amplitude per zone, [8] frequency
public enum DualSenseTriggerEffect: Equatable {
    case off
    case feedback(strengths: [Float])
    case weapon(start: Float, end: Float, strength: Float)
    case vibration(amplitudes: [Float], frequency: Float)

    public static let zoneCount = 10
    private static let positionScale: Float = 9
    private static let strengthScale: Float = 8

    private static let modeOff: UInt8 = 0x05
    private static let modeFeedback: UInt8 = 0x21
    private static let modeWeapon: UInt8 = 0x25
    private static let modeVibration: UInt8 = 0x26

    /// modes without a GameController equivalent (the old simple and limited variants, bow,
    /// galloping, machine) and malformed blocks decode to `.off`, so a stale effect never lingers.
    public static func decode(type: UInt8, payload: [UInt8]) -> DualSenseTriggerEffect {
        guard payload.count >= 9 else { return .off }
        let zones = UInt16(payload[0]) | UInt16(payload[1]) << 8

        switch type {
        case modeFeedback:
            let strengths = perZoneLevels(zones: zones, payload: payload)
            return strengths.contains { $0 > 0 } ? .feedback(strengths: strengths.map { $0 / strengthScale }) : .off

        case modeWeapon:
            let active = (0..<zoneCount).filter { zones & (1 << UInt16($0)) != 0 }
            guard let first = active.first, let last = active.last, first != last else { return .off }
            let level = Float((payload[2] & 0x07) + 1)
            return .weapon(start: Float(first) / positionScale, end: Float(last) / positionScale, strength: level / strengthScale)

        case modeVibration:
            let amplitudes = perZoneLevels(zones: zones, payload: payload)
            let frequency = payload[8]
            guard frequency > 0, amplitudes.contains(where: { $0 > 0 }) else { return .off }
            return .vibration(amplitudes: amplitudes.map { $0 / strengthScale }, frequency: Float(frequency) / 255)

        default:
            return .off
        }
    }

    /// strength levels 1...8 for the active zones and 0 for the others.
    private static func perZoneLevels(zones: UInt16, payload: [UInt8]) -> [Float] {
        let packed = UInt32(payload[2]) | UInt32(payload[3]) << 8 | UInt32(payload[4]) << 16 | UInt32(payload[5]) << 24
        return (0..<zoneCount).map { zone in
            guard zones & (1 << UInt16(zone)) != 0 else { return 0 }
            return Float((packed >> UInt32(3 * zone)) & 0x07) + 1
        }
    }

    /// which triggers a host update touches, from the `eventFlags` byte.
    public struct Update: Equatable {
        public var left: Bool
        public var right: Bool

        public init(eventFlags: UInt8) {
            left = eventFlags & UInt8(DS_EFFECT_LEFT_TRIGGER) != 0
            right = eventFlags & UInt8(DS_EFFECT_RIGHT_TRIGGER) != 0
        }
    }

    public func apply(to trigger: GCDualSenseAdaptiveTrigger) {
        switch self {
        case .off:
            trigger.setModeOff()
        case .feedback(let strengths):
            trigger.setModeFeedback(resistiveStrengths: .init(values: Self.tuple(strengths)))
        case .weapon(let start, let end, let strength):
            trigger.setModeWeaponWithStartPosition(start, endPosition: end, resistiveStrength: strength)
        case .vibration(let amplitudes, let frequency):
            trigger.setModeVibration(amplitudes: .init(values: Self.tuple(amplitudes)), frequency: frequency)
        }
    }

    private static func tuple(_ v: [Float]) -> (Float, Float, Float, Float, Float, Float, Float, Float, Float, Float) {
        (v[0], v[1], v[2], v[3], v[4], v[5], v[6], v[7], v[8], v[9])
    }
}
