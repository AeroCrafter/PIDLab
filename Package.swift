// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PIDLab",
    platforms: [
        .macOS("26.0")
    ],
    products: [
        .executable(name: "PIDLab", targets: ["PIDLab"])
    ],
    targets: [
        .executableTarget(
            name: "PIDLab",
            path: "Sources/PIDLab",
            resources: [
                .process("Resources")
            ]
        ),
        .testTarget(name: "PIDLabTests", dependencies: ["PIDLab"])
    ]
)
