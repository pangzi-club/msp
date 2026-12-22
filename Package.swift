// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MSP",
    platforms: [.macOS(.v12)],
    products: [
        .library(name: "MSP", targets: ["MSP"]),
    ],
    targets: [
        .target(name: "MSP", path: "Sources/MSP"),
        .testTarget(name: "MSPTests", dependencies: ["MSP"], path: "Tests/MSPTests"),
    ]
)

