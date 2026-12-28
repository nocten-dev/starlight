import CoreGraphics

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
