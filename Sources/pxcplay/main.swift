import Foundation
import PXCPlayKit

let usage = """
usage:
  pxcplay discover [seconds]           find PlayStation consoles on the LAN (default 5s)
  pxcplay wake <ip> <regist-key> [--ps4]
"""

let args = Array(CommandLine.arguments.dropFirst())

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
    Thread.sleep(forTimeInterval: seconds)
    withExtendedLifetime(discovery) {}

case "wake" where args.count >= 3:
    do {
        try Discovery.wake(host: args[1], registKey: args[2], ps5: !args.contains("--ps4"))
        print("wake packet sent to \(args[1])")
    } catch {
        print("wake failed: \(error) (regist key must be hex, max 8 chars)")
        exit(1)
    }

default:
    print(usage)
    exit(1)
}
