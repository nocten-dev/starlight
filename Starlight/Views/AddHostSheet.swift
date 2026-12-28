import SwiftUI

struct AddHostSheet: View {
    @Bindable var model: AppModel
    var windowID: UUID? = nil
    var onHostAdded: (Host) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss

    @State private var address = ""
    @State private var portText = "47989"
    @State private var displayName = ""
    @State private var isAdding = false
    @State private var validationError: String?
    @State private var errorTrigger = 0

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("IP address or hostname", text: $address)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .submitLabel(.done)
                        .accessibilityLabel("Host IP address or hostname")

                    TextField("Name (optional)", text: $displayName)
                        .accessibilityLabel("Optional display name")
                } header: {
                    Text("Host")
                } footer: {
                    Text("Enter the IP address or .local hostname of a PC running Sunshine or Moonshine.")
                }

                Section {
                    LabeledContent("Port") {
                        TextField("47989", text: $portText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .accessibilityLabel("Host HTTP port")
                    }
                } header: {
                    Text("Connection")
                } footer: {
                    Text("Default GameStream HTTP port is 47989.")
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
                                            .foregroundStyle(.primary)
                                        Text(host.address)
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "arrow.up.left")
                                        .foregroundStyle(.secondary)
                                }
                                .frame(minHeight: 44)
                            }
                            .accessibilityLabel("Use discovered host \(host.name) at \(host.address)")
                        }
                    }
                }
            }
            .navigationTitle("Add Host")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .cancel) {
                        dismiss()
                    } label: {
                        Label("Cancel", systemImage: "xmark")
                    }
                }

                ToolbarItem(placement: .confirmationAction) {
                    if isAdding {
                        ProgressView()
                            .accessibilityLabel("Checking host")
                    } else {
                        Button {
                            Task { await submit() }
                        } label: {
                            Label("Add", systemImage: "checkmark")
                        }
                        .disabled(address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .sensoryFeedback(.error, trigger: errorTrigger)
        }
    }

    private func submit() async {
        validationError = nil
        let trimmedAddress = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedAddress.isEmpty else {
            validationError = "Enter an IP address or hostname."
            errorTrigger += 1
            return
        }
        guard let port = Int(portText.trimmingCharacters(in: .whitespacesAndNewlines)),
              port > 0, port <= 65535 else {
            validationError = "Port must be between 1 and 65535."
            errorTrigger += 1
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
            onHostAdded(added)
            dismiss()
            if !added.isPaired && added.state == .online {
                model.presentPairing(for: added, in: windowID)
            }
        } catch let error as StreamError {
            validationError = error.localizedDescription
            errorTrigger += 1
        } catch {
            validationError = "Could not add host."
            errorTrigger += 1
        }
    }
}
