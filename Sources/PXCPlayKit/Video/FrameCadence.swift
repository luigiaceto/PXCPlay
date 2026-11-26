import CoreVideo

/// Decides, frame by frame, whether frame generation should add an in-between frame.
///
/// A game running at 30 fps reaches us either as 30 frames/s or as 60 frames/s where every other one repeats the
/// previous image. Either way we track the interval between *distinct* frames: when the game runs at about half the
/// display rate (or slower), each new distinct frame is preceded by one interpolated from the previous distinct frame.
/// Duplicates are dropped, since an interpolated frame takes their place.
struct FrameCadence {
    enum Action: Equatable { case drop, show, interpolateThenShow }

    /// Milliseconds per display refresh.
    let displayInterval: Double
    private var lastDistinct: Double?
    private var averageInterval: Double?

    init(displayRefresh: Int) { displayInterval = 1000 / Double(max(displayRefresh, 1)) }

    /// - Parameters:
    ///   - isDuplicate: the frame shows the same image as the previous one.
    ///   - time: arrival time in milliseconds.
    mutating func next(isDuplicate: Bool, at time: Double) -> Action {
        if isDuplicate { return .drop }
        defer { lastDistinct = time }
        guard let last = lastDistinct else { return .show }
        let gap = time - last
        let average = averageInterval.map { $0 * 0.9 + gap * 0.1 } ?? gap // smooth out network jitter
        averageInterval = average
        // game at ≤ ~half the display rate (30 fps on 60 Hz averages 33 ms ≥ 26.7 ms)…
        let halfRate = average >= 1.6 * displayInterval
        // …and these two frames are close enough in time to blend (not the end of a pause or a static screen)
        let close = gap <= 3 * displayInterval
        return halfRate && close ? .interpolateThenShow : .show
    }
}

enum FrameCompare {
    /// True when two decoded frames show the same picture (the encoder repeated the previous frame).
    static func isDuplicate(_ a: CVPixelBuffer, _ b: CVPixelBuffer) -> Bool {
        guard CVPixelBufferGetWidth(a) == CVPixelBufferGetWidth(b), CVPixelBufferGetHeight(a) == CVPixelBufferGetHeight(b),
              CVPixelBufferLockBaseAddress(a, .readOnly) == kCVReturnSuccess
        else { return false }
        defer { CVPixelBufferUnlockBaseAddress(a, .readOnly) }
        guard CVPixelBufferLockBaseAddress(b, .readOnly) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        guard let pa = CVPixelBufferGetBaseAddressOfPlane(a, 0), let pb = CVPixelBufferGetBaseAddressOfPlane(b, 0) else { return false }
        let changed = changedLumaSamples(
            pa.assumingMemoryBound(to: UInt8.self), strideA: CVPixelBufferGetBytesPerRowOfPlane(a, 0),
            pb.assumingMemoryBound(to: UInt8.self), strideB: CVPixelBufferGetBytesPerRowOfPlane(b, 0),
            width: CVPixelBufferGetWidthOfPlane(a, 0), height: CVPixelBufferGetHeightOfPlane(a, 0))
        // A repeated frame is coded as "skip" blocks and decodes to exactly the same pixels. Any change at all means a
        // real frame: slow, subtle animations (menu backgrounds) stay under any average-difference threshold.
        return changed == 0
    }

    /// How many luma samples differ, over a sparse grid: ~32k reads for 1080p, well under 1 ms.
    static func changedLumaSamples(_ a: UnsafePointer<UInt8>, strideA: Int, _ b: UnsafePointer<UInt8>, strideB: Int,
                                   width: Int, height: Int, step: Int = 8) -> Int {
        var changed = 0
        for y in stride(from: step / 2, to: height, by: step) {
            let ra = a + y * strideA, rb = b + y * strideB
            for x in stride(from: step / 2, to: width, by: step) where ra[x] != rb[x] {
                changed += 1
            }
        }
        return changed
    }
}
