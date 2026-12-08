// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "StickerDay",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "StickerDayModels",
            targets: ["StickerDayModels"]
        ),
        .executable(
            name: "StickerDayModelSmokeTests",
            targets: ["StickerDayModelSmokeTests"]
        ),
        .executable(
            name: "StickerDayApp",
            targets: ["StickerDayApp"]
        )
    ],
    targets: [
        .target(
            name: "StickerDayModels"
        ),
        .executableTarget(
            name: "StickerDayApp",
            dependencies: ["StickerDayModels"],
            resources: [
                .process("Assets.xcassets"),
                .copy("Resources/LaunchScreen.storyboard"),
                .copy("Resources/Fonts/SiyinSong-Regular.otf"),
                .copy("Resources/Fonts/CheeseFoamOolongSongLite-Bold.ttf")
            ]
        ),
        .executableTarget(
            name: "StickerDayModelSmokeTests",
            dependencies: ["StickerDayModels"]
        )
    ]
)
