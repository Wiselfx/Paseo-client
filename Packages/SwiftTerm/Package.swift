// swift-tools-version: 6.2
import PackageDescription

// Paseo's vendored SwiftTerm. Based on upstream 92cbebc (migueldeicaza/SwiftTerm, "iOS: keep
// delete repeating over text the program wrote", #861), plus the patches listed in PATCHES.md.
// Only the Apple library target is kept: the Linux/Windows/WASM products, the sample executables,
// the tests and the portable-graphics traits are not needed to build the app.
let package = Package(
    name: "SwiftTerm",
    platforms: [
        .iOS(.v14),
        .macOS(.v11),
        .tvOS(.v13),
        .visionOS(.v1),
    ],
    products: [
        .library(name: "SwiftTerm", targets: ["SwiftTerm"])
    ],
    targets: [
        .target(
            name: "SwiftTerm",
            path: "Sources/SwiftTerm",
            exclude: [
                "Mac/README.md",
                "Apple/Metal/Shaders.metal",
            ],
            plugins: [
                .plugin(name: "SwiftTermBuildInfoPlugin")
            ]),
        .executableTarget(
            name: "SwiftTermBuildInfoGenerator",
            path: "Sources/SwiftTermBuildInfoGenerator"),
        .plugin(
            name: "SwiftTermBuildInfoPlugin",
            capability: .buildTool(),
            dependencies: ["SwiftTermBuildInfoGenerator"]),
    ],
    swiftLanguageModes: [.v6])
