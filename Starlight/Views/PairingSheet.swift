import SwiftUI

struct PairingSheet: View {
    let host: Host
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var pin: String = PairingCrypto.generatePIN()
    @State private var phase: PairingPhase = .waitingForHost
    @State private var pairingTask: Task<Void, Never>?
    @State private var hasStartedInitialAttempt = false
    @State private var successFeedbackTrigger = 0
    @State private var errorFeedbackTrigger = 0

    enum PairingPhase: Equatable {
        case waitingForHost
        case paired
        case failed(String)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    Image(systemName: symbolName)
                        .font(.largeTitle)
                        .imageScale(.large)
                        .foregroundStyle(symbolColor)
                        .padding(.top, 12)
                        .accessibilityHidden(true)

                    VStack(spacing: 8) {
                        Text("Pair with \(host.name)")
                            .font(.title2.bold())
                            .multilineTextAlignment(.center)

                        Text("Enter this 4-digit PIN in Sunshine or Moonshine on your PC to authorize this device.")
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }

                    pinDisplay
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Pairing PIN")
                        .accessibilityValue(pin.map(String.init).joined(separator: " "))

                    statusSection

                    if case .failed = phase {
                        Button {
                            restartPairing()
                        } label: {
                            Label("Generate New PIN", systemImage: "arrow.clockwise")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
            }
            .navigationTitle("Pair Host")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(phase == .waitingForHost)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .cancel) {
                        cancelAndDismiss()
                    } label: {
                        Label(
                            phase == .paired ? "Done" : "Cancel",
                            systemImage: phase == .paired ? "checkmark" : "xmark"
                        )
                    }
                }
            }
            .sensoryFeedback(.success, trigger: successFeedbackTrigger)
            .sensoryFeedback(.error, trigger: errorFeedbackTrigger)
            .onAppear {
                guard !hasStartedInitialAttempt else { return }
                hasStartedInitialAttempt = true
                if !ProcessInfo.processInfo.arguments.contains("-ui-screenshot") {
                    startPairing()
                }
            }
            .onDisappear {
                pairingTask?.cancel()
                pairingTask = nil
            }
        }
    }

    private var pinDisplay: some View {
        let digits = Array(pin)
        return HStack(spacing: 12) {
            ForEach(Array(digits.enumerated()), id: \.offset) { _, digit in
                Text(String(digit))
                    .font(.largeTitle.weight(.semibold).monospacedDigit())
                    .frame(minWidth: 48, minHeight: 60)
                    .padding(.horizontal, 4)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(Color(.separator), lineWidth: 1)
                    )
            }
        }
        .minimumScaleFactor(0.6)
    }

    @ViewBuilder
    private var statusSection: some View {
        switch phase {
        case .waitingForHost:
            HStack(spacing: 10) {
                ProgressView()
                Text("Waiting for \(host.name)…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(minHeight: 44)
        case .paired:
            Label("Paired successfully", systemImage: "checkmark.circle.fill")
                .font(.headline)
                .foregroundStyle(.green)
                .frame(minHeight: 44)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline)
                .foregroundStyle(.red)
                .multilineTextAlignment(.center)
                .frame(minHeight: 44)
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

    private func startPairing() {
        guard pairingTask == nil else { return }
        phase = .waitingForHost
        let currentPin = pin
        let currentHost = host

        pairingTask = Task {
            defer { pairingTask = nil }
            do {
                let outcome = try await model.pairingService.pair(host: currentHost, pin: currentPin)
                guard !Task.isCancelled else { return }
                model.completePairing(for: currentHost.id, outcome: outcome)
                phase = .paired
                successFeedbackTrigger += 1
                try? await Task.sleep(for: .milliseconds(900))
                if !Task.isCancelled {
                    dismiss()
                }
            } catch let error as StreamError {
                guard !Task.isCancelled else { return }
                if error == .cancelled { return }
                phase = .failed(error.localizedDescription)
                errorFeedbackTrigger += 1
            } catch {
                guard !Task.isCancelled else { return }
                phase = .failed("Pairing failed. Check that the host is reachable and try again.")
                errorFeedbackTrigger += 1
            }
        }
    }

    private func restartPairing() {
        guard pairingTask == nil else { return }
        pin = PairingCrypto.generatePIN()
        startPairing()
    }

    private func cancelAndDismiss() {
        pairingTask?.cancel()
        pairingTask = nil
        dismiss()
    }
}
