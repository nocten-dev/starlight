import SwiftUI

struct StreamControlDeck<Gamepad: View, Trackpad: View>: View {
    @Binding var mode: StreamDeckMode
    @Binding var showSoftwareKeyboard: Bool
    var stats: StreamStats = StreamStats()
    var availableModes: [StreamDeckMode] = [.gamepad, .trackpad, .stats, .keyboard]
    var showsCornerToggle = false
    @ViewBuilder let gamepad: () -> Gamepad
    @ViewBuilder let trackpad: () -> Trackpad

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                if showsCornerToggle {
                    cornerToggle
                }

                switch mode {
                case .gamepad:
                    gamepad()
                case .trackpad:
                    trackpadSurface
                        .padding(.bottom, availableModes.isEmpty ? 0 : 54)
                case .stats:
                    statsSurface
                        .padding(.bottom, availableModes.isEmpty ? 0 : 54)
                case .keyboard:
                    keyboardSurface
                        .padding(.bottom, availableModes.isEmpty ? 0 : 54)
                case .none:
                    EmptyView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if !availableModes.isEmpty {
                StreamDeckSwitcher(modes: availableModes, selection: $mode)
                    .padding(.bottom, 12)
            }
        }
    }

    private var cornerToggle: some View {
        HStack(spacing: 4) {
            Spacer(minLength: 0)
            cornerButton(.keyboard, symbol: "keyboard", title: mode == .keyboard ? "Use Gamepad" : "Use Keyboard")
            cornerButton(.trackpad, symbol: "rectangle.and.hand.point.up.left", title: mode == .trackpad ? "Use Gamepad" : "Use Trackpad")
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .frame(height: 44)
    }

    private func cornerButton(_ control: StreamDeckControl, symbol: String, title: String) -> some View {
        let active = (control == .keyboard && mode == .keyboard) || (control == .trackpad && mode == .trackpad)
        return Button {
            mode = StreamDeckPolicy.mode(afterTapping: control, current: mode)
        } label: {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(active ? Color.accentColor : Color.white.opacity(0.8))
                .frame(width: 40, height: 40)
                .background(Circle().fill(Color.white.opacity(active ? 0.18 : 0.08)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private var trackpadSurface: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 20)
                .fill(Color.white.opacity(0.08))
                .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Color.white.opacity(0.25), lineWidth: 1))
            Text("Drag to move, tap to click, two fingers to scroll or right click")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(24)
                .allowsHitTesting(false)
            trackpad()
        }
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
    }

    private var statsSurface: some View {
        ScrollView {
            StreamDeckStatsPanel(stats: stats, compact: false)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var keyboardSurface: some View {
        VStack(spacing: 12) {
            Spacer(minLength: 0)
            Image(systemName: showSoftwareKeyboard ? "keyboard.fill" : "keyboard")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(showSoftwareKeyboard ? "Typing goes to the PC" : "Keyboard hidden")
                .font(.footnote)
                .foregroundStyle(.secondary)
            if !showSoftwareKeyboard {
                Button("Show Keyboard") {
                    showSoftwareKeyboard = true
                }
                .buttonStyle(.borderedProminent)
                .frame(minHeight: 44)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
    }
}
