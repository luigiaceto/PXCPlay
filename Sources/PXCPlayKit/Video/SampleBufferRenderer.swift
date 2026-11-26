import AVFoundation
import CoreMedia

/// Hardware-decodes and displays the stream through AVSampleBufferDisplayLayer.
/// shortcut: no upscaling or frame pacing control, and it uses the enqueue/flush/status API deprecated in macOS 27;
/// replace with VTDecompressionSession + Metal (MetalFX, interpolation) rather than porting to the new Receiver API.
public final class SampleBufferRenderer: @unchecked Sendable {
    @MainActor public let layer: AVSampleBufferDisplayLayer
    private let renderer: AVSampleBufferVideoRenderer // thread-safe, unlike the layer
    private let hevc: Bool
    private var format: CMVideoFormatDescription? // only touched from the session's single video thread
    private var parameterSets: [[UInt8]] = []

    @MainActor public init(hevc: Bool) {
        self.hevc = hevc
        layer = AVSampleBufferDisplayLayer()
        layer.videoGravity = .resizeAspect
        layer.backgroundColor = CGColor(gray: 0, alpha: 1)
        renderer = layer.sampleBufferRenderer
    }

    /// Call from the session's video thread with one Annex B access unit.
    /// Returns false when the frame can't be shown, so the session requests a keyframe.
    public func enqueue(_ frame: UnsafeRawBufferPointer) -> Bool {
        let nals = AnnexB.nalUnits(frame)
        let params = nals.filter { AnnexB.isParameterSet($0, hevc: hevc) }.map { [UInt8]($0) }
        let slices = nals.filter { !AnnexB.isParameterSet($0, hevc: hevc) }

        if !params.isEmpty, params != parameterSets {
            guard let f = makeFormat(params) else { return false }
            format = f
            parameterSets = params
            renderer.flush()
        }
        guard let format else { return false } // waiting for the first keyframe
        if slices.isEmpty { return true }

        // Annex B → AVCC/HVCC: each NAL prefixed by its 4-byte big-endian length
        var data = [UInt8]()
        data.reserveCapacity(frame.count + slices.count * 4)
        for nal in slices {
            withUnsafeBytes(of: UInt32(nal.count).bigEndian) { data.append(contentsOf: $0) }
            data.append(contentsOf: nal)
        }

        guard let sample = makeSample(data, format: format) else { return false }
        if renderer.status == .failed {
            renderer.flush()
            return false
        }
        renderer.enqueue(sample)
        return true
    }

    private func makeFormat(_ params: [[UInt8]]) -> CMVideoFormatDescription? {
        var out: CMVideoFormatDescription?
        // CoreMedia wants a C array of pointers, so copy each set into memory that stays valid for the call
        let buffers = params.map { p in
            let b = UnsafeMutablePointer<UInt8>.allocate(capacity: p.count)
            b.initialize(from: p, count: p.count)
            return b
        }
        defer { buffers.forEach { $0.deallocate() } }
        let pointers = buffers.map { UnsafePointer($0) }
        let sizes = params.map(\.count)
        let status =
            hevc
                ? CMVideoFormatDescriptionCreateFromHEVCParameterSets(allocator: nil, parameterSetCount: params.count,
                    parameterSetPointers: pointers, parameterSetSizes: sizes, nalUnitHeaderLength: 4,
                    extensions: nil, formatDescriptionOut: &out)
                : CMVideoFormatDescriptionCreateFromH264ParameterSets(allocator: nil, parameterSetCount: params.count,
                    parameterSetPointers: pointers, parameterSetSizes: sizes, nalUnitHeaderLength: 4,
                    formatDescriptionOut: &out)
        return status == noErr ? out : nil
    }

    private func makeSample(_ data: [UInt8], format: CMVideoFormatDescription) -> CMSampleBuffer? {
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: data.count,
                                                 blockAllocator: nil, customBlockSource: nil, offsetToData: 0,
                                                 dataLength: data.count, flags: kCMBlockBufferAssureMemoryNowFlag,
                                                 blockBufferOut: &block) == noErr, let block,
              data.withUnsafeBytes({ CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block,
                                                                   offsetIntoDestination: 0, dataLength: data.count) }) == noErr
        else { return nil }

        var sample: CMSampleBuffer?
        var size = data.count
        guard CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1,
                                        sampleTimingEntryCount: 0, sampleTimingArray: nil, sampleSizeEntryCount: 1,
                                        sampleSizeArray: &size, sampleBufferOut: &sample) == noErr, let sample
        else { return nil }

        // no timestamps: show each frame as soon as it's decoded
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(dict, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        return sample
    }
}
