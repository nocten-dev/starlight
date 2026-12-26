import SwiftUI

enum StreamRailMetrics {
    static let width: CGFloat = 68
    static let horizontalSize = CGSize(width: 268, height: 60)
    static let stripMargin: CGFloat = 6
}

enum StreamRailButton: String, CaseIterable, Identifiable, Equatable, Sendable {
    case keyboard
    case touchMode
    case stats
    case specialKeys
    case disconnect

    var id: String { rawValue }
}

enum StreamRailDisplayState: Equatable, Sendable {
    case hidden
    case visible
    case dimmed
}

enum StreamRailPolicy {
    static func buttons(for state: StreamLifecycleState) -> [StreamRailButton] {
        guard state == .streaming else { return [] }
        return StreamRailButton.allCases
    }

    static func displayState(
        streamState: StreamLifecycleState,
        mode: StreamRailMode = .autoHide,
        controllerConnected: Bool,
        controllerDriving: Bool,
        revealedByTouch: Bool
    ) -> StreamRailDisplayState {
        guard streamState == .streaming else { return .hidden }
        switch mode {
        case .off:
            return .hidden
        case .always:
            return .visible
        case .autoHide:
            if (controllerConnected || controllerDriving) && !revealedByTouch {
                return .dimmed
            }
            return .visible
        }
    }
}

enum SpecialKeyShortcut: Equatable, Sendable {
    case escape
    case windows
    case altTab
    case ctrlAltDelete
    case functionKey(Int)

    struct KeyStroke: Equatable, Sendable {
        let vk: Int16
        let action: CChar
        let modifiers: CChar
    }

    var title: String {
        switch self {
        case .escape: return "Esc"
        case .windows: return "Win"
        case .altTab: return "Alt + Tab"
        case .ctrlAltDelete: return "Ctrl + Alt + Del"
        case .functionKey(let n): return "F\(n)"
        }
    }

    var keyStrokes: [KeyStroke] {
        let down = CChar(KEY_ACTION_DOWN)
        let up = CChar(KEY_ACTION_UP)
        let alt = CChar(MODIFIER_ALT)
        let ctrl = CChar(MODIFIER_CTRL)
        let ext = CChar(MODIFIER_EXTENDED)

        switch self {
        case .escape:
            return [
                KeyStroke(vk: 0x1B, action: down, modifiers: 0),
                KeyStroke(vk: 0x1B, action: up, modifiers: 0)
            ]
        case .windows:
            return [
                KeyStroke(vk: 0x5B, action: down, modifiers: ext),
                KeyStroke(vk: 0x5B, action: up, modifiers: ext)
            ]
        case .altTab:
            return [
                KeyStroke(vk: 0xA4, action: down, modifiers: alt),
                KeyStroke(vk: 0x09, action: down, modifiers: alt),
                KeyStroke(vk: 0x09, action: up, modifiers: alt),
                KeyStroke(vk: 0xA4, action: up, modifiers: 0)
            ]
        case .ctrlAltDelete:
            let ctrlAlt = ctrl | alt
            return [
                KeyStroke(vk: 0xA2, action: down, modifiers: ctrl),
                KeyStroke(vk: 0xA4, action: down, modifiers: ctrlAlt),
                KeyStroke(vk: 0x2E, action: down, modifiers: ctrlAlt | ext),
                KeyStroke(vk: 0x2E, action: up, modifiers: ctrlAlt | ext),
                KeyStroke(vk: 0xA4, action: up, modifiers: ctrl),
                KeyStroke(vk: 0xA2, action: up, modifiers: 0)
            ]
        case .functionKey(let n):
            guard (1...12).contains(n) else { return [] }
            let vk = Int16(0x70 + (n - 1))
            return [
                KeyStroke(vk: vk, action: down, modifiers: 0),
                KeyStroke(vk: vk, action: up, modifiers: 0)
            ]
        }
    }

    func send(using emitter: (Int16, CChar, CChar) -> Void = { LiSendKeyboardEvent($0, $1, $2) }) {
        for stroke in keyStrokes {
            emitter(stroke.vk, stroke.action, stroke.modifiers)
        }
    }
}

struct StreamSideRailView: View {
    let displayState: StreamRailDisplayState
    @Binding var showSoftwareKeyboard: Bool
    @Binding var touchMode: TouchInputMode
    var deckMode: Binding<StreamDeckMode>?
    var floating = false
    var horizontal = false
    @Binding var showStatsOverlay: Bool
    let onTouchReveal: () -> Void
    let onSendSpecialKey: (SpecialKeyShortcut) -> Void
    var onEditControls: (() -> Void)?
    var onRestartAtCurrentSize: (() -> Void)?
    let onDisconnect: () -> Void
    let onQuitAndDisconnect: () -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let railWidth = StreamRailMetrics.width

