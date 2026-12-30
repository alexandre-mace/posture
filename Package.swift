// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "posture",
    platforms: [.macOS("14.4")],
    products: [
        .library(name: "PostureKit", targets: ["PostureKit"]),
        .executable(name: "Posture", targets: ["Posture"]),
    ],
    targets: [
        .target(name: "PostureKit"),
        .executableTarget(name: "Posture", dependencies: ["PostureKit"]),
        .testTarget(name: "PostureKitTests", dependencies: ["PostureKit"]),
    ]
)
