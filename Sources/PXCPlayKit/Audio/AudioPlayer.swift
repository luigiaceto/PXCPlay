import AVFoundation
import os

/// Receives decoded PCM from the session.
public protocol AudioSink: AnyObject, Sendable {
    func configure(channels: Int, sampleRate: Double)
    /// Interleaved 16-bit samples.
    func play(_ samples: UnsafeBufferPointer<Int16>)
}

/// Low-latency PCM playback through AVAudioEngine with a small jitter buffer.
public final class AudioPlayer: AudioSink, @unchecked Sendable {
    /// Wait for this much audio before starting (and after an underrun), to ride out network jitter.
    static let prefill = 0.03
    /// Never keep more than this queued: older audio is dropped to bound latency.
    static let maxQueued = 0.12

    private let engine = AVAudioEngine()
    private var source: AVAudioSourceNode?
    private let ring = OSAllocatedUnfairLock(initialState: Ring(channels: 2, sampleRate: 48_000))

    public init() {}

    public func configure(channels: Int, sampleRate: Double) {
        engine.stop()
        if let source { engine.detach(source) }
        ring.withLock { $0 = Ring(channels: channels, sampleRate: sampleRate) }

        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: AVAudioChannelCount(channels)) else { return }
        let node = AVAudioSourceNode(format: format) { [ring] isSilence, _, frameCount, bufferList in
            let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
            let silent = ring.withLockUnchecked { $0.read(into: buffers, frames: Int(frameCount)) } // pointers never leave the lock
            isSilence.pointee = ObjCBool(silent)
            return noErr
        }
        engine.attach(node)
        source = node
        do {
            try engine.connectNode(node, to: engine.mainMixerNode, format: format)
            try engine.start()
        } catch {
            print("audio: \(error)") // keep streaming video without sound
        }
    }

    public func play(_ samples: UnsafeBufferPointer<Int16>) {
        ring.withLockUnchecked { $0.write(samples) }
    }

    deinit { engine.stop() }

    /// Interleaved float ring buffer.
    struct Ring {
        let channels: Int
        let prefillFrames: Int
        let maxFrames: Int
        var data: [Float]
        var readIndex = 0 // in samples
        var count = 0     // in samples
        var playing = false

        init(channels: Int, sampleRate: Double) {
            self.channels = max(channels, 1)
            prefillFrames = Int(sampleRate * AudioPlayer.prefill)
            maxFrames = Int(sampleRate * AudioPlayer.maxQueued)
            data = [Float](repeating: 0, count: Int(sampleRate) * self.channels) // 1 s
        }

        var queuedFrames: Int { count / channels }

        mutating func write(_ samples: UnsafeBufferPointer<Int16>) {
            let cap = data.count
            for s in samples.prefix(cap) {
                data[(readIndex + count) % cap] = Float(s) / 32768
                if count < cap { count += 1 } else { readIndex = (readIndex + 1) % cap }
            }
            let excess = (queuedFrames - maxFrames) * channels
            if excess > 0 { readIndex = (readIndex + excess) % cap; count -= excess }
        }

        /// Fills non-interleaved output buffers; returns true when it produced only silence.
        mutating func read(into buffers: UnsafeMutableAudioBufferListPointer, frames: Int) -> Bool {
            if !playing, queuedFrames >= prefillFrames { playing = true }
            let available = playing ? min(frames, queuedFrames) : 0
            let cap = data.count
            for (ch, buffer) in buffers.enumerated() {
                guard let out = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                let src = min(ch, channels - 1)
                for f in 0..<frames {
                    out[f] = f < available ? data[(readIndex + f * channels + src) % cap] : 0
                }
            }
            readIndex = (readIndex + available * channels) % cap
            count -= available * channels
            if available < frames { playing = false } // underrun: buffer up again before resuming
            return available == 0
        }
    }
}
