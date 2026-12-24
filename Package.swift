// swift-tools-version:5.10
// Builds only the `wideawake` CLI, for Homebrew and other command line builds.
// The app and the helper daemon are built from the Xcode project (see project.yml);
// keep the CLI dependencies here in step with the `WideAwakeCLI` target there.
import PackageDescription

let package = Package(
    name: "WideAwakeCLI",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "wideawake", targets: ["WideAwakeCLI"])
    ],
    dependencies: [
        .package(path: "Packages/SharedKit"),
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.3.0")
    ],
    targets: [
        .executableTarget(
            name: "WideAwakeCLI",
            dependencies: [
                .product(name: "SharedKit", package: "SharedKit"),
                .product(name: "ArgumentParser", package: "swift-argument-parser")
            ],
            path: "Sources/CLI"
        )
    ]
)
