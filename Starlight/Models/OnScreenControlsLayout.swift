import CoreGraphics
import Foundation

enum OnScreenControlID: String, Codable, CaseIterable, Hashable, Identifiable, Sendable {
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

    var id: String { rawValue }

    var isFullOnly: Bool {
        switch self {
        case .l2, .l1, .r1, .r2, .home, .leftStick, .l3, .r3, .rightStick:
            return true
        case .dpadUp, .dpadDown, .dpadLeft, .dpadRight,
             .buttonY, .buttonX, .buttonB, .buttonA,
             .select, .start:
            return false
        }
    }

    var isThumbstick: Bool {
        self == .leftStick || self == .rightStick
    }

    var baseSize: CGSize {
        if isThumbstick {
            return CGSize(width: 88, height: 88)
        }
        return CGSize(width: OnScreenControlsMetrics.buttonSize, height: OnScreenControlsMetrics.buttonSize)
    }

    var accessibilityLabel: String {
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

    var displayName: String {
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

    var symbolName: String? {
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

    static func controls(for level: OnScreenControlsLevel) -> [OnScreenControlID] {
        let isFull = level == .full || level == .auto
        return isFull ? allCases : allCases.filter { !$0.isFullOnly }
    }
}

enum OnScreenControlLayoutShape: String, Codable, CaseIterable, Hashable, Identifiable, Sendable {
    case iPhonePortrait
    case iPhoneLandscape
    case iPad
    case duoOuter
    case duoFlat
    case duoUpright
    case duoLaptop
    case duoBook

    var id: String { rawValue }

    var title: String {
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

    static func resolve(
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

    static func editableShapes(isPad: Bool, hasHinge: Bool) -> [OnScreenControlLayoutShape] {
        if hasHinge {
            return [.duoOuter, .duoFlat, .duoUpright, .duoLaptop, .duoBook]
        }
        if isPad {
            return [.iPad]
        }
        return [.iPhoneLandscape, .iPhonePortrait]
    }
}

struct OnScreenControlPlacement: Codable, Equatable, Sendable {
    static let minScale: Double = 0.5
    static let maxScale: Double = 1.8

    var id: OnScreenControlID
    var x: Double
    var y: Double
    var scale: Double
    var isHidden: Bool

    init(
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

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(OnScreenControlID.self, forKey: .id)
        x = Self.clampUnit(try c.decode(Double.self, forKey: .x))
        y = Self.clampUnit(try c.decode(Double.self, forKey: .y))
        scale = Self.clampScale(try c.decodeIfPresent(Double.self, forKey: .scale) ?? 1.0)
        isHidden = try c.decodeIfPresent(Bool.self, forKey: .isHidden) ?? false
    }

    mutating func clamp() {
        x = Self.clampUnit(x)
        y = Self.clampUnit(y)
        scale = Self.clampScale(scale)
    }

    static func clampUnit(_ value: Double) -> Double {
        guard value.isFinite else { return 0.5 }
        return min(max(value, 0), 1)
    }

    static func clampScale(_ value: Double) -> Double {
        guard value.isFinite else { return 1.0 }
        return min(max(value, minScale), maxScale)
    }
}

struct OnScreenControlsLayout: Codable, Equatable, Sendable {
    var placements: [OnScreenControlID: OnScreenControlPlacement]

    init(placements: [OnScreenControlID: OnScreenControlPlacement] = [:]) {
        self.placements = placements
    }

    init(from decoder: Decoder) throws {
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

    func encode(to encoder: Encoder) throws {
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

    mutating func clamp() {
        for key in placements.keys {
            placements[key]?.clamp()
        }
    }
}

struct OnScreenControlsConfiguration: Codable, Equatable, Sendable {
    static let minOpacity: Double = 0.2
    static let maxOpacity: Double = 1.0
    static let defaultOpacity: Double = 1.0

    var opacity: Double
    var layouts: [OnScreenControlLayoutShape: OnScreenControlsLayout]

    static let `default` = OnScreenControlsConfiguration(opacity: defaultOpacity, layouts: [:])

    init(
        opacity: Double = defaultOpacity,
        layouts: [OnScreenControlLayoutShape: OnScreenControlsLayout] = [:]
    ) {
        self.opacity = Self.clampOpacity(opacity)
        self.layouts = layouts
    }

    init(from decoder: Decoder) throws {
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

    func encode(to encoder: Encoder) throws {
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

    mutating func clamp() {
        opacity = Self.clampOpacity(opacity)
        for key in layouts.keys {
            layouts[key]?.clamp()
        }
    }

    func layout(for shape: OnScreenControlLayoutShape) -> OnScreenControlsLayout? {
        layouts[shape]
    }

    mutating func setLayout(_ layout: OnScreenControlsLayout, for shape: OnScreenControlLayoutShape) {
        var clamped = layout
        clamped.clamp()
        layouts[shape] = clamped
    }

    mutating func resetLayout(for shape: OnScreenControlLayoutShape) {
        layouts.removeValue(forKey: shape)
    }

    static func clampOpacity(_ value: Double) -> Double {
        guard value.isFinite else { return defaultOpacity }
        return min(max(value, minOpacity), maxOpacity)
    }
}

enum OnScreenControlsDefaultLayout {
    static let narrowOverlayWidth: CGFloat = 520
    static let dpadWidth: CGFloat = 116
    static let dpadHeight: CGFloat = 140
    static let stickRowWidth: CGFloat = 144
    static let stickRowHeight: CGFloat = 88

    static func baseScale(for style: OnScreenControlsStyle, containerSize: CGSize) -> CGFloat {
        switch style {
        case .overlay:
            return OnScreenControlsMetrics.overlayScale(for: containerSize)
        case .portraitDeck:
            return OnScreenControlsMetrics.deckScale(for: containerSize)
        case .splitColumns:
            return 1.0
        }
    }

    static func defaultLayout(
        style: OnScreenControlsStyle,
        level: OnScreenControlsLevel,
        containerSize: CGSize,
        reserved: ReservedRegionInsets = ReservedRegionInsets()
    ) -> OnScreenControlsLayout {
        guard containerSize.width > 0, containerSize.height > 0 else {
            return OnScreenControlsLayout()
        }
        let isFull = level == .full || level == .auto
        let centers: [OnScreenControlID: CGPoint]
        switch style {
        case .overlay:
            centers = overlayCenters(isFull: isFull, containerSize: containerSize, reserved: reserved)
        case .portraitDeck:
            centers = portraitDeckCenters(isFull: isFull, containerSize: containerSize)
        case .splitColumns(let columnWidth):
            centers = splitColumnCenters(isFull: isFull, containerSize: containerSize, columnWidth: columnWidth)
        }

        var placements: [OnScreenControlID: OnScreenControlPlacement] = [:]
        for (id, point) in centers {
            placements[id] = OnScreenControlPlacement(
                id: id,
                x: Double(point.x / containerSize.width),
                y: Double(point.y / containerSize.height),
                scale: 1.0,
                isHidden: false
            )
        }
        return OnScreenControlsLayout(placements: placements)
    }

    static func resolvedLayout(
        saved: OnScreenControlsLayout?,
        style: OnScreenControlsStyle,
        level: OnScreenControlsLevel,
        containerSize: CGSize,
        reserved: ReservedRegionInsets = ReservedRegionInsets()
    ) -> OnScreenControlsLayout {
        let base = defaultLayout(style: style, level: level, containerSize: containerSize, reserved: reserved)
        guard let saved else { return base }
        var merged = base.placements
        for (id, placement) in saved.placements {
            merged[id] = placement
        }
        return OnScreenControlsLayout(placements: merged)
    }

    static func frame(
        for placement: OnScreenControlPlacement,
        style: OnScreenControlsStyle,
        containerSize: CGSize
    ) -> CGRect {
        let effectiveScale = baseScale(for: style, containerSize: containerSize) * CGFloat(placement.scale)
        let size = CGSize(
            width: placement.id.baseSize.width * effectiveScale,
            height: placement.id.baseSize.height * effectiveScale
        )
        let center = CGPoint(
            x: CGFloat(placement.x) * containerSize.width,
            y: CGFloat(placement.y) * containerSize.height
        )
        return CGRect(
            x: center.x - size.width / 2,
            y: center.y - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    private static func overlayCenters(
        isFull: Bool,
        containerSize: CGSize,
        reserved: ReservedRegionInsets
    ) -> [OnScreenControlID: CGPoint] {
        let scale = OnScreenControlsMetrics.overlayScale(for: containerSize)
        let innerW = containerSize.width / scale
        let innerH = containerSize.height / scale
        let bottomPad = max(16, reserved.bottomExtra)
        let leadingPad = max(16, reserved.leadingExtra)
        let trailingPad = max(16, reserved.trailingExtra)
        let stacksCenter = innerW < narrowOverlayWidth

        var inner: [OnScreenControlID: CGPoint] = [:]
        let bottomY = innerH - bottomPad
        let buttonHalf = OnScreenControlsMetrics.buttonSize / 2
        let shoulderSpacing = OnScreenControlsMetrics.shoulderButtonSpacing

        let bottomRowHeight: CGFloat = isFull ? (dpadHeight + 12 + stickRowHeight) : dpadHeight
        let bottomRowTopY = bottomY - bottomRowHeight

        placeDpad(into: &inner, origin: CGPoint(x: leadingPad, y: bottomRowTopY))
        placeFaceButtons(into: &inner, origin: CGPoint(x: innerW - trailingPad - dpadWidth, y: bottomRowTopY))

        if isFull {
            let stickTopY = bottomY - stickRowHeight
            placeLeftStickRow(into: &inner, origin: CGPoint(x: leadingPad, y: stickTopY))
            placeRightStickRow(into: &inner, origin: CGPoint(x: innerW - trailingPad - stickRowWidth, y: stickTopY))
        }

        // SwiftUI's default VStack spacing between adjacent sections is 8pt.
        let vstackSpacing: CGFloat = 8
        let nextTopAboveBottomRow: CGFloat
        if stacksCenter {
            let centerMidX = (leadingPad + (innerW - trailingPad)) / 2
            let centerTopY = bottomRowTopY - vstackSpacing - 12 - OnScreenControlsMetrics.buttonSize
            placeHorizontalCenterCluster(into: &inner, isFull: isFull, midX: centerMidX, midY: centerTopY + buttonHalf, spacing: 12)
            nextTopAboveBottomRow = centerTopY
        } else {
            let centerMidY = innerH - bottomPad - 16 - buttonHalf
            placeHorizontalCenterCluster(into: &inner, isFull: isFull, midX: innerW / 2, midY: centerMidY, spacing: 12)
            nextTopAboveBottomRow = bottomRowTopY
        }

        if isFull {
            let shoulderMidY = nextTopAboveBottomRow - vstackSpacing - 8 - buttonHalf
            inner[.l2] = CGPoint(x: leadingPad + buttonHalf, y: shoulderMidY)
            inner[.l1] = CGPoint(x: leadingPad + OnScreenControlsMetrics.buttonSize + shoulderSpacing + buttonHalf, y: shoulderMidY)
            let rightEdge = innerW - trailingPad
            inner[.r2] = CGPoint(x: rightEdge - buttonHalf, y: shoulderMidY)
            inner[.r1] = CGPoint(x: rightEdge - OnScreenControlsMetrics.buttonSize - shoulderSpacing - buttonHalf, y: shoulderMidY)
        }

        return inner.mapValues { CGPoint(x: $0.x * scale, y: $0.y * scale) }
    }

    private static func portraitDeckCenters(
        isFull: Bool,
        containerSize: CGSize
    ) -> [OnScreenControlID: CGPoint] {
        let scale = OnScreenControlsMetrics.deckScale(for: containerSize)
        let innerW = containerSize.width / scale
        let innerH = containerSize.height / scale
        let pad = OnScreenControlsMetrics.deckPadding
        let button = OnScreenControlsMetrics.buttonSize
        let buttonHalf = button / 2
        let shoulderSpacing = OnScreenControlsMetrics.shoulderButtonSpacing
        let availH = innerH - 2 * pad

        var inner: [OnScreenControlID: CGPoint] = [:]

        if isFull {
            let shoulderMidY = pad + buttonHalf
            inner[.l2] = CGPoint(x: pad + buttonHalf, y: shoulderMidY)
            inner[.l1] = CGPoint(x: pad + button + shoulderSpacing + buttonHalf, y: shoulderMidY)
            inner[.r2] = CGPoint(x: innerW - pad - buttonHalf, y: shoulderMidY)
            inner[.r1] = CGPoint(x: innerW - pad - button - shoulderSpacing - buttonHalf, y: shoulderMidY)

            let centerClusterHeight: CGFloat = 3 * button + 2 * 10
            let middleHeight = max(dpadHeight, centerClusterHeight)
            let spacerH = max(0, (availH - button - middleHeight - stickRowHeight) / 2)
            let row2MidY = pad + button + spacerH + middleHeight / 2

            placeDpad(into: &inner, origin: CGPoint(x: pad, y: row2MidY - dpadHeight / 2))
            placeVerticalCenterCluster(into: &inner, isFull: true, midX: innerW / 2, midY: row2MidY, spacing: 10)
            placeFaceButtons(into: &inner, origin: CGPoint(x: innerW - pad - dpadWidth, y: row2MidY - dpadHeight / 2))

            let stickTopY = innerH - pad - stickRowHeight
            placeLeftStickRow(into: &inner, origin: CGPoint(x: pad, y: stickTopY))
            placeRightStickRow(into: &inner, origin: CGPoint(x: innerW - pad - stickRowWidth, y: stickTopY))
        } else {
            let row2MidY = innerH / 2
            placeDpad(into: &inner, origin: CGPoint(x: pad, y: row2MidY - dpadHeight / 2))
            placeVerticalCenterCluster(into: &inner, isFull: false, midX: innerW / 2, midY: row2MidY, spacing: 10)
            placeFaceButtons(into: &inner, origin: CGPoint(x: innerW - pad - dpadWidth, y: row2MidY - dpadHeight / 2))
        }

        return inner.mapValues { CGPoint(x: $0.x * scale, y: $0.y * scale) }
    }

    private static func splitColumnCenters(
        isFull: Bool,
        containerSize: CGSize,
        columnWidth: CGFloat
    ) -> [OnScreenControlID: CGPoint] {
        let padV: CGFloat = 16
        let button = OnScreenControlsMetrics.buttonSize
        let buttonHalf = button / 2
        let availH = containerSize.height - 2 * padV
        let leftMidX = columnWidth / 2
        let rightMidX = containerSize.width - columnWidth / 2
        let gap: CGFloat = 12

        var centers: [OnScreenControlID: CGPoint] = [:]

        if isFull {
            let shoulderMidY = padV + buttonHalf
            let shoulderOffset = (button + 8) / 2
            centers[.l2] = CGPoint(x: leftMidX - shoulderOffset, y: shoulderMidY)
            centers[.l1] = CGPoint(x: leftMidX + shoulderOffset, y: shoulderMidY)
            centers[.r1] = CGPoint(x: rightMidX - shoulderOffset, y: shoulderMidY)
            centers[.r2] = CGPoint(x: rightMidX + shoulderOffset, y: shoulderMidY)

            let centerMidY = padV + button + gap + buttonHalf
            placeHorizontalCenterCluster(into: &centers, isFull: true, midX: leftMidX, midY: centerMidY, spacing: 4)

            let leftFixedHeight = button + button + dpadHeight + stickRowHeight + 5 * gap
            let leftSpacer = max(8, (availH - leftFixedHeight) / 2)
            let dpadTopY = padV + button + gap + button + gap + leftSpacer + gap
            placeDpad(into: &centers, origin: CGPoint(x: leftMidX - dpadWidth / 2, y: dpadTopY))

            let stickTopY = containerSize.height - padV - stickRowHeight
            placeLeftStickRow(into: &centers, origin: CGPoint(x: leftMidX - stickRowWidth / 2, y: stickTopY))

            let rightFixedHeight = button + dpadHeight + stickRowHeight + 4 * gap
            let rightSpacer = max(8, (availH - rightFixedHeight) / 2)
            let faceTopY = padV + button + gap + rightSpacer + gap
            placeFaceButtons(into: &centers, origin: CGPoint(x: rightMidX - dpadWidth / 2, y: faceTopY))
            placeRightStickRow(into: &centers, origin: CGPoint(x: rightMidX - stickRowWidth / 2, y: stickTopY))
        } else {
            let centerMidY = padV + buttonHalf
            placeHorizontalCenterCluster(into: &centers, isFull: false, midX: leftMidX, midY: centerMidY, spacing: 4)

            let leftFixedHeight = button + dpadHeight + 3 * gap
            let leftSpacer = max(8, (availH - leftFixedHeight) / 2)
            let dpadTopY = padV + button + gap + leftSpacer + gap
            placeDpad(into: &centers, origin: CGPoint(x: leftMidX - dpadWidth / 2, y: dpadTopY))

            let faceTopY = containerSize.height / 2 - dpadHeight / 2
            placeFaceButtons(into: &centers, origin: CGPoint(x: rightMidX - dpadWidth / 2, y: faceTopY))
        }

        return centers
    }

    private static func placeDpad(into centers: inout [OnScreenControlID: CGPoint], origin: CGPoint) {
        centers[.dpadUp] = CGPoint(x: origin.x + 58, y: origin.y + 22)
        centers[.dpadLeft] = CGPoint(x: origin.x + 22, y: origin.y + 70)
        centers[.dpadRight] = CGPoint(x: origin.x + 94, y: origin.y + 70)
        centers[.dpadDown] = CGPoint(x: origin.x + 58, y: origin.y + 118)
    }

    private static func placeFaceButtons(into centers: inout [OnScreenControlID: CGPoint], origin: CGPoint) {
        centers[.buttonY] = CGPoint(x: origin.x + 58, y: origin.y + 22)
        centers[.buttonX] = CGPoint(x: origin.x + 22, y: origin.y + 70)
        centers[.buttonB] = CGPoint(x: origin.x + 94, y: origin.y + 70)
        centers[.buttonA] = CGPoint(x: origin.x + 58, y: origin.y + 118)
    }

    private static func placeLeftStickRow(into centers: inout [OnScreenControlID: CGPoint], origin: CGPoint) {
        centers[.leftStick] = CGPoint(x: origin.x + 44, y: origin.y + 44)
        centers[.l3] = CGPoint(x: origin.x + 122, y: origin.y + 44)
    }

    private static func placeRightStickRow(into centers: inout [OnScreenControlID: CGPoint], origin: CGPoint) {
        centers[.r3] = CGPoint(x: origin.x + 22, y: origin.y + 44)
        centers[.rightStick] = CGPoint(x: origin.x + 100, y: origin.y + 44)
    }

    private static func placeHorizontalCenterCluster(
        into centers: inout [OnScreenControlID: CGPoint],
        isFull: Bool,
        midX: CGFloat,
        midY: CGFloat,
        spacing: CGFloat
    ) {
        let step = OnScreenControlsMetrics.buttonSize + spacing
        if isFull {
            centers[.select] = CGPoint(x: midX - step, y: midY)
            centers[.home] = CGPoint(x: midX, y: midY)
            centers[.start] = CGPoint(x: midX + step, y: midY)
        } else {
            centers[.select] = CGPoint(x: midX - step / 2, y: midY)
            centers[.start] = CGPoint(x: midX + step / 2, y: midY)
        }
    }

    private static func placeVerticalCenterCluster(
        into centers: inout [OnScreenControlID: CGPoint],
        isFull: Bool,
        midX: CGFloat,
        midY: CGFloat,
        spacing: CGFloat
    ) {
        let step = OnScreenControlsMetrics.buttonSize + spacing
        if isFull {
            centers[.select] = CGPoint(x: midX, y: midY - step)
            centers[.home] = CGPoint(x: midX, y: midY)
            centers[.start] = CGPoint(x: midX, y: midY + step)
        } else {
            centers[.select] = CGPoint(x: midX, y: midY - step / 2)
            centers[.start] = CGPoint(x: midX, y: midY + step / 2)
        }
    }
}

struct OnScreenControlSnapResult: Equatable, Sendable {
    var center: CGPoint
    var snappedVerticalGuide: CGFloat?
    var snappedHorizontalGuide: CGFloat?
}

enum OnScreenControlsLayoutGeometry {
    static let gridStep: CGFloat = 16
    static let gridSnapThreshold: CGFloat = 6
    static let edgeSnapThreshold: CGFloat = 10

    static func safeBounds(
        in containerSize: CGSize,
        insets: (top: CGFloat, leading: CGFloat, bottom: CGFloat, trailing: CGFloat)
    ) -> CGRect {
        let minX = max(0, insets.leading)
        let minY = max(0, insets.top)
        let width = max(0, containerSize.width - minX - max(0, insets.trailing))
        let height = max(0, containerSize.height - minY - max(0, insets.bottom))
        return CGRect(x: minX, y: minY, width: width, height: height)
    }

    static func clamp(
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

    static func snapAndClamp(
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

    static func normalizedCenter(for point: CGPoint, in containerSize: CGSize) -> (x: Double, y: Double) {
        guard containerSize.width > 0, containerSize.height > 0 else { return (0.5, 0.5) }
        return (
            OnScreenControlPlacement.clampUnit(Double(point.x / containerSize.width)),
            OnScreenControlPlacement.clampUnit(Double(point.y / containerSize.height))
        )
    }
}
