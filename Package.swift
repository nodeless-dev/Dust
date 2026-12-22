// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Dust",
    platforms: [.macOS(.v26)],
    dependencies: [.package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.0")],
    targets: [
        // Rules and data logic with no SwiftUI, so tests run without the app.
        .target(name: "DustKit"),
        .executableTarget(
            name: "Dust",
            dependencies: ["DustKit", .product(name: "Sparkle", package: "Sparkle")],
            // App code runs on the main thread unless you say otherwise.
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(name: "DustKitTests", dependencies: ["DustKit"]),
    ]
)
