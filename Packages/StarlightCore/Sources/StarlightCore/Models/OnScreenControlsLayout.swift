import CoreGraphics
import Foundation

public enum OnScreenControlID: String, Codable, CaseIterable, Hashable, Identifiable, Sendable {
    case l2
    case l1
    case r1
    case r2
    case dpadUp
    case dpadDown
    case dpadLeft
    case dpadRight
    case buttonY
    case buttonX
    case buttonB
    case buttonA
    case select
    case home
    case start
    case leftStick
    case l3
    case r3
    case rightStick

    public var id: String { rawValue }

    public var isFullOnly: Bool {
        switch self {
        case .l2, .l1, .r1, .r2, .home, .leftStick, .l3, .r3, .rightStick:
            return true
        case .dpadUp, .dpadDown, .dpadLeft, .dpadRight,
             .buttonY, .buttonX, .buttonB, .buttonA,
             .select, .start:
            return false
        }
    }

    public var isThumbstick: Bool {
        self == .leftStick || self == .rightStick
    }

    public var baseSize: CGSize {
        if isThumbstick {
            return CGSize(width: 88, height: 88)
        }
        return CGSize(width: OnScreenControlsMetrics.buttonSize, height: OnScreenControlsMetrics.buttonSize)
    }

    public var accessibilityLabel: String {
        switch self {
        case .l2: return "L2"
        case .l1: return "L1"
        case .r1: return "R1"
        case .r2: return "R2"
        case .dpadUp: return "Up"
        case .dpadDown: return "Down"
        case .dpadLeft: return "Left"
        case .dpadRight: return "Right"
        case .buttonY: return "Y"
        case .buttonX: return "X"
        case .buttonB: return "B"
        case .buttonA: return "A"
        case .select: return "Select"
        case .home: return "Home"
        case .start: return "Start"
        case .leftStick, .rightStick: return "Thumbstick"
        case .l3: return "L3"
        case .r3: return "R3"
        }
    }

    public var displayName: String {
        switch self {
        case .dpadUp: return "D-Pad Up"
        case .dpadDown: return "D-Pad Down"
        case .dpadLeft: return "D-Pad Left"
        case .dpadRight: return "D-Pad Right"
        case .leftStick: return "Left Stick"
        case .rightStick: return "Right Stick"
        default: return accessibilityLabel
        }
    }

    public var symbolName: String? {
        switch self {
        case .dpadUp: return "chevron.up"
        case .dpadDown: return "chevron.down"
        case .dpadLeft: return "chevron.left"
        case .dpadRight: return "chevron.right"
        case .select: return "rectangle.on.rectangle"
        case .home: return "house"
        case .start: return "line.3.horizontal"
        default: return nil
        }
    }

    public static func controls(for level: OnScreenControlsLevel) -> [OnScreenControlID] {
        let isFull = level == .full || level == .auto
        return isFull ? allCases : allCases.filter { !$0.isFullOnly }
    }
}

public enum OnScreenControlLayoutShape: String, Codable, CaseIterable, Hashable, Identifiable, Sendable {
    case iPhonePortrait
    case iPhoneLandscape
    case iPad
    case duoOuter
    case duoFlat
    case duoUpright
    case duoLaptop
    case duoBook

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .iPhonePortrait: return "iPhone Portrait"
        case .iPhoneLandscape: return "iPhone Landscape"
        case .iPad: return "iPad"
        case .duoOuter: return "Duo Outer"
        case .duoFlat: return "Duo Flat"
        case .duoUpright: return "Duo Upright"
        case .duoLaptop: return "Duo Laptop"
        case .duoBook: return "Duo Book"
        }
    }

    public static func resolve(
        pose: StreamPose,
        screen: StreamScreen?,
        isPad: Bool,
        hasHinge: Bool,
        size: CGSize
    ) -> OnScreenControlLayoutShape {
        if hasHinge {
            switch pose {
            case .upright: return .duoUpright
            case .laptop: return .duoLaptop
            case .book: return .duoBook
            case .overlay, .tent:
                return screen == .outer ? .duoOuter : .duoFlat
            }
        }
        if isPad {
            return .iPad
        }
        return size.height > size.width ? .iPhonePortrait : .iPhoneLandscape
    }

    public static func editableShapes(isPad: Bool, hasHinge: Bool) -> [OnScreenControlLayoutShape] {
        if hasHinge {
            return [.duoOuter, .duoFlat, .duoUpright, .duoLaptop, .duoBook]
        }
        if isPad {
            return [.iPad]
        }
        return [.iPhoneLandscape, .iPhonePortrait]
    }
}

