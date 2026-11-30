// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Orb",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "Orb", targets: ["Orb"])],
    targets: [
        .target(name: "OrbCore"),
        .executableTarget(name: "Orb", dependencies: ["OrbCore"], linkerSettings: [
            .linkedFramework("AppKit", .when(platforms: [.macOS])),
            .linkedFramework("IOKit", .when(platforms: [.macOS])),
            .linkedFramework("CoreGraphics", .when(platforms: [.macOS])),
            .linkedFramework("Carbon", .when(platforms: [.macOS]))
        ]),
        .testTarget(name: "OrbCoreTests", dependencies: ["OrbCore"])
    ]
)
