import CoreVideo
import Metal
import MetalFX
import QuartzCore
import os

/// Decodes with VideoToolbox and draws with Metal, paced by the display instead of by network arrival.
/// Each display refresh shows the oldest queued frame; a late frame repeats the previous one, and the
/// queue is capped so jitter is absorbed with at most `maxQueued` frames of extra latency.
/// With `upscale`, frames are converted to RGB at stream resolution and enlarged to the window's pixel size by
/// MetalFX's spatial scaler instead of plain bilinear filtering.
/// With frame generation, when the game runs at about half the display rate (see `FrameCadence`), a
/// VideoToolbox-interpolated frame is inserted between every two distinct frames, doubling the frames shown.
public final class MetalRenderer: NSObject, VideoRenderer, CAMetalDisplayLinkDelegate, @unchecked Sendable {
    /// Frames allowed to wait for display; beyond this the oldest is dropped to bound latency.
    static let maxQueued = 2

    public struct PacingStats: Sendable, CustomStringConvertible {
        public var shown = 0
        /// Refreshes with no new frame (the previous one stayed on screen).
        public var repeated = 0
        /// Frames thrown away because the queue was full.
        public var dropped = 0
        /// Frames that repeated the previous image (dropped when frame generation is on).
        public var duplicates = 0
        /// Generated in-between frames, and the slowest one to compute.
        public var interpolated = 0
        public var maxInterpolationMs = 0.0
        /// How the last frame reached the screen, e.g. "MetalFX 1920×1080→3024×1701".
        public var scaling = ""
        public var description: String {
            let gen = interpolated > 0 || duplicates > 0
                ? String(format: "  duplicates %d  interpolated %d (max %.1f ms)", duplicates, interpolated, maxInterpolationMs) : ""
            return "shown \(shown)  repeated \(repeated)  dropped \(dropped)\(gen)  \(scaling)"
        }
    }

    @MainActor public var displayLayer: CALayer { layer }
    @MainActor private let layer = CAMetalLayer()
    @MainActor private var displayLink: CAMetalDisplayLink?
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState     // NV12 → RGB
    private let copyPipeline: MTLRenderPipelineState // RGB texture → screen
    private let textureCache: CVMetalTextureCache
    private let builder: SampleBuilder
    private let decoder = VideoDecoder()
    // CVPixelBuffer isn't Sendable; it's only handed from the video thread to the display under this lock
    private let pending = OSAllocatedUnfairLock(uncheckedState: (frames: [CVPixelBuffer](), stats: PacingStats()))
    private var hasShownFrame = false // main thread only
    private let upscale: Bool
    private var upscaler: Upscaler?   // main thread only; rebuilt when stream or window size changes
    private let interpolator: FrameInterpolator?
    // video thread only
    private var cadence: FrameCadence
    private var lastDecoded: CVPixelBuffer?    // to spot repeated frames
    private var previousDistinct: CVPixelBuffer? // to interpolate from
    private let queueLimit: Int
    /// True when frame generation was requested and VideoToolbox supports it on this Mac.
    public let frameGenerationActive: Bool

