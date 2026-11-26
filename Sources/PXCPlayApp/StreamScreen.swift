import AppKit
import SwiftUI
import PXCPlayKit

/// The play window: video, connection status and optional statistics. Closing it ends the session.
struct StreamScreen: View {
    let console: RegisteredConsole
    @Environment(AppModel.self) private var model
    @Environment(\.dismissWindow) private var dismissWindow
    @AppStorage(StreamSettings.Key.showStats) private var showStats = false
    @State private var screen = StreamScreenModel()

    var body: some View {
        ZStack(alignment: .topLeading) {
            VideoLayer(layer: screen.layer)
                .ignoresSafeArea() // fill the whole 16:9 window, under the title bar buttons
            if let status = screen.status {
                VStack(spacing: 12) {
                    ProgressView()
                    Text(status)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if showStats, !screen.statsLine.isEmpty {
                Text(screen.statsLine)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.white)
                    .padding(6)
                    .background(.black.opacity(0.6), in: .rect(cornerRadius: 6))
                    .padding(8) // inside the safe area, so below the window buttons
            }
        }
        .background(.black)
        .navigationTitle(console.nickname)
        .task {
            screen.start(console: console, accountID: model.store.accountID) { message in
                if let message { model.errorMessage = message }
                dismissWindow(id: "stream", value: console.mac)
            }
        }
        .onDisappear { screen.stop() }
    }
}

@MainActor @Observable
final class StreamScreenModel {
    private(set) var layer: CALayer?
    private(set) var status: String? = "Connecting…"
    private(set) var statsLine = ""
    @ObservationIgnored private var stream: RemotePlayStream?
    @ObservationIgnored private var statsTask: Task<Void, Never>?

    /// `onEnd` receives an error message, or nil when the session ended normally.
    func start(console: RegisteredConsole, accountID: String?, onEnd: @escaping @MainActor (String?) -> Void) {
        let refresh = NSScreen.main?.maximumFramesPerSecond ?? 60
        do {
            let stream = try RemotePlayStream(console: console, accountID: accountID,
                                              options: StreamSettings.options(displayRefresh: refresh)) { [weak self] event in
                switch event {
                case .connected:
                    self?.status = nil
                case .loginPINRequested:
                    self?.stop()
                    onEnd("The console asks for the user's login passcode, which PXCPlay doesn't support yet. Turn it off on the PS5 user.")
                case .ended(let reason, let isError):
                    self?.stream = nil
                    onEnd(isError ? reason : nil)
                case .controllerConnected, .controllerDisconnected:
                    break
                }
            }
            layer = stream.displayLayer
            try stream.start()
            self.stream = stream
            statsTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    guard let self, let stream = self.stream else { return }
                    self.statsLine = stream.takeStatsLine()
                }
            }
        } catch {
            onEnd("Couldn't start the stream: \(error)")
        }
    }

    func stop() {
        statsTask?.cancel()
        stream?.stop() // the session ends in the background; the console is released cleanly
    }
}

/// Hosts the renderer's CALayer in SwiftUI.
private struct VideoLayer: NSViewRepresentable {
    let layer: CALayer?

    func makeNSView(context: Context) -> VideoView { VideoView(videoLayer: layer) }

    func updateNSView(_ view: VideoView, context: Context) {
        if view.videoLayer !== layer { view.videoLayer = layer }
    }
}
