// swift-tools-version:5.9
import PackageDescription

var targets: [Target] = [
    .target(name: "MagicPadCore"),
    .testTarget(name: "MagicPadCoreTests", dependencies: ["MagicPadCore"]),
]

// The gesture logic has no Apple dependencies, so its tests also run on Linux.
#if os(macOS)
targets.append(.executableTarget(name: "MagicPad", dependencies: ["MagicPadCore"]))
targets.append(.executableTarget(name: "MagicPadPictures"))
#endif

let package = Package(
    name: "MagicPad",
    platforms: [.macOS(.v13)],
    targets: targets
)
