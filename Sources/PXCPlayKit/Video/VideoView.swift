import AppKit

/// Black view that keeps a video layer filling it at the screen's pixel density.
public final class VideoView: NSView {
    public var videoLayer: CALayer? {
        didSet {
            oldValue?.removeFromSuperlayer()
            guard let videoLayer else { return }
            videoLayer.frame = bounds
            videoLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            videoLayer.contentsScale = window?.backingScaleFactor ?? 2
            layer?.addSublayer(videoLayer)
        }
    }

    public init(videoLayer: CALayer? = nil) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = .black
        defer { self.videoLayer = videoLayer } // defer so didSet runs
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Shape the window takes so the video fills it without black bars (PS Remote Play streams are 16:9).
    public static let aspectRatio = NSSize(width: 16, height: 9)

    // Lock the window to the video's shape, also when the user resizes it. SwiftUI restores the last window size,
    // so also fix the current height (keeping width and top edge) the first time the view appears.
    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window, window.contentAspectRatio != Self.aspectRatio else { return }
        window.contentAspectRatio = Self.aspectRatio
        guard !window.styleMask.contains(.fullScreen) else { return }
        var frame = window.frame
        let content = window.contentRect(forFrameRect: frame)
        let height = (content.width * Self.aspectRatio.height / Self.aspectRatio.width).rounded()
        frame.origin.y += content.height - height
        frame.size.height += height - content.height
        window.setFrame(frame, display: true)
    }

    // sublayers don't inherit the Retina scale; Metal would otherwise render at half resolution
    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        videoLayer?.contentsScale = window?.backingScaleFactor ?? 2
    }
}
