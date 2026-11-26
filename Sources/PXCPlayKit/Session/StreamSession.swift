internal import CChiaki
import Foundation

public struct VideoProfile: Sendable, Hashable {
    public enum Resolution: Sendable { case p720, p1080 }

    public var resolution: Resolution = .p1080
    public var fps: Int = 60
    /// kbit/s; nil keeps libchiaki's preset (15000 at 1080p).
    public var bitrate: Int?
    /// HEVC is only offered by the PS5; PS4 always streams H.264.
    public var hevc = true

    public init() {}
}

/// One Remote Play session (control + stream) with a registered console on the LAN.
/// Callbacks arrive on libchiaki's threads, not the main thread.
public final class StreamSession: @unchecked Sendable {
    public enum Event: Sendable {
        case connected
        case loginPINRequested(incorrect: Bool)
        case quit(reason: String, isError: Bool)
    }

    /// Receives one Annex B access unit; return false to request a new keyframe.
    public typealias VideoHandler = @Sendable (_ frame: UnsafeRawBufferPointer, _ framesLost: Int32) -> Bool

    /// The codec actually requested from the console.
    public let hevc: Bool

    private let logger = ChiakiLogger()
    private let session = UnsafeMutablePointer<ChiakiSession>.allocate(capacity: 1)
    private let onEvent: @Sendable (Event) -> Void
    private let onVideo: VideoHandler
    private var started = false

    public init(console: RegisteredConsole, accountID: String?, profile: VideoProfile = .init(),
                onEvent: @escaping @Sendable (Event) -> Void, onVideo: @escaping VideoHandler) throws {
        ensureChiakiInit()
        guard console.registKey.count == 16, console.rpKey.count == 16 else { throw RegistrationError.failed }
        self.onEvent = onEvent
        self.onVideo = onVideo
        hevc = console.isPS5 && profile.hevc

        var info = ChiakiConnectInfo()
        info.ps5 = console.isPS5
        withUnsafeMutableBytes(of: &info.regist_key) { $0.copyBytes(from: console.registKey) }
        withUnsafeMutableBytes(of: &info.morning) { $0.copyBytes(from: console.rpKey) }
        if let accountID, let account = try? Registration.parseAccountID(accountID) {
            withUnsafeMutableBytes(of: &info.psn_account_id) { $0.copyBytes(from: account) }
        }
        chiaki_connect_video_profile_preset(&info.video_profile,
                                            profile.resolution == .p1080 ? CHIAKI_VIDEO_RESOLUTION_PRESET_1080p : CHIAKI_VIDEO_RESOLUTION_PRESET_720p,
                                            profile.fps >= 60 ? CHIAKI_VIDEO_FPS_PRESET_60 : CHIAKI_VIDEO_FPS_PRESET_30)
        if let bitrate = profile.bitrate { info.video_profile.bitrate = UInt32(bitrate) }
        info.video_profile.codec = hevc ? CHIAKI_CODEC_H265 : CHIAKI_CODEC_H264
        info.video_profile_auto_downgrade = true
        info.packet_loss_max = 0.05 // chiaki-ng's default
        info.enable_idr_on_fec_failure = true

        let err = console.host.withCString { h in // resolved and copied during init
            info.host = h
            return chiaki_session_init(session, &info, logger.ptr)
        }
        guard err == CHIAKI_ERR_SUCCESS else {
            session.deallocate()
            throw ChiakiError(code: err)
        }

        let me = Unmanaged.passUnretained(self).toOpaque()
        chiaki_session_set_event_cb(session, { event, user in
            let me = Unmanaged<StreamSession>.fromOpaque(user!).takeUnretainedValue()
            let e = event!.pointee
            switch e.type {
            case CHIAKI_EVENT_CONNECTED:
                me.onEvent(.connected)
            case CHIAKI_EVENT_LOGIN_PIN_REQUEST:
                me.onEvent(.loginPINRequested(incorrect: e.login_pin_request.pin_incorrect))
            case CHIAKI_EVENT_QUIT:
                var reason = String(cString: chiaki_quit_reason_string(e.quit.reason))
                if let detail = e.quit.reason_str { reason += ": " + String(cString: detail) }
                me.onEvent(.quit(reason: reason, isError: chiaki_quit_reason_is_error(e.quit.reason)))
            default:
                break // rumble, trigger effects, keyboard… handled once input exists
            }
        }, me)
        chiaki_session_set_video_sample_cb(session, { buf, size, lost, _, user in
            let me = Unmanaged<StreamSession>.fromOpaque(user!).takeUnretainedValue()
            return me.onVideo(UnsafeRawBufferPointer(start: buf, count: size), lost)
        }, me)
    }

    public func start() throws {
        try ChiakiError.check(chiaki_session_start(session))
        started = true
    }

    /// Sends the controller state to the console; call it whenever the input changes.
    public func send(_ pad: PadState) {
        var state = pad.chiakiState
        _ = chiaki_session_set_controller_state(session, &state)
    }

    /// Asks the session to end; a `.quit` event follows.
    public func stop() {
        _ = chiaki_session_stop(session)
    }

    deinit {
        if started {
            _ = chiaki_session_stop(session)
            _ = chiaki_session_join(session)
        }
        chiaki_session_fini(session)
        session.deallocate()
    }
}
