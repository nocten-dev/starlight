import Foundation

public enum ReleaseChordKey: CaseIterable, Sendable {
    case control
    case option
    case shift
}

/// Ctrl+Option+Shift, as on the mac, hands the keyboard and pointer back to the ipad and takes them again.
public struct StreamKeyboardCapture: Equatable, Sendable {
    public enum Action: Equatable, Sendable {
        case forward
        case drop
        case release
        case recapture
    }

    public private(set) var isCaptured = true
    private var chordKeysDown: Set<ReleaseChordKey> = []
    private var chordSpent = false

    public init() {}

    /// `chord` is nil for any key that is not part of the combo.
    public mutating func key(chord: ReleaseChordKey?, pressed: Bool) -> Action {
        guard let chord else { return isCaptured ? .forward : .drop }
        if pressed {
            chordKeysDown.insert(chord)
        } else {
            chordKeysDown.remove(chord)
            chordSpent = false
        }
        let complete = chordKeysDown.count == ReleaseChordKey.allCases.count
        if pressed, complete, !chordSpent {
            chordSpent = true
            isCaptured.toggle()
            return isCaptured ? .recapture : .release
        }
        return isCaptured ? .forward : .drop
    }

    public mutating func setCaptured(_ value: Bool) -> Action? {
        guard isCaptured != value else { return nil }
        isCaptured = value
        chordKeysDown.removeAll()
        chordSpent = false
        return value ? .recapture : .release
    }

    public mutating func reset() {
        self = StreamKeyboardCapture()
    }
}
