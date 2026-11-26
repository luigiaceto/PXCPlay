import AppKit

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
        window.contentAspectRatio = NSSize(width: 16, height: 9)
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

/// Black view that keeps the video layer filling it at the screen's pixel density.
private final class VideoView: NSView {
    private let videoLayer: CALayer

    init(videoLayer: CALayer) {
        self.videoLayer = videoLayer
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = .black
        videoLayer.frame = bounds
        videoLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        layer?.addSublayer(videoLayer)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // sublayers don't inherit the Retina scale; Metal would otherwise render at half resolution
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        videoLayer.contentsScale = window?.backingScaleFactor ?? 2
    }
}
