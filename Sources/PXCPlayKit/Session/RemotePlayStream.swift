import Foundation
import QuartzCore

/// One play session with everything wired together: Remote Play session, video renderer, audio, controller, stats.
/// Shared by the app and the CLI.
@MainActor
public final class RemotePlayStream {
    public struct Options: Sendable {
        public var video = VideoProfile()
        public var upscale = true
        public var frameGeneration = false
        /// Old AVSampleBufferDisplayLayer path, without pacing, upscaling or frame generation.
        public var simpleRenderer = false
        /// The screen's refresh rate in Hz; frame generation never goes beyond it.
        public var displayRefresh = 60
        public init() {}
    }

    public enum Event: Sendable {
        case connected
        case controllerConnected(name: String)
        case controllerDisconnected
        case loginPINRequested
        case ended(reason: String, isError: Bool)
    }

    /// Add this layer to a view to show the video.
    public let displayLayer: CALayer
    public let frameGenerationActive: Bool
    private let session: StreamSession
    private let metal: MetalRenderer?
    private let stats: StreamStats
    private var gamepad: GamepadInput?

    /// Events arrive on the main actor.
    public init(console: RegisteredConsole, accountID: String?, options: Options,
                onEvent: @escaping @MainActor (Event) -> Void) throws {
        let hevc = console.isPS5 && options.video.hevc
        let metal = options.simpleRenderer ? nil
            : try MetalRenderer(hevc: hevc, fps: options.video.fps, upscale: options.upscale,
                                frameGeneration: options.frameGeneration, displayRefresh: options.displayRefresh)
        let renderer: any VideoRenderer = metal ?? SampleBufferRenderer(hevc: hevc)
        let stats = StreamStats(fps: options.video.fps)
        self.metal = metal
        self.stats = stats
        displayLayer = renderer.displayLayer
        frameGenerationActive = metal?.frameGenerationActive ?? false

        session = try StreamSession(console: console, accountID: accountID, profile: options.video, audio: AudioPlayer(),
                                    onEvent: { event in
            let mapped: Event? = switch event {
            case .connected: .connected
            case .loginPINRequested: .loginPINRequested
            case .quit(let reason, let isError): .ended(reason: reason, isError: isError)
            }
            if let mapped { Task { @MainActor in onEvent(mapped) } }
        }, onVideo: { frame, lost in
            let arrival = DispatchTime.now().uptimeNanoseconds
            let shown = renderer.enqueue(frame)
            stats.record(bytes: frame.count, framesLost: lost, shown: shown,
                         arrival: arrival, processed: DispatchTime.now().uptimeNanoseconds)
            return shown
        })

        gamepad = GamepadInput { [session] change in
            switch change {
            case .connected(let name): onEvent(.controllerConnected(name: name))
            case .disconnected: onEvent(.controllerDisconnected)
            case .state(let pad): session.send(pad)
            }
        }
    }

    public func start() throws { try session.start() }

    /// Ends the session; an `.ended` event follows.
    public func stop() { session.stop() }

    /// Network and display statistics since the previous call, as one line.
    public func takeStatsLine() -> String {
        "\(stats.takeSnapshot())" + (metal.map { "  | \($0.takePacingStats())" } ?? "")
    }
}
