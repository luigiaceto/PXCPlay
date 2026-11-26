import CoreMedia
import VideoToolbox

/// Generates the frame halfway between two decoded frames with VideoToolbox's low-latency interpolation.
/// Not thread-safe: use it from the session's single video thread.
final class FrameInterpolator {
    private var processor: VTFrameProcessor? // one per resolution, with a started session
    private var size: (width: Int, height: Int)?
    private var pool: CVPixelBufferPool?
    private var frameIndex: Int64 = 0

    static var isSupported: Bool { VTLowLatencyFrameInterpolationConfiguration.isSupported }

    /// The midpoint of `previous` and `current`, or nil if interpolation isn't possible (the caller shows `current` only).
    func interpolate(previous: CVPixelBuffer, current: CVPixelBuffer) -> CVPixelBuffer? {
        let w = CVPixelBufferGetWidth(current), h = CVPixelBufferGetHeight(current)
        guard CVPixelBufferGetWidth(previous) == w, CVPixelBufferGetHeight(previous) == h,
              prepare(width: w, height: h), let pool, let processor
        else { return nil }

        var dest: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &dest) == kCVReturnSuccess, let dest else { return nil }

        // timestamps only need to be monotonic and evenly spaced: 2 ticks per source frame, the midpoint gets the odd one
        frameIndex += 2
        let timescale: CMTimeScale = 1_000
        guard let prevFrame = VTFrameProcessorFrame(buffer: previous, presentationTimeStamp: CMTime(value: frameIndex - 2, timescale: timescale)),
              let curFrame = VTFrameProcessorFrame(buffer: current, presentationTimeStamp: CMTime(value: frameIndex, timescale: timescale)),
              let midFrame = VTFrameProcessorFrame(buffer: dest, presentationTimeStamp: CMTime(value: frameIndex - 1, timescale: timescale)),
              let params = VTLowLatencyFrameInterpolationParameters(sourceFrame: curFrame, previousFrame: prevFrame,
                                                                    interpolationPhase: [0.5], destinationFrames: [midFrame])
        else { return nil }

        // the session calls us synchronously, so wait for the GPU here (a few ms, within one frame time)
        final class Result: @unchecked Sendable { var ok = false }
        let result = Result()
        let done = DispatchSemaphore(value: 0)
        processor.process(parameters: params) { _, error in
            result.ok = error == nil
            done.signal()
        }
        done.wait()
        return result.ok ? dest : nil
    }

    private func prepare(width: Int, height: Int) -> Bool {
        if let size, size == (width, height) { return pool != nil }
        // endSession() on a processor that never started a session makes the next process() crash (macOS 27.2),
        // so only end sessions we started, and use a fresh processor for each resolution
        processor?.endSession()
        processor = nil
        pool = nil
        size = (width, height)
        let fresh = VTFrameProcessor()
        guard let config = VTLowLatencyFrameInterpolationConfiguration(frameWidth: width, frameHeight: height,
                                                                       numberOfInterpolatedFrames: 1),
              (try? fresh.startSession(configuration: config)) != nil
        else { return false }
        processor = fresh

        var attributes = config.destinationPixelBufferAttributes
        attributes[kCVPixelBufferMetalCompatibilityKey as String] = true // read by MetalRenderer
        var p: CVPixelBufferPool?
        guard CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &p) == kCVReturnSuccess else { return false }
        pool = p
        return true
    }

    deinit { processor?.endSession() }
}
