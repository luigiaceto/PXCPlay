import Foundation
import PXCPlayKit

let usage = """
usage:
  pxcplay discover [seconds]                     find PlayStation consoles on the LAN (default 5s)
  pxcplay account <base64-account-id>            save your PSN account ID
  pxcplay regist <ip> <pin> [--ps4]              register this Mac with a console (console must be on)
  pxcplay consoles                               list registered consoles
  pxcplay wake <ip|nickname|mac> [regist-key]    wake a console from rest mode
  pxcplay stream <ip|nickname|mac> [--720p] [--30fps] [--bitrate <kbit/s>] [--h264] [--idr-on-loss] [--no-upscale] [--framegen] [--simple-renderer]
                                                 stream in a window with audio and controller (console must be on: run wake first)

data is stored in \(ConsoleStore.defaultURL.path)
"""

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

setvbuf(stdout, nil, _IOLBF, 0) // keep log lines when piped to a file or the process crashes
let args = Array(CommandLine.arguments.dropFirst())

do {
    switch args.first {
    case "discover":
        let seconds = args.count > 1 ? Double(args[1]) ?? 5 : 5
        let discovery = try Discovery { hosts in
            print("--- \(hosts.count) console(s)")
            for h in hosts {
                let app = h.runningApp.map { " · \($0)" } ?? ""
                print("\(h.isPS5 ? "PS5" : "PS4")  \(h.state.rawValue.padding(toLength: 7, withPad: " ", startingAt: 0))  \(h.address)  \(h.name)  fw \(h.systemVersion)  id \(h.id)\(app)")
            }
        }
        try await Task.sleep(for: .seconds(seconds))
        withExtendedLifetime(discovery) {}

    case "account" where args.count == 2:
        var store = try ConsoleStore.load()
        guard Data(base64Encoded: args[1])?.count == 8 else { fail("account ID must be the base64 of 8 bytes") }
        store.accountID = args[1]
        try store.save()
        print("account ID saved")

    case "regist" where args.count >= 3:
        var store = try ConsoleStore.load()
        guard let account = store.accountID else { fail("save your account ID first: pxcplay account <base64>") }
        print("registering with \(args[1])…")
        let console = try await Registration.register(host: args[1], accountID: account, pin: args[2], ps5: !args.contains("--ps4"))
        store.upsert(console)
        try store.save()
        print("registered \(console.nickname) (\(console.mac)), saved to \(ConsoleStore.defaultURL.path)")

    case "consoles":
        let store = try ConsoleStore.load()
        if store.consoles.isEmpty { print("no registered consoles") }
        for c in store.consoles { print("\(c.isPS5 ? "PS5" : "PS4")  \(c.host)  \(c.nickname)  mac \(c.mac)") }

    case "wake" where args.count >= 2:
        let saved = try ConsoleStore.load().console(matching: args[1])
        guard let key = args.count >= 3 ? args[2] : saved?.wakeCredential else {
            fail("no registered console matches \(args[1]); register it or pass the regist key")
        }
        try Discovery.wake(host: saved?.host ?? args[1], registKey: key, ps5: saved?.isPS5 ?? !args.contains("--ps4"))
        print("wake packet sent to \(saved?.host ?? args[1])")

    case "stream" where args.count >= 2:
        let store = try ConsoleStore.load()
        guard let console = store.console(matching: args[1]) else { fail("no registered console matches \(args[1])") }
        var profile = VideoProfile()
        if args.contains("--720p") { profile.resolution = .p720 }
        if args.contains("--30fps") { profile.fps = 30 }
        if args.contains("--h264") { profile.hevc = false }
        if args.contains("--idr-on-loss") { profile.waitForKeyframeOnLoss = true }
        if let i = args.firstIndex(of: "--bitrate") {
            guard i + 1 < args.count, let kbps = Int(args[i + 1]), kbps > 0 else { fail("--bitrate needs a value in kbit/s") }
            profile.bitrate = kbps
        }

        let hevc = console.isPS5 && profile.hevc
        let wantsFramegen = args.contains("--framegen")
        let refresh = StreamWindow.displayRefresh
        let metal = args.contains("--simple-renderer") ? nil
            : try MetalRenderer(hevc: hevc, fps: profile.fps, upscale: !args.contains("--no-upscale"),
                                frameGeneration: wantsFramegen, displayRefresh: refresh)
        if wantsFramegen {
            print(metal?.frameGenerationActive == true
                  ? "frame generation on: games running at ≤ \(refresh / 2) fps are doubled on this \(refresh) Hz display"
                  : "frame generation not supported on this Mac")
        }
        let renderer: any VideoRenderer = metal ?? SampleBufferRenderer(hevc: hevc)
        let stats = StreamStats(fps: profile.fps)
        let session = try StreamSession(console: console, accountID: store.accountID, profile: profile,
                                        audio: AudioPlayer(), onEvent: { event in
            switch event {
            case .connected: print("connected to \(console.nickname)")
            case .loginPINRequested: print("the console asks for its login passcode, not supported yet: disable it on the PS5 user")
            case .quit(let reason, let isError):
                print("session ended: \(reason)")
                exit(isError ? 1 : 0)
            }
        }, onVideo: { frame, lost in
            let arrival = DispatchTime.now().uptimeNanoseconds
            let shown = renderer.enqueue(frame)
            stats.record(bytes: frame.count, framesLost: lost, shown: shown,
                         arrival: arrival, processed: DispatchTime.now().uptimeNanoseconds)
            return shown
        })
        try session.start()

        // .main: closures in top-level code are MainActor-isolated and Swift 6 traps if they run elsewhere
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 1, repeating: 1)
        timer.setEventHandler { print(stats.takeSnapshot(), metal.map { "  | \($0.takePacingStats())" } ?? "") }
        timer.resume()

        let gamepad = GamepadInput { change in
            switch change {
            case .connected(let name): print("controller connected: \(name)")
            case .disconnected: print("no controller connected to this Mac")
            case .state(let pad): session.send(pad)
            }
        }

        // Ctrl+C / kill: end the session cleanly, or the console stays "in use" for a while; a second one forces exit
        let signals = [SIGINT, SIGTERM].map { sig in
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            var stopping = false
            source.setEventHandler {
                if stopping { exit(1) }
                stopping = true
                print("stopping…")
                session.stop() // the .quit event then exits the process
            }
            source.resume()
            return source
        }

        print("connecting to \(console.host)… close the window or press Ctrl+C to stop")
        // run() never returns; keep the locals it doesn't capture alive while it runs
        withExtendedLifetime((timer, gamepad, signals)) {
            StreamWindow.run(layer: renderer.displayLayer, title: "PXCPlay — \(console.nickname)") {
                session.stop() // the .quit event then exits the process
            }
        }

    default:
        print(usage)
        exit(1)
    }
} catch {
    fail("\(error)")
}
