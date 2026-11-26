import CoreVideo
import Metal
import QuartzCore
import os

/// Decodes with VideoToolbox and draws with Metal, paced by the display instead of by network arrival.
/// Each display refresh shows the oldest queued frame; a late frame repeats the previous one, and the
/// queue is capped so jitter is absorbed with at most `maxQueued` frames of extra latency.
public final class MetalRenderer: NSObject, VideoRenderer, CAMetalDisplayLinkDelegate, @unchecked Sendable {
    /// Frames allowed to wait for display; beyond this the oldest is dropped to bound latency.
    static let maxQueued = 2

    public struct PacingStats: Sendable, CustomStringConvertible {
        public var shown = 0
        /// Refreshes with no new frame (the previous one stayed on screen).
        public var repeated = 0
        /// Frames thrown away because the queue was full.
        public var dropped = 0
        public var description: String { "shown \(shown)  repeated \(repeated)  dropped \(dropped)" }
    }

    @MainActor public var displayLayer: CALayer { layer }
    @MainActor private let layer = CAMetalLayer()
    @MainActor private var displayLink: CAMetalDisplayLink?
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let textureCache: CVMetalTextureCache
    private let builder: SampleBuilder
    private let decoder = VideoDecoder()
    // CVPixelBuffer isn't Sendable; it's only handed from the video thread to the display under this lock
    private let pending = OSAllocatedUnfairLock(uncheckedState: (frames: [CVPixelBuffer](), stats: PacingStats()))
    private var hasShownFrame = false // main thread only

