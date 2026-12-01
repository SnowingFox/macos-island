// swift-tools-version: 5.9
import PackageDescription

// CodeIsland (https://github.com/wxtsky/CodeIsland, MIT) vendored as a library
// for the island app. See UPSTREAM for the commit the sources came from.
let package = Package(
    name: "CodeIslandKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "CodeIslandKit", targets: ["CodeIsland"]),
        .executable(name: "codeisland-bridge", targets: ["codeisland-bridge"]),
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle.git", from: "2.6.0"),
        .package(url: "https://github.com/jpsim/Yams.git", from: "5.0.0"),
    ],
    targets: [
        .target(
            name: "CodeIslandCore",
            path: "Sources/CodeIslandCore"
        ),
        .target(
            name: "CodeIsland",
            dependencies: [
                "CodeIslandCore",
                .product(name: "Sparkle", package: "Sparkle"),
                .product(name: "Yams", package: "Yams"),
            ],
            path: "Sources/CodeIsland",
            resources: [
                .copy("Resources")
            ]
        ),
        .executableTarget(
            name: "codeisland-bridge",
            dependencies: ["CodeIslandCore"],
            path: "Sources/CodeIslandBridge"
        ),
    ]
)
