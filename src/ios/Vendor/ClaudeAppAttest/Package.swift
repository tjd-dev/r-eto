// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ClaudeAppAttest",
    platforms: [.iOS(.v17), .macOS(.v15)],
    products: [.library(name: "ClaudeAppAttest", targets: ["ClaudeAppAttest"])],
    targets: [
        .target(name: "ClaudeAPI"),
        .target(name: "ClaudeAppAttest", dependencies: ["ClaudeAPI"]),
        .testTarget(name: "ClaudeAppAttestTests", dependencies: ["ClaudeAppAttest", "ClaudeAPI"])
    ]
)
