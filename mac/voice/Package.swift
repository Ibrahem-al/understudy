// swift-tools-version:6.2
import PackageDescription

let swift5: [SwiftSetting] = [.swiftLanguageMode(.v5)]

let package = Package(
    name: "TalkBack",
    platforms: [.macOS("27.0")],
    dependencies: [.package(url: "https://github.com/gradium-ai/xn-ptts.git", exact: "0.10.0")],
    targets: [
        // Decisions without audio, models or network, so they can be unit tested.
        .target(name: "TalkCore", swiftSettings: swift5),
        .executableTarget(name: "TalkBack", dependencies: ["TalkCore", .product(name: "ptts", package: "xn-ptts")], swiftSettings: swift5),
        .testTarget(name: "TalkBackTests", dependencies: ["TalkBack", "TalkCore"], swiftSettings: swift5),
        .testTarget(name: "TalkCoreTests", dependencies: ["TalkCore"], swiftSettings: swift5),
    ]
)
