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
    private let renderer: MetalRenderer
    private let stats: StreamStats
    private var gamepad: GamepadInput?

    /// Events arrive on the main actor.
    public init(console: RegisteredConsole, accountID: String?, options: Options,
                onEvent: @escaping @MainActor (Event) -> Void) throws {
        let renderer = try MetalRenderer(hevc: console.isPS5 && options.video.hevc, fps: options.video.fps,
                                         upscale: options.upscale, frameGeneration: options.frameGeneration,
                                         displayRefresh: options.displayRefresh)
        let stats = StreamStats(fps: options.video.fps)
        self.renderer = renderer
        self.stats = stats
        displayLayer = renderer.displayLayer
        frameGenerationActive = renderer.frameGenerationActive

        let feedback = FeedbackTarget() // the gamepad doesn't exist yet when the session is created
        session = try StreamSession(console: console, accountID: accountID, profile: options.video, audio: AudioPlayer(),
                                    onEvent: { event in
            DispatchQueue.main.async { // in order, unlike separate Tasks: rumble on/off must not swap
                MainActor.assumeIsolated {
                    switch event {
                    case .connected: onEvent(.connected)
                    case .loginPINRequested: onEvent(.loginPINRequested)
                    case .quit(let reason, let isError):
                        feedback.gamepad?.resetFeedback() // don't leave triggers stiff or motors running
                        onEvent(.ended(reason: reason, isError: isError))
                    case .rumble(let left, let right): feedback.gamepad?.rumble(left: left, right: right)
                    case .triggerEffects(let left, let right): feedback.gamepad?.setTriggers(left: left, right: right)
                    case .lightColor(let r, let g, let b): feedback.gamepad?.setLight(red: r, green: g, blue: b)
                    }
                }
            }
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
        feedback.gamepad = gamepad
    }

    public func start() throws { try session.start() }

    /// Ends the session; an `.ended` event follows.
    public func stop() { session.stop() }

    /// Network and display statistics since the previous call, as one line.
    public func takeStatsLine() -> String {
        "\(stats.takeSnapshot())  | \(renderer.takePacingStats())"
    }
}

@MainActor
private final class FeedbackTarget {
    weak var gamepad: GamepadInput?
}
