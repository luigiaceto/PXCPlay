import SwiftUI

/// The app's Settings window (⌘,). Changes apply to the next stream.
struct SettingsView: View {
    typealias Key = StreamSettings.Key
    @Environment(AppModel.self) private var model
    @AppStorage(Key.resolution) private var resolution = 1080
    @AppStorage(Key.fps) private var fps = 60
    @AppStorage(Key.bitrate) private var bitrate = 15_000
    @AppStorage(Key.hevc) private var hevc = true
    @AppStorage(Key.upscale) private var upscale = true
    @AppStorage(Key.frameGeneration) private var frameGeneration = false
    @State private var accountID = ""
    @State private var accountError: String?

    var body: some View {
        Form {
            Section("Video") {
                Picker("Resolution", selection: $resolution) {
                    Text("720p").tag(720)
                    Text("1080p").tag(1080)
                }
                Picker("Frame rate", selection: $fps) {
                    Text("30 fps").tag(30)
                    Text("60 fps").tag(60)
                }
                LabeledContent("Bitrate") {
                    HStack {
                        Slider(value: Binding(get: { Double(bitrate) }, set: { bitrate = Int($0) }), in: 5_000...50_000, step: 1_000)
                        Text("\(bitrate / 1000) Mbit/s").monospacedDigit().frame(width: 80, alignment: .trailing)
                    }
                }
                Toggle("HEVC (PS5)", isOn: $hevc)
            }
            Section {
                Toggle("Upscaling (MetalFX)", isOn: $upscale)
                Toggle("Frame generation", isOn: $frameGeneration)
            } header: {
                Text("Image")
            } footer: {
                Text("Frame generation doubles games running at up to half your display's refresh rate (e.g. 30 → 60 fps), adding about 40 ms of latency.")
                    .foregroundStyle(.secondary)
            }
            Section("PlayStation Network") {
                TextField("Account ID", text: $accountID, prompt: Text("base64, e.g. AbCdEfGhIjk="))
                    .onSubmit(saveAccount)
                if let accountError { Text(accountError).foregroundStyle(.red) }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .onAppear { accountID = model.store.accountID ?? "" }
        .onDisappear(perform: saveAccount)
    }

    private func saveAccount() {
        guard accountID != (model.store.accountID ?? ""), !accountID.isEmpty else { return }
        do {
            try model.setAccountID(accountID)
            accountError = nil
        } catch {
            accountError = error.localizedDescription
        }
    }
}
