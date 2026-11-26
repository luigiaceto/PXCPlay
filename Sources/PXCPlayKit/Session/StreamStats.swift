import Foundation
import os

/// Thread-safe counters for the incoming stream; read and reset once per interval.
public final class StreamStats: Sendable {
    public struct Snapshot: Sendable, CustomStringConvertible {
        public var frames = 0
        public var bytes = 0
        public var framesLost = 0
        public var dropped = 0
        /// Longest wait between two frames arriving from the network.
        public var maxGapMs = 0.0
        /// Frames that arrived more than 1.5 frame times after the previous one.
        public var lateFrames = 0
        /// Longest time we spent handing one frame to the decoder.
        public var maxProcessMs = 0.0
        public var interval: Double = 1

        public var fps: Double { Double(frames) / interval }
        public var mbps: Double { Double(bytes) * 8 / 1_000_000 / interval }
        public var description: String {
            String(format: "%5.1f fps  %5.1f Mbit/s  lost %d  undecodable %d  late %d  max gap %5.1f ms  max process %4.1f ms",
                   fps, mbps, framesLost, dropped, lateFrames, maxGapMs, maxProcessMs)
        }
    }

    private struct State {
        var snapshot = Snapshot()
        var since = DispatchTime.now().uptimeNanoseconds
        var lastArrival: UInt64?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let lateThresholdMs: Double

    /// - Parameter fps: the stream's frame rate, to decide when a frame counts as late.
    public init(fps: Int = 60) {
        lateThresholdMs = 1.5 * 1000 / Double(max(fps, 1))
    }

    /// Call once per frame; `arrival` is when the frame reached us, before processing.
    public func record(bytes: Int, framesLost: Int32, shown: Bool, arrival: UInt64, processed: UInt64) {
        state.withLock {
            if let last = $0.lastArrival {
                let gap = Double(arrival &- last) / 1_000_000
                $0.snapshot.maxGapMs = max($0.snapshot.maxGapMs, gap)
                if gap > lateThresholdMs { $0.snapshot.lateFrames += 1 }
            }
            $0.lastArrival = arrival
            $0.snapshot.frames += 1
            $0.snapshot.bytes += bytes
            $0.snapshot.framesLost += Int(framesLost)
            if !shown { $0.snapshot.dropped += 1 }
            $0.snapshot.maxProcessMs = max($0.snapshot.maxProcessMs, Double(processed &- arrival) / 1_000_000)
        }
    }

    public func takeSnapshot() -> Snapshot {
        state.withLock {
            let now = DispatchTime.now().uptimeNanoseconds
            var s = $0.snapshot
            s.interval = max(Double(now - $0.since) / 1_000_000_000, 0.001)
            $0.snapshot = Snapshot()
            $0.since = now
            return s
        }
    }
}
