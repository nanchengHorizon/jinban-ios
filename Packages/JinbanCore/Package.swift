// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "JinbanCore",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [.library(name: "JinbanCore", targets: ["JinbanCore"])],
    targets: [
        .target(name: "JinbanCore"),
        .testTarget(name: "JinbanCoreTests", dependencies: ["JinbanCore"])
    ]
)
