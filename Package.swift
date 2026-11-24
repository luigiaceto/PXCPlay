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
    ],
    targets: [
        // libchiaki, prebuilt by scripts/build-chiaki.sh
        .systemLibrary(name: "CChiaki", path: "Sources/CChiaki"),
        .target(
            name: "PXCPlayKit",
            dependencies: ["CChiaki"],
            linkerSettings: [.unsafeFlags([
                "-L\(root)/build/chiaki/lib",
                "-L\(root)/build/chiaki/third-party",
                "-L\(root)/build/chiaki/third-party/nanopb",
                // pin openssl@4 (what Homebrew curl uses) so a stray openssl@3 is never picked
                "-L/opt/homebrew/opt/openssl@4/lib",
                "-L/opt/homebrew/opt/curl/lib",
                "-L/opt/homebrew/lib",
            ])]
        ),
        .executableTarget(name: "pxcplay", dependencies: ["PXCPlayKit"]),
    ]
)