    /// - Parameter displayRefresh: the screen's maximum refresh rate (e.g. `NSScreen.maximumFramesPerSecond`).
    @MainActor public init(hevc: Bool, fps: Int, upscale: Bool = true, frameGeneration: Bool = false, displayRefresh: Int = 60) throws {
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
        desc.fragmentFunction = library.makeFunction(name: "copy_fragment")
        copyPipeline = try device.makeRenderPipelineState(descriptor: desc)
        self.device = device
        self.upscale = upscale && MTLFXSpatialScalerDescriptor.supportsDevice(device)

        var cache: CVMetalTextureCache?
        guard CVMetalTextureCacheCreate(nil, nil, device, nil, &cache) == kCVReturnSuccess, let cache else {
            throw RendererError.noMetal
        }
        textureCache = cache
        self.queue = queue
        builder = SampleBuilder(hevc: hevc)
        frameGenerationActive = frameGeneration && FrameInterpolator.isSupported
        interpolator = frameGenerationActive ? FrameInterpolator() : nil
        cadence = FrameCadence(displayRefresh: displayRefresh)
        queueLimit = Self.maxQueued * (frameGenerationActive ? 2 : 1)

        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.framebufferOnly = true
        layer.backgroundColor = CGColor(gray: 0, alpha: 1)
        super.init()

        let link = CAMetalDisplayLink(metalLayer: layer)
        // with frame generation, up to twice the stream rate but never beyond the display
        let rate = Float(frameGenerationActive ? min(fps * 2, displayRefresh) : fps)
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
            var show = [image]
            var duplicate = false, interpolationMs: Double?
            if let interpolator {
                duplicate = lastDecoded.map { FrameCompare.isDuplicate($0, image) } ?? false
                lastDecoded = image
                let now = Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000
                switch cadence.next(isDuplicate: duplicate, at: now) {
                case .drop:
                    show = []
                case .show:
                    break
                case .interpolateThenShow:
                    if let previousDistinct, let mid = interpolator.interpolate(previous: previousDistinct, current: image) {
                        show = [mid, image]
                        interpolationMs = Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000 - now
                    }
                }
                if !duplicate { previousDistinct = image }
            }
            pending.withLockUnchecked { p in
                if duplicate { p.stats.duplicates += 1 }
                if let interpolationMs {
                    p.stats.interpolated += 1
                    p.stats.maxInterpolationMs = max(p.stats.maxInterpolationMs, interpolationMs)
                }
                p.frames.append(contentsOf: show)
                // the display link pauses while the window is hidden; don't pile up decoded frames meanwhile
                while p.frames.count > queueLimit + 2 {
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
            while p.frames.count > queueLimit {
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

        // aspect fit inside the drawable
        let dw = Double(drawable.texture.width), dh = Double(drawable.texture.height)
        let vw = CVPixelBufferGetWidth(image), vh = CVPixelBufferGetHeight(image)
        let scale = min(dw / Double(vw), dh / Double(vh))
        let fit = MTLViewport(originX: ((dw - Double(vw) * scale) / 2).rounded(), originY: ((dh - Double(vh) * scale) / 2).rounded(),
                              width: (Double(vw) * scale).rounded(), height: (Double(vh) * scale).rounded(), znear: 0, zfar: 1)
        let outW = Int(fit.width), outH = Int(fit.height)

        let scaling: String
        if upscale, outW > vw, outH > vh, let up = upscaler(input: (vw, vh), output: (outW, outH)) {
            // 1. NV12 → RGB at stream resolution
            draw(pipeline, textures: [lumaTex, chromaTex], into: up.color, viewport: nil, cmd)
            // 2. MetalFX spatial upscale to the on-screen size
            up.scaler.colorTexture = up.color
            up.scaler.outputTexture = up.output
            up.scaler.inputContentWidth = vw
            up.scaler.inputContentHeight = vh
            up.scaler.encode(commandBuffer: cmd)
            // 3. 1:1 copy into the window
            draw(copyPipeline, textures: [up.output], into: drawable.texture, viewport: fit, cmd)
            scaling = "MetalFX \(vw)×\(vh)→\(outW)×\(outH)"
        } else {
            draw(pipeline, textures: [lumaTex, chromaTex], into: drawable.texture, viewport: fit, cmd)
            scaling = outW > vw ? "bilinear \(vw)×\(vh)→\(outW)×\(outH)" : "\(vw)×\(vh)→\(outW)×\(outH)"
        }
        pending.withLockUnchecked { $0.stats.scaling = scaling }

        nonisolated(unsafe) let inUse = (luma, chroma, image) // only kept alive, never touched, until the GPU is done
        cmd.addCompletedHandler { _ in withExtendedLifetime(inUse) {} }
        cmd.present(drawable)
        cmd.commit()
    }

    /// One full-viewport triangle into `target`; `viewport` nil means the whole target.
    private func draw(_ pipeline: MTLRenderPipelineState, textures: [MTLTexture], into target: MTLTexture,
                      viewport: MTLViewport?, _ cmd: MTLCommandBuffer) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        guard let enc = cmd.makeRenderCommandEncoder(descriptor: pass) else { return }
        if let viewport { enc.setViewport(viewport) }
        enc.setRenderPipelineState(pipeline)
        for (i, t) in textures.enumerated() { enc.setFragmentTexture(t, index: i) }
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
    }

    private struct Upscaler {
        let inputSize: (Int, Int), outputSize: (Int, Int)
        let scaler: MTLFXSpatialScaler
        let color: MTLTexture  // RGB at stream resolution
        let output: MTLTexture // upscaled, exactly the on-screen size
    }

    /// The scaler for these sizes, rebuilt only when they change (window resize, resolution switch).
    private func upscaler(input: (Int, Int), output: (Int, Int)) -> Upscaler? {
        if let u = upscaler, u.inputSize == input, u.outputSize == output { return u }
        upscaler = nil
        let desc = MTLFXSpatialScalerDescriptor()
        desc.colorTextureFormat = .bgra8Unorm
        desc.outputTextureFormat = .bgra8Unorm
        (desc.inputWidth, desc.inputHeight) = input
        (desc.outputWidth, desc.outputHeight) = output
        desc.colorProcessingMode = .perceptual // our RGB is gamma-encoded, not linear
        guard let scaler = desc.makeSpatialScaler(device: device) else { return nil }

        func makeTexture(_ size: (Int, Int), usage: MTLTextureUsage) -> MTLTexture? {
            let t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: size.0, height: size.1, mipmapped: false)
            t.usage = usage
            t.storageMode = .private
            return device.makeTexture(descriptor: t)
        }
        guard let color = makeTexture(input, usage: scaler.colorTextureUsage.union([.renderTarget, .shaderRead])),
              let out = makeTexture(output, usage: scaler.outputTextureUsage.union(.shaderRead))
        else { return nil }
        upscaler = Upscaler(inputSize: input, outputSize: output, scaler: scaler, color: color, output: out)
        return upscaler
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

    fragment float4 copy_fragment(VertexOut in [[stage_in]], texture2d<float> image [[texture(0)]]) {
        constexpr sampler s(filter::linear, address::clamp_to_edge);
        return image.sample(s, in.uv);
    }
    """
}
