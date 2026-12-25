// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Eave",
    platforms: [.macOS(.v14)],
    dependencies: [
        // Sparkle — auto-update framework. Pinned to 2.6+ for stable
        // SPUStandardUpdaterController + ed25519 signature verification.
        .package(url: "https://github.com/sparkle-project/Sparkle.git", from: "2.6.0"),
        .package(url: "https://github.com/jpsim/Yams.git", from: "5.0.0"),
    ],
    targets: [
        .target(
            name: "EaveCore",
            path: "Sources/EaveCore"
        ),
        .executableTarget(
            name: "Eave",
            dependencies: [
                "EaveCore",
                .product(name: "Sparkle", package: "Sparkle"),
                .product(name: "Yams", package: "Yams"),
            ],
            path: "Sources/Eave",
            resources: [
                .copy("Resources")
            ]
        ),
        .executableTarget(
            name: "eave-bridge",
            dependencies: ["EaveCore"],
            path: "Sources/EaveBridge"
        ),
        // Resets the xctest runner's shared defaults domain when a test
        // bundle loads (see Tests/TestDefaultsReset/TestDefaultsReset.c).
        .target(
            name: "TestDefaultsReset",
            path: "Tests/TestDefaultsReset"
        ),
        // The stand-in ancestor processes BridgeGoldenTests runs the bridge
        // under, built next to the test bundles (never shipped).
        .executableTarget(
            name: "eave-golden-stub",
            path: "Tests/GoldenAncestryStub"
        ),
        .testTarget(
            name: "EaveCoreTests",
            dependencies: ["EaveCore", "TestDefaultsReset"],
            path: "Tests/EaveCoreTests"
        ),
        .testTarget(
            name: "EaveTests",
            dependencies: [
                "Eave",
                "TestDefaultsReset",
                .product(name: "Yams", package: "Yams"),
            ],
            path: "Tests/EaveTests"
        ),
    ]
)
