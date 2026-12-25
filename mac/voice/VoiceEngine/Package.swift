// swift-tools-version:6.2
import PackageDescription

// The helper that runs the Parakeet speech model, with its library (transcribe.cpp, MIT) and shaders in Vendor.
// A package of its own, because its library and Phonon's can't be built for tests together (both bring a module.modulemap).
let package = Package(
    name: "VoiceEngine",
    platforms: [.macOS("27.0")],
    targets: [
        .executableTarget(name: "VoiceEngine", dependencies: ["CTranscribe"], linkerSettings: [
            .linkedLibrary("z"), .linkedLibrary("c++"),
            .linkedFramework("Accelerate"), .linkedFramework("Foundation"), .linkedFramework("Metal"), .linkedFramework("MetalKit"),
        ]),
        .binaryTarget(name: "CTranscribe", path: "Vendor/CTranscribe.xcframework"),
    ],
    cxxLanguageStandard: .cxx17
)