public struct OnScreenControlPlacement: Codable, Equatable, Sendable {
    public static let minScale: Double = 0.5
    public static let maxScale: Double = 1.8

    public var id: OnScreenControlID
    public var x: Double
    public var y: Double
    public var scale: Double
    public var isHidden: Bool

    public init(
        id: OnScreenControlID,
        x: Double,
        y: Double,
        scale: Double = 1.0,
        isHidden: Bool = false
    ) {
        self.id = id
        self.x = Self.clampUnit(x)
        self.y = Self.clampUnit(y)
        self.scale = Self.clampScale(scale)
        self.isHidden = isHidden
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(OnScreenControlID.self, forKey: .id)
        x = Self.clampUnit(try c.decode(Double.self, forKey: .x))
        y = Self.clampUnit(try c.decode(Double.self, forKey: .y))
        scale = Self.clampScale(try c.decodeIfPresent(Double.self, forKey: .scale) ?? 1.0)
        isHidden = try c.decodeIfPresent(Bool.self, forKey: .isHidden) ?? false
    }

    public mutating func clamp() {
        x = Self.clampUnit(x)
        y = Self.clampUnit(y)
        scale = Self.clampScale(scale)
    }

    public static func clampUnit(_ value: Double) -> Double {
        guard value.isFinite else { return 0.5 }
        return min(max(value, 0), 1)
    }

    public static func clampScale(_ value: Double) -> Double {
        guard value.isFinite else { return 1.0 }
        return min(max(value, minScale), maxScale)
    }
}

public struct OnScreenControlsLayout: Codable, Equatable, Sendable {
    public var placements: [OnScreenControlID: OnScreenControlPlacement]

    public init(placements: [OnScreenControlID: OnScreenControlPlacement] = [:]) {
        self.placements = placements
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let raw = try c.decodeIfPresent([String: OnScreenControlPlacement].self, forKey: .placements) ?? [:]
        var decoded: [OnScreenControlID: OnScreenControlPlacement] = [:]
        for (key, var value) in raw {
            if let id = OnScreenControlID(rawValue: key) {
                value.id = id
                value.clamp()
                decoded[id] = value
            }
        }
        placements = decoded
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        var raw: [String: OnScreenControlPlacement] = [:]
        for (id, placement) in placements {
            var clamped = placement
            clamped.clamp()
            raw[id.rawValue] = clamped
        }
        try c.encode(raw, forKey: .placements)
    }

    private enum CodingKeys: String, CodingKey {
        case placements
    }

    public mutating func clamp() {
        for key in placements.keys {
            placements[key]?.clamp()
        }
    }
}

public struct OnScreenControlsConfiguration: Codable, Equatable, Sendable {
    public static let minOpacity: Double = 0.2
    public static let maxOpacity: Double = 1.0
    public static let defaultOpacity: Double = 1.0

    public var opacity: Double
    public var layouts: [OnScreenControlLayoutShape: OnScreenControlsLayout]

    public static let `default` = OnScreenControlsConfiguration(opacity: defaultOpacity, layouts: [:])

