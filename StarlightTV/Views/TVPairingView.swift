import StarlightCore
import SwiftUI

struct TVPairingView: View {
    let host: Host
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    @State private var controller: PairingAttemptController

    init(host: Host, model: AppModel) {
        self.host = host
        self.model = model
        let pairingService = model.pairingService
        _controller = State(initialValue: PairingAttemptController(
            host: host,
            pair: { target, pin in
                try await pairingService.pair(host: target, pin: pin)
            },
            onPaired: { outcome in
                model.completePairing(for: host.id, outcome: outcome)
            }
        ))
    }

    var body: some View {
        VStack(spacing: 36) {
            VStack(spacing: 12) {
                Text("Pair with \(host.name)")
                    .font(.largeTitle.weight(.bold))
                Text("Enter this PIN in Sunshine or Apollo on \(host.displayAddress).")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 780)
            }

            HStack(spacing: 24) {
                ForEach(Array(controller.pin.enumerated()), id: \.offset) { _, ch in
                    Text(String(ch))
                        .font(.system(size: 84, weight: .bold, design: .monospaced))
                        .frame(width: 120, height: 148)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Pairing PIN \(controller.pin)")
            .accessibilityIdentifier("tv-pairing-pin")

            switch controller.phase {
            case .waitingForHost:
                HStack(spacing: 16) {
                    ProgressView()
                    Text("Waiting for \(host.name)...")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }

            case .paired:
                Label("Paired with \(host.name)", systemImage: "checkmark.circle.fill")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.green)

            case .failed(let message):
                VStack(spacing: 20) {
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 860)

                    HStack(spacing: 24) {
                        Button("Try Again") {
                            controller.retry()
                        }
                        .buttonStyle(.borderedProminent)

                        Button("New PIN") {
                            controller.newPIN()
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }

            Button("Cancel", role: .cancel) {
                controller.cancel()
                dismiss()
            }
            .accessibilityIdentifier("tv-pairing-cancel")
        }
        .padding(80)
        .onAppear {
            controller.setSceneActive(scenePhase == .active)
            if !model.demoMode {
                controller.start()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            controller.setSceneActive(phase == .active)
        }
        .onChange(of: controller.phase) { _, phase in
            if case .paired = phase {
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(700))
                    dismiss()
                }
            }
        }
        .onDisappear {
            controller.cancel()
        }
    }
}
