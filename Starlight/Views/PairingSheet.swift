import SwiftUI

struct PairingSheet: View {
    let host: Host
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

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
                        VStack(spacing: 10) {
                            Button {
                                controller.retry()
                            } label: {
                                Label("Try Again", systemImage: "arrow.clockwise")
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .buttonStyle(.borderedProminent)

                            Button {
                                controller.newPIN()
                            } label: {
                                Label("New PIN", systemImage: "number")
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .buttonStyle(.bordered)
                        }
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
                        controller.cancel()
                        dismiss()
                    } label: {
                        Label(
                            phase == .paired ? "Done" : "Cancel",
                            systemImage: phase == .paired ? "checkmark" : "xmark"
                        )
                    }
                }
            }
            .sensoryFeedback(.success, trigger: controller.successCount)
            .sensoryFeedback(.error, trigger: controller.errorCount)
            .onAppear {
                guard !hasStartedInitialAttempt else { return }
                hasStartedInitialAttempt = true
                if !ProcessInfo.processInfo.arguments.contains("-ui-screenshot") {
                    controller.start()
                }
            }
            .onChange(of: scenePhase) { _, newPhase in
                controller.setSceneActive(newPhase == .active)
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
}
