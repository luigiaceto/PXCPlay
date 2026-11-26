import SwiftUI

@main
struct PXCPlayApp: App {
    @State private var model = AppModel()
    @AppStorage(StreamSettings.Key.showStats) private var showStats = false

    init() { UserDefaults.standard.register(defaults: StreamSettings.defaults) }

    var body: some Scene {
        Window("PXCPlay", id: "consoles") {
            ConsoleListView()
                .environment(model)
        }
        .defaultSize(width: 560, height: 440)

        // one window per console being played, keyed by its MAC
        WindowGroup("Stream", id: "stream", for: String.self) { $mac in
            if let mac, let console = model.console(mac: mac) {
                StreamScreen(console: model.current(console))
                    .environment(model)
            }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 720)
        .commands {
            CommandMenu("Stream") {
                Toggle("Show Statistics", isOn: $showStats)
                    .keyboardShortcut("i")
            }
        }

        Settings {
            SettingsView()
                .environment(model)
        }
    }
}
