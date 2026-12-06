// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "SharedKit",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "SharedKit", targets: ["SharedKit"])
    ],
    targets: [
        .target(
            name: "SharedKit",
            path: "Sources/SharedKit"
        ),
        .testTarget(
            name: "SharedKitTests",
            dependencies: ["SharedKit"],
            path: "Tests/SharedKitTests"
        )
    ]
)
