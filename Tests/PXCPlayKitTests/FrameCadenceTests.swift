import Testing
@testable import PXCPlayKit

@Suite struct FrameCadenceTests {
    /// Feeds frames every `interval` ms; `duplicateEvery` marks every n-th frame as a repeat.
    func run(_ cadence: inout FrameCadence, frames: Int, interval: Double, duplicateEvery: Int? = nil) -> [FrameCadence.Action] {
        (0..<frames).map { i in
            let dup = duplicateEvery.map { i % $0 == 1 } ?? false
            return cadence.next(isDuplicate: dup, at: Double(i) * interval)
        }
    }

    @Test func game60InStream60IsShownAsIs() {
        var c = FrameCadence(displayRefresh: 60)
        let actions = run(&c, frames: 30, interval: 1000.0 / 60)
        #expect(actions.allSatisfy { $0 == .show })
    }

    @Test func game30As30FramesPerSecondIsDoubled() {
        var c = FrameCadence(displayRefresh: 60)
        let actions = run(&c, frames: 30, interval: 1000.0 / 30)
        #expect(actions.first == .show) // nothing to blend with yet
        #expect(actions.dropFirst().allSatisfy { $0 == .interpolateThenShow })
    }

    @Test func game30AsRepeatedFramesInStream60IsDoubled() {
        var c = FrameCadence(displayRefresh: 60)
        let actions = run(&c, frames: 40, interval: 1000.0 / 60, duplicateEvery: 2)
        #expect(actions.enumerated().filter { $0.offset % 2 == 1 }.allSatisfy { $0.element == .drop })
        #expect(actions.enumerated().filter { $0.offset % 2 == 0 }.dropFirst().allSatisfy { $0.element == .interpolateThenShow })
    }

    @Test func doesNotBlendAcrossAPause() {
        var c = FrameCadence(displayRefresh: 60)
        _ = run(&c, frames: 10, interval: 1000.0 / 30)
        #expect(c.next(isDuplicate: false, at: 2_000) == .show) // 1.7 s after the previous distinct frame
    }

    @Test func game60On120HzDisplayIsDoubled() {
        var c = FrameCadence(displayRefresh: 120)
        let actions = run(&c, frames: 20, interval: 1000.0 / 60)
        #expect(actions.dropFirst().allSatisfy { $0 == .interpolateThenShow })
    }

    @Test func changedLumaSamples() {
        let w = 64, h = 32 // 8 × 4 sample grid at (4, 4), (12, 4)…
        let a = [UInt8](repeating: 100, count: w * h)
        var b = a
        func changed() -> Int {
            a.withUnsafeBufferPointer { pa in b.withUnsafeBufferPointer { pb in
                FrameCompare.changedLumaSamples(pa.baseAddress!, strideA: w, pb.baseAddress!, strideB: w, width: w, height: h)
            } }
        }
        #expect(changed() == 0)
        b[0] = 0 // off the sample grid: ignored
        #expect(changed() == 0)
        b[4 * w + 4] = 101 // a 1-level change on a sampled pixel counts
        #expect(changed() == 1)
    }
}
