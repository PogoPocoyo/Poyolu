// swift-tools-version:5.10
import PackageDescription

// PoyoluCore holds Poyolu's pure, Foundation-only logic so it can be built
// and tested with `swift test` on Linux as well as on Apple platforms.
let package = Package(
    name: "PoyoluCore",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [
        .library(name: "PoyoluCore", targets: ["PoyoluCore"]),
    ],
    targets: [
        .target(name: "PoyoluCore"),
        .testTarget(name: "PoyoluCoreTests", dependencies: ["PoyoluCore"]),
    ]
)
