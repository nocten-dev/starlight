import Foundation
import GameController

/// buttons beyond the xbox layout that sunshine accepts: the four back paddles (xbox elite, dualsense
/// edge and similar) and the misc button (share on xbox, capture on switch pads). they travel in the
/// upper half of the button flags, which only a sunshine host reads, so there is no capability bit to
/// negotiate. what the host needs is to hear which of them this pad has, through the supported
/// buttons of the arrival event.
public enum ExtraControllerButton: CaseIterable, Hashable {
    case paddle1
    case paddle2
    case paddle3
    case paddle4
    case misc

    public var flag: Int32 {
        switch self {
        case .paddle1: return Int32(PADDLE1_FLAG)
        case .paddle2: return Int32(PADDLE2_FLAG)
        case .paddle3: return Int32(PADDLE3_FLAG)
        case .paddle4: return Int32(PADDLE4_FLAG)
        case .misc: return Int32(MISC_FLAG)
        }
    }

    /// the paddle numbering is the one sdl and moonlight-qt use: 1 upper right, 2 upper left, 3 lower
    /// right, 4 lower left. the xbox elite names its paddles in that order already, other pads
    /// report them as back buttons by position (0 is the one nearest the fingers).
    public var inputNames: [String] {
        switch self {
        case .paddle1: return [GCInputXboxPaddleOne, Self.backRight(0)]
        case .paddle2: return [GCInputXboxPaddleTwo, Self.backLeft(0)]
        case .paddle3: return [GCInputXboxPaddleThree, Self.backRight(1)]
        case .paddle4: return [GCInputXboxPaddleFour, Self.backLeft(1)]
        case .misc: return [GCInputButtonShare]
        }
    }

    private static func backLeft(_ position: Int) -> String {
        __GCInputBackLeftButton(position).rawValue
    }

    private static func backRight(_ position: Int) -> String {
        __GCInputBackRightButton(position).rawValue
    }

    public static func flags(pressed: Set<ExtraControllerButton>) -> Int32 {
        pressed.reduce(0) { $0 | $1.flag }
    }

    public static func supportedFlags(present: Set<ExtraControllerButton>) -> UInt32 {
        UInt32(bitPattern: flags(pressed: present))
    }

    /// every physical button of the pad that stands for this one (a pad can expose a paddle under both names).
    public static func inputs(of profile: GCPhysicalInputProfile) -> [ExtraControllerButton: [GCControllerButtonInput]] {
        var found: [ExtraControllerButton: [GCControllerButtonInput]] = [:]
        for button in allCases {
            let inputs = button.inputNames.compactMap { profile.buttons[$0] }
            if !inputs.isEmpty { found[button] = inputs }
        }
        return found
    }

    public static func pressed(in inputs: [ExtraControllerButton: [GCControllerButtonInput]]) -> Set<ExtraControllerButton> {
        Set(inputs.compactMap { $0.value.contains(where: \.isPressed) ? $0.key : nil })
    }
}