    var body: some View {
        placement
            .background(floating ? Color.clear : Color.black)
            .opacity(displayState == .dimmed ? 0.18 : 1.0)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: displayState)
            .contentShape(Rectangle())
            .simultaneousGesture(
                TapGesture().onEnded {
                    onTouchReveal()
                }
            )
    }

    @ViewBuilder
    private var placement: some View {
        if horizontal {
            capsule
                .frame(width: StreamRailMetrics.horizontalSize.width, height: StreamRailMetrics.horizontalSize.height)
        } else {
            VStack {
                Spacer(minLength: 12)
                capsule
                Spacer(minLength: 12)
            }
            .frame(width: Self.railWidth)
            .frame(maxHeight: .infinity)
        }
    }

    private var capsule: some View {
        let layout = horizontal ? AnyLayout(HStackLayout(spacing: 4)) : AnyLayout(VStackLayout(spacing: 6))
        return GlassEffectContainer(spacing: 6) {
            layout {
                    railButton(
                        title: showSoftwareKeyboard ? "Hide Keyboard" : "Show Keyboard",
                        symbol: showSoftwareKeyboard ? "keyboard.fill" : "keyboard",
                        isActive: showSoftwareKeyboard
                    ) {
                        onTouchReveal()
                        showSoftwareKeyboard.toggle()
                    }

                    if let deckMode {
                        railButton(
                            title: deckMode.wrappedValue == .trackpad ? "Use Gamepad" : "Use Trackpad",
                            symbol: "rectangle.and.hand.point.up.left",
                            isActive: deckMode.wrappedValue == .trackpad
                        ) {
                            onTouchReveal()
                            deckMode.wrappedValue = StreamDeckPolicy.mode(afterTapping: .trackpad, current: deckMode.wrappedValue)
                        }
                    } else {
                        railButton(
                            title: "Touch Mode: \(touchMode.title)",
                            symbol: touchModeSymbol,
                            isActive: touchMode != .trackpad
                        ) {
                            onTouchReveal()
                            touchMode = touchMode.nextMode
                        }
                    }

                    railButton(
                        title: showStatsOverlay ? "Hide Performance Stats" : "Show Performance Stats",
                        symbol: "gauge.with.dots.needle.67percent",
                        isActive: showStatsOverlay
                    ) {
                        onTouchReveal()
                        if reduceMotion {
                            showStatsOverlay.toggle()
                        } else {
                            withAnimation {
                                showStatsOverlay.toggle()
                            }
                        }
                    }

                    specialKeysMenu

                    disconnectControl
                }
                .padding(.vertical, horizontal ? 6 : 8)
                .padding(.horizontal, 6)
                .modifier(RailGlassModifier(reduceTransparency: reduceTransparency))
        }
    }

    private var touchModeSymbol: String {
        switch touchMode {
        case .trackpad: return "rectangle.and.hand.point.up.left"
        case .direct: return "hand.point.up.left.fill"
        case .touch: return "hand.tap.fill"
        }
    }

    private func railButton(
        title: String,
        symbol: String,
        isActive: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(isActive ? Color.accentColor : Color.primary)
                .frame(width: 48, height: 48)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private var specialKeysMenu: some View {
        Menu {
            Button(SpecialKeyShortcut.escape.title) {
                onTouchReveal()
                onSendSpecialKey(.escape)
            }
            Button(SpecialKeyShortcut.windows.title) {
                onTouchReveal()
                onSendSpecialKey(.windows)
            }
            Button(SpecialKeyShortcut.altTab.title) {
                onTouchReveal()
                onSendSpecialKey(.altTab)
            }
            Button(SpecialKeyShortcut.ctrlAltDelete.title) {
                onTouchReveal()
                onSendSpecialKey(.ctrlAltDelete)
            }
            Menu("Function Keys") {
                ForEach(1...12, id: \.self) { index in
                    Button("F\(index)") {
                        onTouchReveal()
                        onSendSpecialKey(.functionKey(index))
                    }
                }
            }
            if let onEditControls {
                Divider()
                Button("Edit Controls", systemImage: "slider.horizontal.3") {
                    onTouchReveal()
                    onEditControls()
                }
            }
        } label: {
            Image(systemName: "command")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(width: 48, height: 48)
                .contentShape(Circle())
        }
        .accessibilityLabel("Special Keys")
        .accessibilityHint("Send Esc, Win, Alt+Tab, Ctrl+Alt+Del, or function keys")
    }

    private var disconnectControl: some View {
        Menu {
            if let onEditControls {
                Button("Edit Controls", systemImage: "slider.horizontal.3") {
                    onTouchReveal()
                    onEditControls()
                }
            }
            if let onRestartAtCurrentSize {
                Button("Restart at This Size", systemImage: "arrow.clockwise") {
                    onTouchReveal()
                    onRestartAtCurrentSize()
                }
            }
            Button("Disconnect") {
                onDisconnect()
            }
            Button("Quit App on PC", role: .destructive) {
                onQuitAndDisconnect()
            }
        } label: {
            Image(systemName: "xmark.circle")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.red)
                .frame(width: 48, height: 48)
                .contentShape(Circle())
        } primaryAction: {
            onDisconnect()
        }
        .accessibilityLabel("Disconnect")
        .accessibilityHint(
            onRestartAtCurrentSize == nil
                ? "Tap to disconnect, or press and hold to quit the app on your PC"
                : "Tap to disconnect, or press and hold to restart the stream at this size or quit the app on your PC"
        )
    }
}

private struct RailGlassModifier: ViewModifier {
    let reduceTransparency: Bool

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(Color(.secondarySystemBackground), in: Capsule())
                .overlay(Capsule().strokeBorder(Color(.separator), lineWidth: 1))
        } else {
            content.glassEffect(.regular.interactive(), in: .capsule)
        }
    }
}
