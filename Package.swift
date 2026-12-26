// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Transmute",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(
            name: "TransmuteCore",
            targets: ["TransmuteCore"]
        ),
        .executable(
            name: "Transmute",
            targets: ["Transmute"]
        )
    ],
    targets: [
        .target(
            name: "TransmuteCore",
            path: "Sources/TransmuteCore"
        ),
        .executableTarget(
            name: "Transmute",
            dependencies: ["TransmuteCore"],
            path: "Sources/Transmute"
        ),
        .testTarget(
            name: "TransmuteCoreTests",
            dependencies: ["TransmuteCore"],
            path: "Tests/TransmuteCoreTests"
        )
    ]
)
