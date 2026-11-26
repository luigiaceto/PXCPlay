import AVFoundation
import Testing
@testable import PXCPlayKit

@Suite struct AudioRingTests {
    // 1 kHz keeps the numbers small: prefill 30 frames, max 120 frames queued
    func makeRing() -> AudioPlayer.Ring { AudioPlayer.Ring(channels: 2, sampleRate: 1000) }

    func write(_ ring: inout AudioPlayer.Ring, frames: Range<Int>) {
        // left = frame index, right = -frame index
        let samples = frames.flatMap { [Int16($0), Int16(-$0)] }
        samples.withUnsafeBufferPointer { ring.write($0) }
    }

    func read(_ ring: inout AudioPlayer.Ring, frames: Int) -> (left: [Float], right: [Float], silent: Bool) {
        let format = AVAudioFormat(standardFormatWithSampleRate: 1000, channels: 2)!
        let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
        pcm.frameLength = AVAudioFrameCount(frames)
        let silent = ring.read(into: UnsafeMutableAudioBufferListPointer(pcm.mutableAudioBufferList), frames: frames)
        let l = Array(UnsafeBufferPointer(start: pcm.floatChannelData![0], count: frames))
        let r = Array(UnsafeBufferPointer(start: pcm.floatChannelData![1], count: frames))
        return (l.map { $0 * 32768 }, r.map { $0 * 32768 }, silent)
    }

    @Test func staysSilentUntilPrefilled() {
        var ring = makeRing()
        write(&ring, frames: 0..<29)
        #expect(read(&ring, frames: 10).silent)
        #expect(ring.queuedFrames == 29) // nothing consumed while buffering
        write(&ring, frames: 29..<30)
        let out = read(&ring, frames: 3)
        #expect(!out.silent)
        #expect(out.left == [0, 1, 2] && out.right == [0, -1, -2]) // deinterleaved in order
    }

    @Test func dropsOldestBeyondMaxLatency() {
        var ring = makeRing()
        write(&ring, frames: 0..<200)
        #expect(ring.queuedFrames == 120)
        #expect(read(&ring, frames: 1).left == [80]) // frames 0…79 were dropped
    }

    @Test func underrunPadsWithSilenceAndRebuffers() {
        var ring = makeRing()
        write(&ring, frames: 0..<40)
        let out = read(&ring, frames: 50)
        #expect(Array(out.left[38...]) == [38, 39] + Array(repeating: 0, count: 10))
        write(&ring, frames: 40..<50) // below prefill again
        #expect(read(&ring, frames: 5).silent)
    }
}
