// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "MusicMenuBar",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(
            name: "MusicMenuBarCore",
            targets: ["MusicMenuBarCore"]
        ),
        .executable(
            name: "MusicMenuBar",
            targets: ["MusicMenuBar"]
        )
    ],
    dependencies: [
        .package(path: "../../ios/Packages/MusicCore")
    ],
    targets: [
        .target(
            name: "MusicMenuBarCore",
            dependencies: [
                .product(name: "MusicCore", package: "MusicCore")
            ]
        ),
        .executableTarget(
            name: "MusicMenuBar",
            dependencies: [
                "MusicMenuBarCore",
                .product(name: "MusicCore", package: "MusicCore")
            ]
        ),
        .testTarget(
            name: "MusicMenuBarTests",
            dependencies: [
                "MusicMenuBarCore",
                .product(name: "MusicCore", package: "MusicCore")
            ]
        )
    ]
)
