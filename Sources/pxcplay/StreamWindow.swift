import AppKit

/// Minimal AppKit window hosting the video layer, so the CLI can show a stream without the app.
enum StreamWindow {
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

        let view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = .black
        layer.frame = view.bounds
        layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        view.layer?.addSublayer(layer)
        window.contentView = view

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
