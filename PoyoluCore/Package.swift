// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "PoyoluCore",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [.library(name: "PoyoluCore", targets: ["PoyoluCore"])],
    targets: [
        .target(name: "PoyoluCore"),
        .testTarget(name: "PoyoluCoreTests", dependencies: ["PoyoluCore"]),
    ]
)
