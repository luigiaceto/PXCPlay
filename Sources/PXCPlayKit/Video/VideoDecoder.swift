import CoreMedia
import VideoToolbox

/// Synchronous hardware decode of one sample into a Metal-compatible NV12 pixel buffer.
/// Not thread-safe: use it from the session's single video thread.
final class VideoDecoder {
    private var session: VTDecompressionSession?
    private var format: CMFormatDescription?

    func decode(_ sample: CMSampleBuffer) -> CVPixelBuffer? {
        guard let fmt = CMSampleBufferGetFormatDescription(sample) else { return nil }
        if session == nil || !(format.map { CMFormatDescriptionEqual($0, otherFormatDescription: fmt) } ?? false) {
            guard makeSession(fmt) else { return nil }
        }
        guard let session else { return nil }

        final class Output: @unchecked Sendable { var buffer: CVPixelBuffer? } // written before DecodeFrame returns
        let out = Output()
        // no async flag: the handler runs before this call returns (the stream has no B-frames to reorder)
        let status = VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample, flags: [], infoFlagsOut: nil) {
            status, _, image, _, _ in
            if status == noErr { out.buffer = image }
        }
        return status == noErr ? out.buffer : nil
    }

    private func makeSession(_ fmt: CMFormatDescription) -> Bool {
        if let session { VTDecompressionSessionInvalidate(session) }
        session = nil
        let attributes: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferMetalCompatibilityKey: true,
            kCVPixelBufferIOSurfacePropertiesKey: [String: Any](), // required by FrameInterpolator
        ]
        var s: VTDecompressionSession?
        guard VTDecompressionSessionCreate(allocator: nil, formatDescription: fmt, decoderSpecification: nil,
                                           imageBufferAttributes: attributes as CFDictionary, outputCallback: nil,
                                           decompressionSessionOut: &s) == noErr, let s
        else { return false }
        VTSessionSetProperty(s, key: kVTDecompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        session = s
        format = fmt
        return true
    }

    deinit {
        if let session { VTDecompressionSessionInvalidate(session) }
    }
}
