import SwiftUI

enum StreamDeckMode: String, CaseIterable, Identifiable, Equatable, Sendable {
    case gamepad
    case trackpad
    case keyboard

    var id: String { rawValue }

    var title: String {
        switch self {
        case .gamepad: return "Gamepad"
        case .trackpad: return "Trackpad"
        case .keyboard: return "Keyboard"
        }
    }
}

enum StreamDeckControl: Equatable, Sendable {
    case keyboard
    case trackpad
}

enum StreamDeckPolicy {
    static func mode(afterTapping control: StreamDeckControl, current: StreamDeckMode) -> StreamDeckMode {
        switch (control, current) {
        case (.keyboard, .keyboard), (.trackpad, .trackpad): return .gamepad
        case (.keyboard, _): return .keyboard
        case (.trackpad, _): return .trackpad
        }
    }

    static func mode(keyboardShown: Bool, current: StreamDeckMode) -> StreamDeckMode {
        if keyboardShown { return .keyboard }
        return current == .keyboard ? .gamepad : current
    }

    static func keyboardWanted(for mode: StreamDeckMode) -> Bool {
        mode == .keyboard
    }
}

struct StreamControlDeck<Gamepad: View, Trackpad: View>: View {
    @Binding var mode: StreamDeckMode
    @Binding var showSoftwareKeyboard: Bool
    var showsCornerToggle = false
    @ViewBuilder let gamepad: () -> Gamepad
    @ViewBuilder let trackpad: () -> Trackpad

    var body: some View {
        VStack(spacing: 0) {
            if showsCornerToggle {
                cornerToggle
            }

            switch mode {
            case .gamepad:
                gamepad()
            case .trackpad:
                trackpadSurface
            case .keyboard:
                keyboardSurface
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
