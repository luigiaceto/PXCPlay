import AppKit
import PXCPlayKit

/// Minimal AppKit window hosting the video layer, so the CLI can show a stream without the app.
enum StreamWindow {
    /// Highest refresh rate of the main screen, in Hz.
    @MainActor static var displayRefresh: Int { NSScreen.main?.maximumFramesPerSecond ?? 60 }

    @MainActor
    static func run(layer: CALayer, title: String, onClose: @escaping @MainActor () -> Void) -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 720),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = title
        window.isReleasedWhenClosed = false
        window.collectionBehavior = .fullScreenPrimary
        window.contentView = VideoView(videoLayer: layer)

        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
            MainActor.assumeIsolated { onClose() }
        }

        window.center()
        window.makeKeyAndOrderFront(nil)
        app.activate()
        app.run()
        exit(0)
    }
}
