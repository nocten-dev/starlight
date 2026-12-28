import CoreGraphics
import Foundation

public enum StreamDeckMode: String, Codable, CaseIterable, Identifiable, Equatable, Sendable {
    case none
    case gamepad
    case trackpad
    case stats
    case keyboard

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .none: return "Video"
        case .gamepad: return "Gamepad"
        case .trackpad: return "Trackpad"
        case .stats: return "Stats"
        case .keyboard: return "Keyboard"
        }
    }

    public var symbolName: String {
        switch self {
        case .none: return "tv"
        case .gamepad: return "gamecontroller"
        case .trackpad: return "rectangle.and.hand.point.up.left"
        case .stats: return "gauge.with.dots.needle.67percent"
        case .keyboard: return "keyboard"
        }
    }

    public var switcherAccessibilityLabel: String {
        switch self {
        case .none: return "Deck: Video"
        case .gamepad: return "Deck: Gamepad"
        case .trackpad: return "Deck: Trackpad"
        case .stats: return "Deck: Stats"
        case .keyboard: return "Deck: Keyboard"
        }
    }
}

public enum StreamDeckControl: Equatable, Sendable {
    case keyboard
    case trackpad
    case stats
}

public enum StreamDeckPolicy {
    public static func availableModes(for pose: StreamPose, hasHinge: Bool) -> [StreamDeckMode] {
        guard hasHinge else { return [] }
        switch pose {
        case .upright, .laptop, .book:
            return [.gamepad, .trackpad, .stats, .keyboard]
        case .tent:
            return [.none, .stats, .keyboard]
        case .overlay:
            return []
        }
    }

    public static func showsSwitcher(for pose: StreamPose, hasHinge: Bool) -> Bool {
        !availableModes(for: pose, hasHinge: hasHinge).isEmpty
    }

    public static func defaultMode(for pose: StreamPose) -> StreamDeckMode {
        switch pose {
        case .upright, .laptop, .book:
            return .gamepad
        case .tent, .overlay:
            return .none
        }
    }

    public static func mode(
        afterTapping control: StreamDeckControl,
        current: StreamDeckMode,
        defaultMode: StreamDeckMode = .gamepad
    ) -> StreamDeckMode {
        switch (control, current) {
        case (.keyboard, .keyboard), (.trackpad, .trackpad), (.stats, .stats):
            return defaultMode
        case (.keyboard, _):
            return .keyboard
        case (.trackpad, _):
            return .trackpad
        case (.stats, _):
            return .stats
        }
    }

    public static func mode(
        keyboardShown: Bool,
        current: StreamDeckMode,
        defaultMode: StreamDeckMode = .gamepad
    ) -> StreamDeckMode {
        if keyboardShown { return .keyboard }
        return current == .keyboard ? defaultMode : current
    }

    public static func keyboardWanted(for mode: StreamDeckMode) -> Bool {
        mode == .keyboard
    }
}

public enum DuoPosePresetKey: String, Codable, CaseIterable, Hashable, Identifiable, Sendable {
    case book
    case laptop
    case upright
    case flat
    case tent
    case outerUpright
    case outerSideways

    public var id: String { rawValue }

    public static func resolve(
        pose: StreamPose,
        screen: StreamScreen?,
        hasHinge: Bool,
        size: CGSize
    ) -> DuoPosePresetKey? {
        guard hasHinge else { return nil }
        switch pose {
        case .book:
            return .book
        case .laptop:
            return .laptop
        case .upright:
            return .upright
        case .tent:
            return .tent
        case .overlay:
            if screen == .outer {
                return size.height >= size.width ? .outerUpright : .outerSideways
            }
            return .flat
        }
    }
}

public struct DuoPosePreset: Codable, Equatable, Sendable {
    public var deckMode: StreamDeckMode?
    public var touchMode: TouchInputMode?
    public var wholeScreen: Bool?

    public init(deckMode: StreamDeckMode? = nil, touchMode: TouchInputMode? = nil, wholeScreen: Bool? = nil) {
        self.deckMode = deckMode
        self.touchMode = touchMode
        self.wholeScreen = wholeScreen
    }
}

public struct DuoPosePresets: Codable, Equatable, Sendable {
    public var presets: [DuoPosePresetKey: DuoPosePreset]

    public static let empty = DuoPosePresets(presets: [:])

    public init(presets: [DuoPosePresetKey: DuoPosePreset] = [:]) {
        self.presets = presets
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let raw = try c.decodeIfPresent([String: DuoPosePreset].self, forKey: .presets) ?? [:]
        var decoded: [DuoPosePresetKey: DuoPosePreset] = [:]
        for (key, value) in raw {
            if let poseKey = DuoPosePresetKey(rawValue: key) {
                decoded[poseKey] = value
            }
        }
        presets = decoded
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        var raw: [String: DuoPosePreset] = [:]
        for (key, value) in presets {
            raw[key.rawValue] = value
        }
        try c.encode(raw, forKey: .presets)
    }

    private enum CodingKeys: String, CodingKey {
        case presets
    }

    public func preset(for key: DuoPosePresetKey) -> DuoPosePreset? {
        presets[key]
    }

    public mutating func update(
        deckMode: StreamDeckMode? = nil,
        touchMode: TouchInputMode? = nil,
        wholeScreen: Bool? = nil,
        for key: DuoPosePresetKey
    ) {
        var existing = presets[key] ?? DuoPosePreset()
        if let deckMode {
            existing.deckMode = deckMode
        }
        if let touchMode {
            existing.touchMode = touchMode
        }
        if let wholeScreen {
            existing.wholeScreen = wholeScreen
        }
        presets[key] = existing
    }
}

public enum DuoPosePresetPolicy {
    public static func resolvedDeckMode(
        for key: DuoPosePresetKey?,
        pose: StreamPose,
        hasHinge: Bool,
        presets: DuoPosePresets
    ) -> StreamDeckMode {
        let fallback = StreamDeckPolicy.defaultMode(for: pose)
        guard let key, let saved = presets.preset(for: key)?.deckMode else {
            return fallback
        }
        let allowed = StreamDeckPolicy.availableModes(for: pose, hasHinge: hasHinge)
        return allowed.contains(saved) ? saved : fallback
    }

    // only the poses that split the screen between picture and controls have a whole screen option
    public static func offersWholeScreen(_ key: DuoPosePresetKey?) -> Bool {
        switch key {
        case .upright, .laptop, .book: return true
        case .flat, .tent, .outerUpright, .outerSideways, nil: return false
        }
    }

    public static func wholeScreen(for key: DuoPosePresetKey?, presets: DuoPosePresets) -> Bool {
        guard offersWholeScreen(key), let key else { return false }
        return presets.preset(for: key)?.wholeScreen ?? false
    }

    public static func resolvedTouchMode(
        for key: DuoPosePresetKey?,
        fallback: TouchInputMode,
        presets: DuoPosePresets
    ) -> TouchInputMode {
        guard let key, let saved = presets.preset(for: key)?.touchMode else {
            return fallback
        }
        return saved
    }
}
