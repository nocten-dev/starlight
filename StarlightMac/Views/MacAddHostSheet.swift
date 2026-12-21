import StarlightCore
import SwiftUI

struct MacAddHostSheet: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var address = ""
    @State private var portText = "47989"
    @State private var displayName = ""
    @State private var isAdding = false
    @State private var validationError: String?

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Host") {
                    TextField("IP address or hostname", text: $address)
                        .autocorrectionDisabled()
                    TextField("Name (optional)", text: $displayName)
                }

                Section("Connection") {
                    TextField("Port", text: $portText)
                }

                if let validationError {
                    Section {
                        Label(validationError, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                    }
                }

                let nearby = model.undiscoveredNearbyHosts()
                if !nearby.isEmpty {
                    Section("Discovered Nearby") {
                        ForEach(nearby) { host in
                            Button {
                                address = host.address
                                portText = String(host.port)
                                displayName = host.name
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(host.name)
                                            .font(.headline)
                                        Text(host.address)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "arrow.up.left")
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                Button("Cancel", role: .cancel) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                if isAdding {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Button("Add Host") {
                        Task { await submit() }
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(16)
        }
        .frame(width: 440)
    }

    private func submit() async {
        validationError = nil
        let trimmedAddress = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedAddress.isEmpty else {
            validationError = "Enter an IP address or hostname."
            return
        }
        guard let port = Int(portText.trimmingCharacters(in: .whitespacesAndNewlines)),
              port > 0, port <= 65535 else {
            validationError = "Port must be between 1 and 65535."
            return
        }

        isAdding = true
        defer { isAdding = false }

        do {
            let added = try await model.addHost(
                address: trimmedAddress,
                httpPort: port,
                customName: displayName
            )
            dismiss()
            if !added.isPaired && added.state == .online {
                model.pairingTargetHost = added
            }
        } catch let error as StreamError {
            validationError = error.localizedDescription
        } catch {
            validationError = "Could not add host."
        }
    }
}
