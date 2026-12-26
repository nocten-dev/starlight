import SwiftUI

enum OnScreenControlsSlotResolver {
    static func resolve(physicalMask: UInt16, multiController: Bool) -> (slot: UInt8, activeMask: UInt16) {
        guard multiController else {
            return (0, physicalMask | 1)
        }
        let freeSlot = (UInt8(0)..<UInt8(16)).first { (physicalMask & (1 << $0)) == 0 } ?? 0
        return (freeSlot, physicalMask | (1 << freeSlot))
    }
}

enum OnScreenControlsStyle: Equatable, Sendable {
    case overlay
    case portraitDeck
    case splitColumns(columnWidth: CGFloat)
}

enum OnScreenControlsMetrics {
    static let deckReferenceSize = CGSize(width: 320, height: 330)
    static let deckPadding: CGFloat = 16
    static let buttonSize: CGFloat = 44
    static let shoulderButtonSpacing: CGFloat = 10

    static func overlayScale(for size: CGSize) -> CGFloat {
        size.height < 520 ? 0.8 : 1
    }

    static func deckScale(for size: CGSize) -> CGFloat {
        let fit = min(size.width / deckReferenceSize.width, size.height / deckReferenceSize.height)
        return min(max(fit, 0.75), 1.5)
    }

    static func portraitShoulderPairFrames(in controls: CGRect) -> (left: CGRect, right: CGRect) {
        let scale = deckScale(for: controls.size)
        let pad = deckPadding * scale
        let button = buttonSize * scale
        let spacing = shoulderButtonSpacing * scale
        let pairWidth = 2 * button + spacing
        let y = controls.minY + pad
        let left = CGRect(x: controls.minX + pad, y: y, width: pairWidth, height: button)
        let right = CGRect(x: controls.maxX - pad - pairWidth, y: y, width: pairWidth, height: button)
        return (left, right)
    }

    static func portraitShoulderGap(in controls: CGRect) -> CGRect {
        let (left, right) = portraitShoulderPairFrames(in: controls)
        let width = max(0, right.minX - left.maxX)
        return CGRect(x: left.maxX, y: left.minY, width: width, height: left.height)
    }
}

private struct OnScreenControlFrameKey: LayoutValueKey {
    static let defaultValue: CGRect = .zero
}

extension View {
    func onScreenControlFrame(_ frame: CGRect) -> some View {
        layoutValue(key: OnScreenControlFrameKey.self, value: frame)
    }
}

struct OnScreenControlsCanvasLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            let rect = subview[OnScreenControlFrameKey.self]
            subview.place(
                at: CGPoint(x: bounds.minX + rect.minX, y: bounds.minY + rect.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(rect.size)
            )
        }
    }
}

struct OnScreenControlsView: View {
    let level: OnScreenControlsLevel
    var style: OnScreenControlsStyle = .overlay
    var savedLayout: OnScreenControlsLayout? = nil
    var opacity: Double = OnScreenControlsConfiguration.defaultOpacity
    let swapABXY: Bool
    let gamepad: OnScreenGamepad
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var pressedFlags: Int32 = 0
    @State private var leftTrigger: UInt8 = 0
    @State private var rightTrigger: UInt8 = 0
    @State private var leftStick: CGPoint = .zero
    @State private var rightStick: CGPoint = .zero

