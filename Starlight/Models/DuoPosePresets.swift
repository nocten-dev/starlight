import CoreGraphics
import Foundation

enum StreamDeckMode: String, Codable, CaseIterable, Identifiable, Equatable, Sendable {
    case none
    case gamepad
    case trackpad
    case stats
    case keyboard

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return "Video"
        case .gamepad: return "Gamepad"
        case .trackpad: return "Trackpad"
        case .stats: return "Stats"
        case .keyboard: return "Keyboard"
        }
    }

    var symbolName: String {
        switch self {
        case .none: return "tv"
        case .gamepad: return "gamecontroller"
        case .trackpad: return "rectangle.and.hand.point.up.left"
        case .stats: return "gauge.with.dots.needle.67percent"
        case .keyboard: return "keyboard"
        }
    }

    var switcherAccessibilityLabel: String {
        switch self {
        case .none: return "Deck: Video"
        case .gamepad: return "Deck: Gamepad"
        case .trackpad: return "Deck: Trackpad"
        case .stats: return "Deck: Stats"
        case .keyboard: return "Deck: Keyboard"
        }
    }
}

enum StreamDeckControl: Equatable, Sendable {
    case keyboard
    case trackpad
    case stats
}

enum StreamDeckPolicy {
    static func availableModes(for pose: StreamPose, hasHinge: Bool) -> [StreamDeckMode] {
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

    static func showsSwitcher(for pose: StreamPose, hasHinge: Bool) -> Bool {
        !availableModes(for: pose, hasHinge: hasHinge).isEmpty
    }

    static func defaultMode(for pose: StreamPose) -> StreamDeckMode {
        switch pose {
        case .upright, .laptop, .book:
            return .gamepad
        case .tent, .overlay:
            return .none
        }
    }

    static func mode(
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

    static func mode(
        keyboardShown: Bool,
        current: StreamDeckMode,
        defaultMode: StreamDeckMode = .gamepad
    ) -> StreamDeckMode {
        if keyboardShown { return .keyboard }
        return current == .keyboard ? defaultMode : current
    }

    static func keyboardWanted(for mode: StreamDeckMode) -> Bool {
        mode == .keyboard
    }
}

enum DuoPosePresetKey: String, Codable, CaseIterable, Hashable, Identifiable, Sendable {
    case book
    case laptop
    case upright
    case flat
    case tent
    case outerUpright
    case outerSideways

    var id: String { rawValue }

    static func resolve(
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

struct DuoPosePreset: Codable, Equatable, Sendable {
    var deckMode: StreamDeckMode?
    var touchMode: TouchInputMode?

    init(deckMode: StreamDeckMode? = nil, touchMode: TouchInputMode? = nil) {
        self.deckMode = deckMode
        self.touchMode = touchMode
    }
}

struct DuoPosePresets: Codable, Equatable, Sendable {
    var presets: [DuoPosePresetKey: DuoPosePreset]

    static let empty = DuoPosePresets(presets: [:])

    init(presets: [DuoPosePresetKey: DuoPosePreset] = [:]) {
        self.presets = presets
    }

    init(from decoder: Decoder) throws {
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

    func encode(to encoder: Encoder) throws {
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

    func preset(for key: DuoPosePresetKey) -> DuoPosePreset? {
        presets[key]
    }

    mutating func update(
        deckMode: StreamDeckMode? = nil,
        touchMode: TouchInputMode? = nil,
        for key: DuoPosePresetKey
    ) {
        var existing = presets[key] ?? DuoPosePreset()
        if let deckMode {
            existing.deckMode = deckMode
        }
        if let touchMode {
            existing.touchMode = touchMode
        }
        presets[key] = existing
    }
}

enum DuoPosePresetPolicy {
    static func resolvedDeckMode(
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

    static func resolvedTouchMode(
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
