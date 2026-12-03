// swift-tools-version: 6.2
// PaseoCore: everything below the UI. Builds and tests on Linux.
// Layering (enforced by target dependencies): PaseoProtocol <- PaseoKit <- PaseoStore.
// PaseoKit may use swift-crypto (the CryptoKit API, Apple's own Linux implementation) for relay
// end-to-end encryption; nothing else may add a dependency.
import PackageDescription

let package = Package(
    name: "PaseoCore",
    platforms: [.iOS(.v26), .macOS(.v15)],
    products: [
        .library(name: "PaseoProtocol", targets: ["PaseoProtocol"]),
        .library(name: "PaseoKit", targets: ["PaseoKit"]),
        .library(name: "PaseoStore", targets: ["PaseoStore"]),
    ],
    dependencies: [
        // CryptoKit's API, so the same relay crypto code builds on iOS and runs under test here.
        .package(url: "https://github.com/apple/swift-crypto.git", from: "3.0.0"),
    ],
    targets: [
        .target(name: "PaseoProtocol"),
        .target(
            name: "PaseoKit",
            dependencies: ["PaseoProtocol", .product(name: "Crypto", package: "swift-crypto")]),
        .target(name: "PaseoStore", dependencies: ["PaseoKit", "PaseoProtocol"]),
        // Live smoke test against a running daemon: `swift run paseo-probe --help`.
        .executableTarget(name: "paseo-probe", dependencies: ["PaseoStore", "PaseoKit", "PaseoProtocol"]),
        // Captured daemon traffic shared by every test target. Test-only; never linked by the app.
        .target(name: "PaseoFixtures", path: "Tests/PaseoFixtures", resources: [.copy("Fixtures")]),
        .testTarget(name: "PaseoProtocolTests", dependencies: ["PaseoProtocol", "PaseoFixtures"]),
        // The relay tests need the responder half of Noise, which ships to nobody: it is written in
        // the test target against the same `Crypto` product PaseoKit uses.
        .testTarget(
            name: "PaseoKitTests",
            dependencies: [
                "PaseoKit", "PaseoProtocol", "PaseoFixtures",
                .product(name: "Crypto", package: "swift-crypto"),
            ]),
        .testTarget(
            name: "PaseoStoreTests", dependencies: ["PaseoStore", "PaseoKit", "PaseoProtocol", "PaseoFixtures"]),
        // Live host: runs only when a real daemon endpoint and credential are in the
        // environment (see docs/testing/LIVE-HOST.md). The suite is disabled otherwise, so a
        // plain `swift test` in core-tests skips it.
        .testTarget(
            name: "PaseoLiveTests",
            dependencies: ["PaseoStore", "PaseoKit", "PaseoProtocol"],
            resources: [.copy("Fixtures")]),
    ]
)
