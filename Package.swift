// swift-tools-version: 6.0
import PackageDescription
import Foundation

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path

let package = Package(
    name: "PXCPlay",
    // shortcut: matches the Homebrew deps built on this Mac; lower it only if we ship to older macOS
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "PXCPlayKit", targets: ["PXCPlayKit"]),
        .executable(name: "pxcplay", targets: ["pxcplay"]),
        // not "PXCPlay": it would clash with the "pxcplay" CLI binary on case-insensitive APFS
        .executable(name: "PXCPlayApp", targets: ["PXCPlayApp"]),
    ],
    targets: [
        // libchiaki headers + the prebuilt static libs from scripts/build-chiaki.sh
        .target(
            name: "CChiaki",
            linkerSettings: [
                .unsafeFlags([
                    "-L\(root)/build/chiaki/lib",
                    "-L\(root)/build/chiaki/third-party",
                    "-L\(root)/build/chiaki/third-party/nanopb",
                    // pin openssl@4 (what Homebrew curl uses) so a stray openssl@3 is never picked
                    "-L/opt/homebrew/opt/openssl@4/lib",
                    "-L/opt/homebrew/opt/curl/lib",
                    "-L/opt/homebrew/lib",
                ]),
            ] + ["chiaki", "protobuf-nanopb", "jerasure", "gf_complete", "json-c", "miniupnpc", "event", "curl", "crypto", "opus"]
                .map { .linkedLibrary($0) }
        ),
        .target(name: "PXCPlayKit", dependencies: ["CChiaki"]),
        .executableTarget(name: "pxcplay", dependencies: ["PXCPlayKit"]),
        // SwiftUI app; scripts/make-app.sh wraps it into PXCPlay.app
        .executableTarget(name: "PXCPlayApp", dependencies: ["PXCPlayKit"]),
        .testTarget(name: "PXCPlayKitTests", dependencies: ["PXCPlayKit"]),
    ]
)
