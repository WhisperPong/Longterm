// swift-tools-version: 6.2
import PackageDescription

// The app builds in Longterm.xcodeproj. SwiftPM also runs the shared tests without a simulator.
let package = Package(
    name: "Longterm",
    defaultLocalization: "zh-Hans",
    platforms: [.macOS(.v26), .iOS(.v26)],
    targets: [
        .target(
            name: "Longterm", path: "Shared",
            resources: [
                .copy("Resources/Icons"), .process("Resources/en.lproj"), .process("Resources/Generated"),
            ]),
        .testTarget(name: "LongtermTests", dependencies: ["Longterm"]),
    ]
)
