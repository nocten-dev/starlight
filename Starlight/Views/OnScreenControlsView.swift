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

struct OnScreenControlsView: View {
    let level: OnScreenControlsLevel
    var style: OnScreenControlsStyle = .overlay
    let swapABXY: Bool
    let gamepad: OnScreenGamepad
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var pressedFlags: Int32 = 0
    @State private var leftTrigger: UInt8 = 0
    @State private var rightTrigger: UInt8 = 0
    @State private var leftStick: CGPoint = .zero
    @State private var rightStick: CGPoint = .zero

    private var isFull: Bool {
        level == .full || level == .auto
    }

    var body: some View {
        GeometryReader { proxy in
            switch style {
            case .overlay:
                overlayScaledBody(proxy)
            case .portraitDeck:
                portraitDeckBody(proxy.size)
            case .splitColumns(let columnWidth):
                splitColumnsBody(columnWidth: columnWidth)
            }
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


    private func overlayScaledBody(_ proxy: GeometryProxy) -> some View {
        let scale = OnScreenControlsMetrics.overlayScale(for: proxy.size)
        let inner = CGSize(width: proxy.size.width / scale, height: proxy.size.height / scale)
        return overlayBody(proxy, size: inner)
            .frame(width: inner.width, height: inner.height)
            .scaleEffect(scale, anchor: .topLeading)
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
    }

    private func overlayBody(_ proxy: GeometryProxy, size: CGSize) -> some View {
        let reserved = ReservedRegionInsets.compute(from: proxy)
        let bottomPad = max(16, reserved.bottomExtra)
        let leadingPad = max(16, reserved.leadingExtra)
        let trailingPad = max(16, reserved.trailingExtra)
        let stacksCenterCluster = size.width < Self.narrowWidth

        return VStack {
            Spacer(minLength: 0)

            if isFull {
                shouldersRow
                    .padding(.bottom, 8)
            }

            if stacksCenterCluster {
                centerCluster(vertical: false)
                    .padding(.bottom, 12)
            }

            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 12) {
                    dpadCluster
                    if isFull {
                        leftStickRow
                    }
                }

                Spacer(minLength: 16)

                VStack(alignment: .trailing, spacing: 12) {
                    faceButtonsCluster
                    if isFull {
                        rightStickRow
                    }
                }
            }
        }
        .padding(.leading, leadingPad)
        .padding(.trailing, trailingPad)
        .padding(.bottom, bottomPad)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            if !stacksCenterCluster {
                centerCluster(vertical: false)
                    .padding(.bottom, bottomPad + 16)
            }
        }
    }

    private func portraitDeckBody(_ size: CGSize) -> some View {
        let scale = OnScreenControlsMetrics.deckScale(for: size)
        return VStack(spacing: 0) {
            if isFull {
                shouldersRow
            }
            Spacer(minLength: 8)
            HStack(alignment: .center, spacing: 0) {
                dpadCluster
                Spacer(minLength: 8)
                centerCluster(vertical: true)
                Spacer(minLength: 8)
                faceButtonsCluster
            }
            Spacer(minLength: 8)
            if isFull {
                HStack(alignment: .center) {
                    leftStickRow
                    Spacer(minLength: 8)
                    rightStickRow
                }
            }
        }
        .padding(OnScreenControlsMetrics.deckPadding)
        .frame(width: size.width / scale, height: size.height / scale)
        .scaleEffect(scale, anchor: .topLeading)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    private func splitColumnsBody(columnWidth: CGFloat) -> some View {
        HStack(spacing: 0) {
            VStack(spacing: 12) {
                if isFull {
                    HStack(spacing: 8) {
                        padButton("L2", triggerSide: .left)
                        padButton("L1", flag: Int32(LB_FLAG))
                    }
                }
                centerCluster(vertical: false, spacing: 4)
                Spacer(minLength: 8)
                dpadCluster
                Spacer(minLength: 8)
                if isFull {
                    leftStickRow
                }
            }
            .frame(width: columnWidth)

            Spacer(minLength: 0)

            VStack(spacing: 12) {
                if isFull {
                    HStack(spacing: 8) {
                        padButton("R1", flag: Int32(RB_FLAG))
                        padButton("R2", triggerSide: .right)
                    }
                }
                Spacer(minLength: 8)
                faceButtonsCluster
                Spacer(minLength: 8)
                if isFull {
                    rightStickRow
                }
            }
            .frame(width: columnWidth)
        }
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var shouldersRow: some View {
        HStack {
            HStack(spacing: OnScreenControlsMetrics.shoulderButtonSpacing) {
                padButton("L2", triggerSide: .left)
                padButton("L1", flag: Int32(LB_FLAG))
            }
            Spacer(minLength: 24)
            HStack(spacing: OnScreenControlsMetrics.shoulderButtonSpacing) {
                padButton("R1", flag: Int32(RB_FLAG))
                padButton("R2", triggerSide: .right)
            }
        }
    }

    private var leftStickRow: some View {
        HStack(spacing: 12) {
            VirtualThumbstick(value: $leftStick, reduceTransparency: reduceTransparency) {
                sendControllerState()
            }
            padButton("L3", flag: Int32(LS_CLK_FLAG))
        }
    }

    private var rightStickRow: some View {
        HStack(spacing: 12) {
            padButton("R3", flag: Int32(RS_CLK_FLAG))
            VirtualThumbstick(value: $rightStick, reduceTransparency: reduceTransparency) {
                sendControllerState()
            }
        }
    }

    private static let narrowWidth: CGFloat = 520

    private func centerCluster(vertical: Bool, spacing: CGFloat? = nil) -> some View {
        let arrangement = vertical
            ? AnyLayout(VStackLayout(spacing: spacing ?? 10))
            : AnyLayout(HStackLayout(spacing: spacing ?? 12))
        return arrangement {
            padButton("Select", symbol: "rectangle.on.rectangle", flag: Int32(BACK_FLAG))
            if isFull {
                padButton("Home", symbol: "house", flag: Int32(SPECIAL_FLAG))
            }
            padButton("Start", symbol: "line.3.horizontal", flag: Int32(PLAY_FLAG))
        }
    }

    private var dpadCluster: some View {
        VStack(spacing: 4) {
            padButton("Up", symbol: "chevron.up", flag: Int32(UP_FLAG))
            HStack(spacing: 28) {
                padButton("Left", symbol: "chevron.left", flag: Int32(LEFT_FLAG))
                padButton("Right", symbol: "chevron.right", flag: Int32(RIGHT_FLAG))
            }
            padButton("Down", symbol: "chevron.down", flag: Int32(DOWN_FLAG))
        }
    }

    private var faceButtonsCluster: some View {
        let aFlag = Int32(swapABXY ? B_FLAG : A_FLAG)
        let bFlag = Int32(swapABXY ? A_FLAG : B_FLAG)
        let xFlag = Int32(swapABXY ? Y_FLAG : X_FLAG)
        let yFlag = Int32(swapABXY ? X_FLAG : Y_FLAG)

        return VStack(spacing: 4) {
            padButton("Y", flag: yFlag)
            HStack(spacing: 28) {
                padButton("X", flag: xFlag)
                padButton("B", flag: bFlag)
            }
            padButton("A", flag: aFlag)
        }
    }

    private func padButton(_ title: String, symbol: String? = nil, flag: Int32) -> some View {
        OSCButtonSurface(
            title: title,
            symbol: symbol,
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
    }

    private enum TriggerSide { case left, right }

    private func padButton(_ title: String, triggerSide: TriggerSide) -> some View {
        let isDown = (triggerSide == .left ? leftTrigger : rightTrigger) > 0
        return OSCButtonSurface(
            title: title,
            symbol: nil,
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

private struct OSCButtonSurface: View {
    let title: String
    let symbol: String?
    let isPressed: Bool
    let reduceTransparency: Bool
    let onChanged: (Bool) -> Void

    var body: some View {
        Group {
            if let symbol {
                Image(systemName: symbol)
                    .font(.body.weight(.semibold))
            } else {
                Text(title)
                    .font(.caption.weight(.bold))
            }
        }
        .foregroundStyle(.white)
        .frame(minWidth: OnScreenControlsMetrics.buttonSize, minHeight: OnScreenControlsMetrics.buttonSize)
        .background(
            Circle()
                .fill(isPressed ? Color.accentColor.opacity(0.85) : Color.black.opacity(reduceTransparency ? 0.78 : 0.42))
        )
        .overlay(
            Circle()
                .strokeBorder(Color.white.opacity(isPressed ? 0.9 : 0.35), lineWidth: 1)
        )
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
    }
}

private struct VirtualThumbstick: View {
    @Binding var value: CGPoint
    let reduceTransparency: Bool
    let onChanged: () -> Void

    private let outerRadius: CGFloat = 44
    private let knobRadius: CGFloat = 20

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.black.opacity(reduceTransparency ? 0.75 : 0.35))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
                .frame(width: outerRadius * 2, height: outerRadius * 2)

            Circle()
                .fill(Color.white.opacity(0.75))
                .frame(width: knobRadius * 2, height: knobRadius * 2)
                .offset(x: value.x * (outerRadius - knobRadius), y: value.y * (outerRadius - knobRadius))
        }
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
    }
}
