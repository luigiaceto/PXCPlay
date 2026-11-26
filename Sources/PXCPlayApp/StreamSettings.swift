import Foundation
import PXCPlayKit

/// Stream preferences, stored in UserDefaults (the Settings window edits them with @AppStorage).
enum StreamSettings {
    enum Key {
        static let resolution = "resolution"          // 720 or 1080
        static let fps = "fps"                        // 30 or 60
        static let bitrate = "bitrate"                // kbit/s
        static let hevc = "hevc"
        static let upscale = "upscale"
        static let frameGeneration = "frameGeneration"
        static let showStats = "showStats"
    }

    static var defaults: [String: Any] {
        [Key.resolution: 1080, Key.fps: 60, Key.bitrate: 15_000,
         Key.hevc: true, Key.upscale: true, Key.frameGeneration: false, Key.showStats: false]
    }

    static func options(displayRefresh: Int) -> RemotePlayStream.Options {
        let d = UserDefaults.standard
        d.register(defaults: defaults)
        var o = RemotePlayStream.Options()
        o.video.resolution = d.integer(forKey: Key.resolution) == 720 ? .p720 : .p1080
        o.video.fps = d.integer(forKey: Key.fps) == 30 ? 30 : 60
        o.video.bitrate = d.integer(forKey: Key.bitrate)
        o.video.hevc = d.bool(forKey: Key.hevc)
        o.upscale = d.bool(forKey: Key.upscale)
        o.frameGeneration = d.bool(forKey: Key.frameGeneration)
        o.displayRefresh = displayRefresh
        return o
    }
}
