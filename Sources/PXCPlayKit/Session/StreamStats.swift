import Foundation
import os

/// Thread-safe counters for the incoming stream; read and reset once per interval.
public final class StreamStats: Sendable {
    public struct Snapshot: Sendable, CustomStringConvertible {
        public var frames = 0
        public var bytes = 0
        public var framesLost = 0
        public var dropped = 0
        public var interval: Double = 1

        public var fps: Double { Double(frames) / interval }
        public var mbps: Double { Double(bytes) * 8 / 1_000_000 / interval }
        public var description: String {
            String(format: "%5.1f fps  %5.1f Mbit/s  lost %d  undecodable %d", fps, mbps, framesLost, dropped)
        }
    }

    private let state = OSAllocatedUnfairLock(initialState: (Snapshot(), Date()))

    public init() {}

    public func record(bytes: Int, framesLost: Int32, shown: Bool) {
        state.withLock {
            $0.0.frames += 1
            $0.0.bytes += bytes
            $0.0.framesLost += Int(framesLost)
            if !shown { $0.0.dropped += 1 }
        }
    }

    public func takeSnapshot() -> Snapshot {
        state.withLock {
            var s = $0.0
            s.interval = max(Date().timeIntervalSince($0.1), 0.001)
            $0 = (Snapshot(), Date())
            return s
        }
    }
}
