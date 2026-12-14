// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Retoken",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "RetokenCore",
            targets: ["RetokenCore"]
        ),
        .executable(
            name: "Toki",
            targets: ["RetokenApp"]
        )
    ],
    targets: [
        .target(
            name: "RetokenCore",
            path: "Sources/RetokenCore",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .executableTarget(
            name: "RetokenApp",
            dependencies: ["RetokenCore"],
            path: "Sources/RetokenApp",
            resources: [
                .copy("Resources/Icons")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "RetokenCoreTests",
            dependencies: ["RetokenCore"],
            path: "Tests/RetokenCoreTests",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
