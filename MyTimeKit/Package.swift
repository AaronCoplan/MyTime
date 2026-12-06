// swift-tools-version: 6.0
import PackageDescription

// No third-party dependencies, by design. SQLite is the copy macOS ships.
let package = Package(
    name: "MyTimeKit",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "MyTimeCore", targets: ["MyTimeCore"]),
        .library(name: "MyTimeUI", targets: ["MyTimeUI"]),
    ],
    targets: [
        .target(name: "MyTimeCore"),
        .target(name: "MyTimeUI", dependencies: ["MyTimeCore"]),
        .executableTarget(name: "MyTimeSnapshots", dependencies: ["MyTimeUI"]),
        .testTarget(name: "MyTimeCoreTests", dependencies: ["MyTimeCore"]),
        .testTarget(name: "MyTimeUITests", dependencies: ["MyTimeUI"]),
    ]
)
