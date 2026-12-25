// swift-tools-version: 6.2
import PackageDescription

let v5: [SwiftSetting] = [.swiftLanguageMode(.v5)]
let package = Package(
    name: "Understudy",
    platforms: [.macOS("26.0")],
    targets: [
        .target(name: "AgentCore", swiftSettings: v5),             // reads and works windows, the safety rules, the queue
        .executableTarget(name: "understudy", dependencies: ["AgentCore"], path: "Sources/Understudy", swiftSettings: v5), // the app, its command and its agent tools
        .executableTarget(name: "Speedtest", dependencies: ["AgentCore"], swiftSettings: v5), // the speed and accuracy test
        .executableTarget(name: "Indicator", swiftSettings: v5),   // the test's own pill
        .executableTarget(name: "PracticeApp", swiftSettings: v5), // a harmless Mac app for the test to work in
        .testTarget(name: "AgentCoreTests", dependencies: ["AgentCore"], swiftSettings: v5),
        .testTarget(name: "IslandTests", dependencies: ["understudy"], swiftSettings: v5),
    ]
)
