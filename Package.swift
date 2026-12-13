// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Longterm",
    defaultLocalization: "zh-Hans",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(
            name: "Longterm",
            resources: [
                .copy("Resources/Icons"), .copy("Resources/plan.ts"), .copy("Resources/codex.ts"),
                .copy("Resources/codex-models.ts"), .process("Resources/en.lproj"),
            ]),
        .testTarget(name: "LongtermTests", dependencies: ["Longterm"]),
    ]
)