    @MainActor public init(hevc: Bool, fps: Int) throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw RendererError.noMetal
        }
        // compiled at runtime: SwiftPM can't build .metal files without Xcode
        let library = try device.makeLibrary(source: Self.shaders, options: nil)
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = library.makeFunction(name: "fullscreen_vertex")
        desc.fragmentFunction = library.makeFunction(name: "nv12_bt709_fragment")
        desc.colorAttachments[0].pixelFormat = .bgra8Unorm
        pipeline = try device.makeRenderPipelineState(descriptor: desc)

        var cache: CVMetalTextureCache?
        guard CVMetalTextureCacheCreate(nil, nil, device, nil, &cache) == kCVReturnSuccess, let cache else {
            throw RendererError.noMetal
        }
        textureCache = cache
        self.queue = queue
        builder = SampleBuilder(hevc: hevc)

        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.framebufferOnly = true
        layer.backgroundColor = CGColor(gray: 0, alpha: 1)
        super.init()

        let link = CAMetalDisplayLink(metalLayer: layer)
        let rate = Float(fps)
        link.preferredFrameRateRange = CAFrameRateRange(minimum: rate, maximum: rate, preferred: rate)
        link.delegate = self
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    public enum RendererError: Error { case noMetal }

    // MARK: Video thread

    public func enqueue(_ frame: UnsafeRawBufferPointer) -> Bool {
        switch builder.build(frame) {
        case .noPicture: return true
        case .needKeyframe: return false
        case .sample(let sample, _):
            guard let image = decoder.decode(sample) else { return false }
            pending.withLockUnchecked { p in
                p.frames.append(image)
                // the display link pauses while the window is hidden; don't pile up decoded frames meanwhile
                while p.frames.count > Self.maxQueued + 1 {
                    p.frames.removeFirst()
                    p.stats.dropped += 1
                }
            }
            return true
        }
    }

    public func takePacingStats() -> PacingStats {
        pending.withLockUnchecked { p in
            defer { p.stats = PacingStats() }
            return p.stats
        }
    }

    // MARK: Display (main thread)

    public func metalDisplayLink(_ link: CAMetalDisplayLink, needsUpdate update: CAMetalDisplayLink.Update) {
        MainActor.assumeIsolated {
            let size = CGSize(width: layer.bounds.width * layer.contentsScale, height: layer.bounds.height * layer.contentsScale)
            if size.width > 0, size.height > 0, layer.drawableSize != size { layer.drawableSize = size }
        }
        let image: CVPixelBuffer? = pending.withLockUnchecked { p in
            while p.frames.count > Self.maxQueued {
                p.frames.removeFirst()
                p.stats.dropped += 1
            }
            if p.frames.isEmpty {
                if hasShownFrame { p.stats.repeated += 1 }
                return nil
            }
            p.stats.shown += 1
            return p.frames.removeFirst()
        }
        guard let image else { return } // keep the last frame on screen
        hasShownFrame = true
        draw(image, to: update.drawable)
    }

    private func draw(_ image: CVPixelBuffer, to drawable: CAMetalDrawable) {
        guard let luma = texture(image, plane: 0, format: .r8Unorm),
              let chroma = texture(image, plane: 1, format: .rg8Unorm),
              let lumaTex = CVMetalTextureGetTexture(luma), let chromaTex = CVMetalTextureGetTexture(chroma),
              let cmd = queue.makeCommandBuffer()
        else { return }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        guard let enc = cmd.makeRenderCommandEncoder(descriptor: pass) else { return }

        // aspect fit
        let dw = Double(drawable.texture.width), dh = Double(drawable.texture.height)
        let vw = Double(CVPixelBufferGetWidth(image)), vh = Double(CVPixelBufferGetHeight(image))
        let scale = min(dw / vw, dh / vh)
        enc.setViewport(MTLViewport(originX: (dw - vw * scale) / 2, originY: (dh - vh * scale) / 2,
                                    width: vw * scale, height: vh * scale, znear: 0, zfar: 1))
        enc.setRenderPipelineState(pipeline)
        enc.setFragmentTexture(lumaTex, index: 0)
        enc.setFragmentTexture(chromaTex, index: 1)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()

        nonisolated(unsafe) let inUse = (luma, chroma, image) // only kept alive, never touched, until the GPU is done
        cmd.addCompletedHandler { _ in withExtendedLifetime(inUse) {} }
        cmd.present(drawable)
        cmd.commit()
    }

    private func texture(_ image: CVPixelBuffer, plane: Int, format: MTLPixelFormat) -> CVMetalTexture? {
        var tex: CVMetalTexture?
        let status = CVMetalTextureCacheCreateTextureFromImage(
            nil, textureCache, image, nil, format,
            CVPixelBufferGetWidthOfPlane(image, plane), CVPixelBufferGetHeightOfPlane(image, plane), plane, &tex)
        return status == kCVReturnSuccess ? tex : nil
    }

    // shortcut: assumes BT.709 limited range (PS5 SDR); read the pixel buffer's color attachments when adding HDR.
    private static let shaders = """
    #include <metal_stdlib>
    using namespace metal;

    struct VertexOut { float4 position [[position]]; float2 uv; };

    // one triangle covering the viewport; uv (0,0) is the top-left of the image
    vertex VertexOut fullscreen_vertex(uint id [[vertex_id]]) {
        float2 p = float2((id << 1) & 2, id & 2);
        VertexOut out;
        out.position = float4(p * 2.0 - 1.0, 0.0, 1.0);
        out.uv = float2(p.x, 1.0 - p.y);
        return out;
    }

    fragment float4 nv12_bt709_fragment(VertexOut in [[stage_in]],
                                        texture2d<float> luma [[texture(0)]],
                                        texture2d<float> chroma [[texture(1)]]) {
        constexpr sampler s(filter::linear, address::clamp_to_edge);
        float y = (luma.sample(s, in.uv).r - 16.0 / 255.0) * (255.0 / 219.0);
        float2 c = (chroma.sample(s, in.uv).rg - 128.0 / 255.0) * (255.0 / 224.0);
        float3 rgb = float3(y + 1.5748 * c.y,
                            y - 0.1873 * c.x - 0.4681 * c.y,
                            y + 1.8556 * c.x);
        return float4(saturate(rgb), 1.0);
    }
    """
}
