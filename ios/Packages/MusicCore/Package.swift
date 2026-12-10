// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "MusicCore",
    platforms: [
        .iOS(.v26),
        .macOS(.v15)
    ],
    products: [
        .library(
            name: "MusicCore",
            targets: ["MusicCore"]
        )
    ],
    targets: [
        .target(
            name: "MusicCore",
            resources: [
                .copy("Resources/JSShims")
            ]
        ),
        .testTarget(
            name: "MusicCoreTests",
            dependencies: ["MusicCore"]
        )
    ]
)
