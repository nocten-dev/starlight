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

enum StreamDeckPolicy {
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
    @ViewBuilder let gamepad: () -> Gamepad
    @ViewBuilder let trackpad: () -> Trackpad

    var body: some View {
        VStack(spacing: 10) {
            Picker("Input", selection: $mode) {
                ForEach(StreamDeckMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.top, 10)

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