    var body: some View {
        GeometryReader { proxy in
            let reserved = ReservedRegionInsets.compute(from: proxy)
            let resolved = OnScreenControlsDefaultLayout.resolvedLayout(
                saved: savedLayout,
                style: style,
                level: level,
                containerSize: proxy.size,
                reserved: reserved
            )
            let baseScale = OnScreenControlsDefaultLayout.baseScale(for: style, containerSize: proxy.size)
            let controls = OnScreenControlID.controls(for: level)

            OnScreenControlsCanvasLayout {
                ForEach(controls) { id in
                    if let placement = resolved.placements[id], !placement.isHidden {
                        let frame = OnScreenControlsDefaultLayout.frame(
                            for: placement,
                            style: style,
                            containerSize: proxy.size
                        )
                        let effectiveScale = baseScale * CGFloat(placement.scale)
                        controlView(for: id, scale: effectiveScale)
                            .onScreenControlFrame(frame)
                    }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .opacity(opacity)
        }
        .onAppear {
            gamepad.viewDidAppear()
        }
        .onDisappear {
            pressedFlags = 0
            leftTrigger = 0
            rightTrigger = 0
            leftStick = .zero
            rightStick = .zero
            gamepad.viewDidDisappear()
        }
    }

    @ViewBuilder
    private func controlView(for id: OnScreenControlID, scale: CGFloat) -> some View {
        switch id {
        case .leftStick:
            VirtualThumbstick(value: $leftStick, scale: scale, reduceTransparency: reduceTransparency) {
                sendControllerState()
            }
            .accessibilityIdentifier("osc-\(id.rawValue)")
        case .rightStick:
            VirtualThumbstick(value: $rightStick, scale: scale, reduceTransparency: reduceTransparency) {
                sendControllerState()
            }
            .accessibilityIdentifier("osc-\(id.rawValue)")
        case .l2:
            triggerButton(id, triggerSide: .left, scale: scale)
        case .r2:
            triggerButton(id, triggerSide: .right, scale: scale)
        default:
            flagButton(id, flag: buttonFlag(for: id), scale: scale)
        }
    }

    private func buttonFlag(for id: OnScreenControlID) -> Int32 {
        switch id {
        case .l1: return Int32(LB_FLAG)
        case .r1: return Int32(RB_FLAG)
        case .dpadUp: return Int32(UP_FLAG)
        case .dpadDown: return Int32(DOWN_FLAG)
        case .dpadLeft: return Int32(LEFT_FLAG)
        case .dpadRight: return Int32(RIGHT_FLAG)
        case .buttonA: return Int32(swapABXY ? B_FLAG : A_FLAG)
        case .buttonB: return Int32(swapABXY ? A_FLAG : B_FLAG)
        case .buttonX: return Int32(swapABXY ? Y_FLAG : X_FLAG)
        case .buttonY: return Int32(swapABXY ? X_FLAG : Y_FLAG)
        case .select: return Int32(BACK_FLAG)
        case .home: return Int32(SPECIAL_FLAG)
        case .start: return Int32(PLAY_FLAG)
        case .l3: return Int32(LS_CLK_FLAG)
        case .r3: return Int32(RS_CLK_FLAG)
        case .l2, .r2, .leftStick, .rightStick: return 0
        }
    }

    private func flagButton(_ id: OnScreenControlID, flag: Int32, scale: CGFloat) -> some View {
        OSCButtonSurface(
            title: id.accessibilityLabel,
            symbol: id.symbolName,
            scale: scale,
            isPressed: (pressedFlags & flag) != 0,
            reduceTransparency: reduceTransparency
        ) { pressed in
            if pressed {
                pressedFlags |= flag
            } else {
                pressedFlags &= ~flag
            }
            sendControllerState()
        }
        .accessibilityIdentifier("osc-\(id.rawValue)")
    }

    private enum TriggerSide { case left, right }

    private func triggerButton(_ id: OnScreenControlID, triggerSide: TriggerSide, scale: CGFloat) -> some View {
        let isDown = (triggerSide == .left ? leftTrigger : rightTrigger) > 0
        return OSCButtonSurface(
            title: id.accessibilityLabel,
            symbol: nil,
            scale: scale,
            isPressed: isDown,
            reduceTransparency: reduceTransparency
        ) { pressed in
            let val: UInt8 = pressed ? 255 : 0
            if triggerSide == .left {
                leftTrigger = val
            } else {
                rightTrigger = val
            }
            sendControllerState()
        }
        .accessibilityIdentifier("osc-\(id.rawValue)")
    }

    private func sendControllerState() {
        let lx = Int16(clamping: Int((leftStick.x * 32767.0).rounded()))
        let ly = Int16(clamping: Int((-leftStick.y * 32767.0).rounded()))
        let rx = Int16(clamping: Int((rightStick.x * 32767.0).rounded()))
        let ry = Int16(clamping: Int((-rightStick.y * 32767.0).rounded()))
        gamepad.send(OnScreenGamepadState(
            buttons: pressedFlags,
            leftTrigger: leftTrigger,
            rightTrigger: rightTrigger,
            leftStickX: lx,
            leftStickY: ly,
            rightStickX: rx,
            rightStickY: ry
        ))
    }
}

struct OSCButtonSurface: View {
    let title: String
    let symbol: String?
    var scale: CGFloat = 1.0
    let isPressed: Bool
    let reduceTransparency: Bool
    var isInteractive: Bool = true
    var onChanged: (Bool) -> Void = { _ in }

    var body: some View {
        let diameter = OnScreenControlsMetrics.buttonSize * scale
        let content = Group {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 17 * scale, weight: .semibold))
            } else {
                Text(title)
                    .font(.system(size: 12 * scale, weight: .bold))
            }
        }
        .foregroundStyle(.white)
        .frame(width: diameter, height: diameter)
        .background(
            Circle()
                .fill(isPressed ? Color.accentColor.opacity(0.85) : Color.black.opacity(reduceTransparency ? 0.78 : 0.42))
        )
        .overlay(
            Circle()
                .strokeBorder(Color.white.opacity(isPressed ? 0.9 : 0.35), lineWidth: max(1, scale))
        )

        if isInteractive {
            content
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in
                            if !isPressed { onChanged(true) }
                        }
                        .onEnded { _ in
                            onChanged(false)
                        }
                )
                .accessibilityLabel(title)
                .accessibilityAddTraits(.isButton)
        } else {
            content
        }
    }
}

struct VirtualThumbstick: View {
    @Binding var value: CGPoint
    var scale: CGFloat = 1.0
    let reduceTransparency: Bool
    var isInteractive: Bool = true
    var onChanged: () -> Void = {}

    var body: some View {
        let outerRadius: CGFloat = 44 * scale
        let knobRadius: CGFloat = 20 * scale
        let content = ZStack {
            Circle()
                .fill(Color.black.opacity(reduceTransparency ? 0.75 : 0.35))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: max(1, scale)))
                .frame(width: outerRadius * 2, height: outerRadius * 2)

            Circle()
                .fill(Color.white.opacity(0.75))
                .frame(width: knobRadius * 2, height: knobRadius * 2)
                .offset(x: value.x * (outerRadius - knobRadius), y: value.y * (outerRadius - knobRadius))
        }

        if isInteractive {
            content
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { drag in
                            let maxDist = outerRadius - knobRadius
                            let dx = drag.translation.width
                            let dy = drag.translation.height
                            let dist = hypot(dx, dy)
                            let clampedDist = min(dist, maxDist)
                            if dist > 0.001 {
                                value = CGPoint(
                                    x: (dx / dist) * (clampedDist / maxDist),
                                    y: (dy / dist) * (clampedDist / maxDist)
                                )
                            } else {
                                value = .zero
                            }
                            onChanged()
                        }
                        .onEnded { _ in
                            value = .zero
                            onChanged()
                        }
                )
                .accessibilityLabel("Thumbstick")
        } else {
            content
        }
    }
}
