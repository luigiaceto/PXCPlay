import SwiftUI
import PXCPlayKit

/// Pairs this Mac with a console using the PIN it shows under Settings → System → Remote Play → Link Device.
struct RegisterView: View {
    let target: RegisterTarget
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var pin = ""
    @State private var accountID = ""
    @State private var isPS5 = true
    @State private var working = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                Text("On the console: **Settings → System → Remote Play → Link Device**. The console must be on, not in rest mode.")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.store.accountID == nil {
                TextField("PSN account ID", text: $accountID, prompt: Text("base64, e.g. AbCdEfGhIjk="))
            }
            if target.host == nil {
                TextField("Console IP address", text: $address, prompt: Text("192.168.1.20"))
                Toggle("PlayStation 5", isOn: $isPS5)
            } else {
                LabeledContent("Console", value: "\(target.host!.name) (\(address))")
            }
            TextField("PIN", text: $pin, prompt: Text("8 digits"))
            if let error {
                Text(error).foregroundStyle(.red).font(.callout)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .disabled(working)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                if working { ProgressView().controlSize(.small) } else { Button("Register", action: register).disabled(!canRegister) }
            }
        }
        .onAppear {
            if let host = target.host {
                address = host.address
                isPS5 = host.isPS5
            }
        }
    }

    private var canRegister: Bool {
        !address.isEmpty && pin.filter(\.isNumber).count == 8 && (model.store.accountID != nil || !accountID.isEmpty)
    }

    private func register() {
        working = true
        error = nil
        Task {
            defer { working = false }
            do {
                if model.store.accountID == nil { try model.setAccountID(accountID) }
                try await model.register(host: address.trimmingCharacters(in: .whitespaces),
                                         pin: pin.filter(\.isNumber), ps5: isPS5)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
