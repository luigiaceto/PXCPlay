import AVFoundation

/// Something that shows the stream: give it Annex B access units from the session's video thread.
public protocol VideoRenderer: AnyObject, Sendable {
    @MainActor var displayLayer: CALayer { get }
    /// Returns false when the frame can't be shown, so the session asks the console for a keyframe.
    func enqueue(_ frame: UnsafeRawBufferPointer) -> Bool
}

/// Hardware-decodes and displays the stream through AVSampleBufferDisplayLayer, showing frames as they arrive.
/// shortcut: fallback while MetalRenderer is new (no pacing, API deprecated in macOS 27); delete once Metal is proven.
public final class SampleBufferRenderer: VideoRenderer, @unchecked Sendable {
    @MainActor public var displayLayer: CALayer { layer }
    @MainActor private let layer: AVSampleBufferDisplayLayer
    private let renderer: AVSampleBufferVideoRenderer // thread-safe, unlike the layer
    private let builder: SampleBuilder

    @MainActor public init(hevc: Bool) {
        builder = SampleBuilder(hevc: hevc)
        layer = AVSampleBufferDisplayLayer()
        layer.videoGravity = .resizeAspect
        layer.backgroundColor = CGColor(gray: 0, alpha: 1)
        renderer = layer.sampleBufferRenderer
    }

    public func enqueue(_ frame: UnsafeRawBufferPointer) -> Bool {
        switch builder.build(frame) {
        case .noPicture: return true
        case .needKeyframe: return false
        case .sample(let sample, let newFormat):
            if newFormat { renderer.flush() }
            if renderer.status == .failed {
                renderer.flush()
                return false
            }
            renderer.enqueue(sample)
            return true
        }
    }
}
