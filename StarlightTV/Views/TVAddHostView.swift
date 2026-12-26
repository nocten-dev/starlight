import StarlightCore
import SwiftUI

struct TVAddHostView: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var address = ""
    @State private var customName = ""
    @State private var portText = "47989"
    @State private var isSubmitting = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Host Address") {
                    TextField("IP address or hostname (e.g. 10.0.0.10)", text: $address)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("tv-add-host-address")

                    TextField("Display Name (Optional)", text: $customName)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("tv-add-host-name")

                    TextField("HTTP Port", text: $portText)
                        .keyboardType(.numberPad)
                        .accessibilityIdentifier("tv-add-host-port")
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    Button {
                        Task { await submit() }
                    } label: {
                        HStack {
                            Spacer()
                            if isSubmitting {
                                ProgressView()
                            } else {
                                Text("Add PC")
                                    .fontWeight(.semibold)
                            }
                            Spacer()
                        }
                    }
                    .disabled(isSubmitting || address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("tv-add-host-submit")

                    Button("Cancel", role: .cancel) {
                        dismiss()
                    }
                    .accessibilityIdentifier("tv-add-host-cancel")
                }
            }
            .navigationTitle("Add PC")
        }
    }

    private func submit() async {
        errorMessage = nil
        let port = Int(portText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 47989
        isSubmitting = true
        defer { isSubmitting = false }

        do {
            let added = try await model.addHost(
                address: address,
                httpPort: port,
                customName: customName.isEmpty ? nil : customName
            )
            dismiss()
            if !added.isPaired && added.state == .online {
                model.pairingTargetHost = added
            }
        } catch let error as StreamError {
            errorMessage = error.localizedDescription
        } catch {
            errorMessage = "Could not add that host. Check the address and port."
        }
    }
}
