// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "FlowLens",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .library(
            name: "FlowLensCore",
            targets: ["FlowLensCore"]
        ),
        .executable(
            name: "FlowLens",
            targets: ["FlowLensApp"]
        )
    ],
    targets: [
        .target(
            name: "FlowLensCore",
            path: "Sources/FlowLensCore"
        ),
        .executableTarget(
            name: "FlowLensApp",
            dependencies: ["FlowLensCore"],
            path: "Sources/FlowLensApp"
        ),
        .testTarget(
            name: "FlowLensCoreTests",
            dependencies: ["FlowLensCore"],
            path: "Tests/FlowLensCoreTests"
        )
    ]
)
