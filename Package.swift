// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "BongoType",
    platforms: [
        .macOS(.v14)
    ],
    targets: [
        .executableTarget(
            name: "BongoType",
            resources: [
                .process("Resources")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
    ]
)