    public init(
        opacity: Double = defaultOpacity,
        layouts: [OnScreenControlLayoutShape: OnScreenControlsLayout] = [:]
    ) {
        self.opacity = Self.clampOpacity(opacity)
        self.layouts = layouts
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        opacity = Self.clampOpacity(try c.decodeIfPresent(Double.self, forKey: .opacity) ?? Self.defaultOpacity)
        let raw = try c.decodeIfPresent([String: OnScreenControlsLayout].self, forKey: .layouts) ?? [:]
        var decoded: [OnScreenControlLayoutShape: OnScreenControlsLayout] = [:]
        for (key, var value) in raw {
            if let shape = OnScreenControlLayoutShape(rawValue: key) {
                value.clamp()
                decoded[shape] = value
            }
        }
        layouts = decoded
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(Self.clampOpacity(opacity), forKey: .opacity)
        var raw: [String: OnScreenControlsLayout] = [:]
        for (shape, layout) in layouts {
            var clamped = layout
            clamped.clamp()
            raw[shape.rawValue] = clamped
        }
        try c.encode(raw, forKey: .layouts)
    }

    private enum CodingKeys: String, CodingKey {
        case opacity
        case layouts
    }

    public mutating func clamp() {
        opacity = Self.clampOpacity(opacity)
        for key in layouts.keys {
            layouts[key]?.clamp()
        }
    }

    public func layout(for shape: OnScreenControlLayoutShape) -> OnScreenControlsLayout? {
        layouts[shape]
    }

    public mutating func setLayout(_ layout: OnScreenControlsLayout, for shape: OnScreenControlLayoutShape) {
        var clamped = layout
        clamped.clamp()
        layouts[shape] = clamped
    }

    public mutating func resetLayout(for shape: OnScreenControlLayoutShape) {
        layouts.removeValue(forKey: shape)
    }

    public static func clampOpacity(_ value: Double) -> Double {
        guard value.isFinite else { return defaultOpacity }
        return min(max(value, minOpacity), maxOpacity)
    }
}

public struct OnScreenControlSnapResult: Equatable, Sendable {
    public var center: CGPoint
    public var snappedVerticalGuide: CGFloat?
    public var snappedHorizontalGuide: CGFloat?

    public init(
        center: CGPoint,
        snappedVerticalGuide: CGFloat? = nil,
        snappedHorizontalGuide: CGFloat? = nil
    ) {
        self.center = center
        self.snappedVerticalGuide = snappedVerticalGuide
        self.snappedHorizontalGuide = snappedHorizontalGuide
    }
}

public enum OnScreenControlsLayoutGeometry {
    public static let gridStep: CGFloat = 16
    public static let gridSnapThreshold: CGFloat = 6
    public static let edgeSnapThreshold: CGFloat = 10

    public static func safeBounds(
        in containerSize: CGSize,
        insets: (top: CGFloat, leading: CGFloat, bottom: CGFloat, trailing: CGFloat)
    ) -> CGRect {
        let minX = max(0, insets.leading)
        let minY = max(0, insets.top)
        let width = max(0, containerSize.width - minX - max(0, insets.trailing))
        let height = max(0, containerSize.height - minY - max(0, insets.bottom))
        return CGRect(x: minX, y: minY, width: width, height: height)
    }

    public static func clamp(
        center: CGPoint,
        controlSize: CGSize,
        safeBounds: CGRect,
        avoidRects: [CGRect] = []
    ) -> CGPoint {
        let halfW = controlSize.width / 2
        let halfH = controlSize.height / 2

        func clampToSafe(_ p: CGPoint) -> CGPoint {
            let minX = safeBounds.minX + halfW
            let maxX = safeBounds.maxX - halfW
            let minY = safeBounds.minY + halfH
            let maxY = safeBounds.maxY - halfH
            let x = minX <= maxX ? min(max(p.x, minX), maxX) : safeBounds.midX
            let y = minY <= maxY ? min(max(p.y, minY), maxY) : safeBounds.midY
            return CGPoint(x: x, y: y)
        }

        var result = clampToSafe(center)
        let activeAvoid = avoidRects.filter { $0.width > 0 && $0.height > 0 }
        guard !activeAvoid.isEmpty else { return result }

        for _ in 0..<3 {
            var moved = false
            for avoid in activeAvoid {
                let frame = CGRect(
                    x: result.x - halfW,
                    y: result.y - halfH,
                    width: controlSize.width,
                    height: controlSize.height
                )
                guard frame.intersects(avoid) else { continue }

                let candidates: [CGPoint] = [
                    CGPoint(x: avoid.minX - halfW, y: result.y),
                    CGPoint(x: avoid.maxX + halfW, y: result.y),
                    CGPoint(x: result.x, y: avoid.minY - halfH),
                    CGPoint(x: result.x, y: avoid.maxY + halfH)
                ]

                let valid = candidates.compactMap { candidate -> (CGPoint, CGFloat)? in
                    let clamped = clampToSafe(candidate)
                    let testFrame = CGRect(
                        x: clamped.x - halfW,
                        y: clamped.y - halfH,
                        width: controlSize.width,
                        height: controlSize.height
                    )
                    guard !testFrame.insetBy(dx: 0.25, dy: 0.25).intersects(avoid) else { return nil }
                    let dist = hypot(clamped.x - result.x, clamped.y - result.y)
                    return (clamped, dist)
                }

                if let best = valid.min(by: { $0.1 < $1.1 }) {
                    result = best.0
                    moved = true
                }
            }
            if !moved { break }
        }

        return clampToSafe(result)
    }

