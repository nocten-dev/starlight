import GameController
import SwiftUI
import UIKit

struct SoftwareKeyboardBridge: UIViewRepresentable {
    @Binding var isPresented: Bool

    func makeUIView(context: Context) -> KeyInputBridgeView {
        let view = KeyInputBridgeView()
        view.onDismiss = { [weak coordinator = context.coordinator] in
            coordinator?.dismiss()
        }
        return view
    }

    func updateUIView(_ uiView: KeyInputBridgeView, context: Context) {
        context.coordinator.parent = self
        if isPresented && !uiView.isFirstResponder {
            DispatchQueue.main.async {
                _ = uiView.becomeFirstResponder()
            }
        } else if !isPresented && uiView.isFirstResponder {
            DispatchQueue.main.async {
                _ = uiView.resignFirstResponder()
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    @MainActor
    final class Coordinator {
        var parent: SoftwareKeyboardBridge

        init(parent: SoftwareKeyboardBridge) {
            self.parent = parent
        }

        func dismiss() {
            if parent.isPresented {
                parent.isPresented = false
            }
        }
    }
}

final class KeyInputBridgeView: UIView, UIKeyInput {
    var onDismiss: (() -> Void)?

    var hasText: Bool { true }
    override var canBecomeFirstResponder: Bool { true }

    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var spellCheckingType: UITextSpellCheckingType = .no

    func insertText(_ text: String) {
        guard GCKeyboard.coalesced == nil else { return }
        if text == "\n" {
            sendVK(0x0D)
            return
        }
        let utf8 = Array(text.utf8)
        guard !utf8.isEmpty else { return }
        _ = text.withCString { ptr in
            LiSendUtf8TextEvent(ptr, UInt32(utf8.count))
        }
    }

    func deleteBackward() {
        guard GCKeyboard.coalesced == nil else { return }
        sendVK(0x08)
    }

    override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        onDismiss?()
        return result
    }

    private func sendVK(_ vk: Int16) {
        LiSendKeyboardEvent(vk, CChar(KEY_ACTION_DOWN), 0)
        LiSendKeyboardEvent(vk, CChar(KEY_ACTION_UP), 0)
    }
}
