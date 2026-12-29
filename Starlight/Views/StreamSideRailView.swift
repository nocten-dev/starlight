import SwiftUI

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
    var wholeScreen: Bool?
    var onToggleWholeScreen: (() -> Void)?
    var onHide: (() -> Void)?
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
                    if let onHide {
                        railButton(title: "Hide Rail", symbol: "chevron.right", isActive: false) {
                            onHide()
                        }
                        .accessibilityHint("Swipe in from the right edge to bring it back")
                    }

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
            if let onToggleWholeScreen, let wholeScreen {
                Button(
                    wholeScreen ? "Split Picture and Controls" : "Use the Whole Screen",
                    systemImage: wholeScreen ? "rectangle.split.1x2" : "rectangle.expand.vertical"
                ) {
                    onTouchReveal()
                    onToggleWholeScreen()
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
