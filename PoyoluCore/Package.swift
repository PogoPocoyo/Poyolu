// swift-tools-version:5.10
import PackageDescription

// PoyoluCore holds Poyolu's pure, Foundation-only logic. PoyoluSync adds the
// Mozilla account and Firefox Sync protocol code, which also needs
// swift-crypto (CryptoKit on Apple platforms). Both build and test with
// `swift test` on Linux as well as on Apple platforms.
let package = Package(
    name: "PoyoluCore",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [
        .library(name: "PoyoluCore", targets: ["PoyoluCore"]),
        .library(name: "PoyoluSync", targets: ["PoyoluSync"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-crypto.git", "3.8.0"..<"5.0.0"),
    ],
    targets: [
        .target(name: "PoyoluCore"),
        .target(name: "PoyoluSync", dependencies: [
            "PoyoluCore",
            .product(name: "Crypto", package: "swift-crypto"),
            .product(name: "_CryptoExtras", package: "swift-crypto"),
        ]),
        .testTarget(name: "PoyoluCoreTests", dependencies: ["PoyoluCore"]),
        .testTarget(name: "PoyoluSyncTests", dependencies: ["PoyoluSync"]),
    ]
)