    public static func snapAndClamp(
        center: CGPoint,
        controlSize: CGSize,
        safeBounds: CGRect,
        avoidRects: [CGRect] = [],
        gridStep: CGFloat = Self.gridStep,
        gridThreshold: CGFloat = Self.gridSnapThreshold,
        edgeThreshold: CGFloat = Self.edgeSnapThreshold
    ) -> OnScreenControlSnapResult {
        let halfW = controlSize.width / 2
        let halfH = controlSize.height / 2

        let xEdges: [(target: CGFloat, guide: CGFloat)] = [
            (safeBounds.minX + halfW, safeBounds.minX),
            (safeBounds.maxX - halfW, safeBounds.maxX),
            (safeBounds.midX, safeBounds.midX)
        ]
        let yEdges: [(target: CGFloat, guide: CGFloat)] = [
            (safeBounds.minY + halfH, safeBounds.minY),
            (safeBounds.maxY - halfH, safeBounds.maxY),
            (safeBounds.midY, safeBounds.midY)
        ]

        var snappedX = center.x
        var vGuide: CGFloat?
        if let edge = xEdges.min(by: { abs($0.target - center.x) < abs($1.target - center.x) }),
           abs(edge.target - center.x) <= edgeThreshold {
            snappedX = edge.target
            vGuide = edge.guide
        } else if gridStep > 0 {
            let rel = center.x - safeBounds.minX
            let nearest = (rel / gridStep).rounded() * gridStep + safeBounds.minX
            if abs(nearest - center.x) <= gridThreshold {
                snappedX = nearest
            }
        }

        var snappedY = center.y
        var hGuide: CGFloat?
        if let edge = yEdges.min(by: { abs($0.target - center.y) < abs($1.target - center.y) }),
           abs(edge.target - center.y) <= edgeThreshold {
            snappedY = edge.target
            hGuide = edge.guide
        } else if gridStep > 0 {
            let rel = center.y - safeBounds.minY
            let nearest = (rel / gridStep).rounded() * gridStep + safeBounds.minY
            if abs(nearest - center.y) <= gridThreshold {
                snappedY = nearest
            }
        }

        let clamped = clamp(
            center: CGPoint(x: snappedX, y: snappedY),
            controlSize: controlSize,
            safeBounds: safeBounds,
            avoidRects: avoidRects
        )
        if abs(clamped.x - snappedX) > 0.5 { vGuide = nil }
        if abs(clamped.y - snappedY) > 0.5 { hGuide = nil }

        return OnScreenControlSnapResult(
            center: clamped,
            snappedVerticalGuide: vGuide,
            snappedHorizontalGuide: hGuide
        )
    }

    public static func normalizedCenter(for point: CGPoint, in containerSize: CGSize) -> (x: Double, y: Double) {
        guard containerSize.width > 0, containerSize.height > 0 else { return (0.5, 0.5) }
        return (
            OnScreenControlPlacement.clampUnit(Double(point.x / containerSize.width)),
            OnScreenControlPlacement.clampUnit(Double(point.y / containerSize.height))
        )
    }
}
