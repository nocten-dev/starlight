import StarlightCore
import SwiftUI

struct MacPairingSheet: View {
    let host: Host
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var controller: PairingAttemptController
    @State private var hasStartedInitialAttempt = false

    init(host: Host, model: AppModel) {
        self.host = host
        self.model = model
        let service = model.pairingService
        _controller = State(initialValue: PairingAttemptController(
            host: host,
            pair: { host, pin in
                try await BackgroundExecution.run("pairing") {
                    try await service.pair(host: host, pin: pin)
                }
            },
            onPaired: { [weak model] outcome in
                model?.completePairing(for: host.id, outcome: outcome)
            }
        ))
    }

    private var phase: PairingAttemptController.Phase { controller.phase }
    private var pin: String { controller.pin }

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: symbolName)
                .font(.system(size: 36))
                .foregroundStyle(symbolColor)
                .accessibilityHidden(true)

            VStack(spacing: 6) {
                Text("Pair with \(host.name)")
                    .font(.title2.bold())
                Text("Enter this 4-digit PIN in Sunshine or Moonshine on your PC to authorize this Mac.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            HStack(spacing: 12) {
                ForEach(Array(Array(pin).enumerated()), id: \.offset) { _, digit in
                    Text(String(digit))
                        .font(.system(size: 28, weight: .semibold, design: .rounded).monospacedDigit())
                        .frame(width: 52, height: 60)
                        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
                        )
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Pairing PIN")
            .accessibilityValue(pin.map(String.init).joined(separator: " "))

            statusSection

            HStack {
                Button(phase == .paired ? "Done" : "Cancel", role: .cancel) {
                    controller.cancel()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                if case .failed = phase {
                    Button("New PIN") {
                        controller.newPIN()
                    }
                    Button("Try Again") {
                        controller.retry()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(24)
        .frame(width: 420)
        .onAppear {
            guard !hasStartedInitialAttempt else { return }
            hasStartedInitialAttempt = true
            if !ProcessInfo.processInfo.arguments.contains("-ui-screenshot") {
                controller.start()
            }
        }
        .onChange(of: controller.phase) { _, newPhase in
            guard newPhase == .paired else { return }
            Task {
                try? await Task.sleep(for: .milliseconds(900))
                dismiss()
            }
        }
        .onDisappear {
            controller.cancel()
        }
    }

    @ViewBuilder
    private var statusSection: some View {
        switch phase {
        case .waitingForHost:
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("Waiting for \(host.name)...")
                    .foregroundStyle(.secondary)
            }
        case .paired:
            Label("Paired successfully", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .multilineTextAlignment(.center)
        }
    }

    private var symbolName: String {
        switch phase {
        case .waitingForHost: return "lock.shield"
        case .paired: return "checkmark.shield.fill"
        case .failed: return "exclamationmark.shield"
        }
    }

    private var symbolColor: Color {
        switch phase {
        case .waitingForHost: return .accentColor
        case .paired: return .green
        case .failed: return .red
        }
    }
}
