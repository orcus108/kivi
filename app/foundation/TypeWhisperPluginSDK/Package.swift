// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "TypeWhisperPluginSDK",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "TypeWhisperPluginSDK", type: .dynamic, targets: ["TypeWhisperPluginSDK"]),
        .library(name: "TypeWhisperPluginSDKTesting", targets: ["TypeWhisperPluginSDKTesting"]),
    ],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.17.5"),
    ],
    targets: [
        .target(name: "TypeWhisperPluginSDK"),
        .target(
            name: "TypeWhisperPluginSDKTesting",
            dependencies: ["TypeWhisperPluginSDK"]
        ),
        .target(
            name: "ParakeetPlugin",
            dependencies: [
                "TypeWhisperPluginSDK",
                .product(name: "FluidAudio", package: "FluidAudio"),
            ],
            path: "Plugins/ParakeetPlugin",
            exclude: ["Tests"],
            resources: [
                .process("Localizable.xcstrings"),
                .process("manifest.json"),
            ]
        ),
        .target(
            name: "FillerWordsPlugin",
            dependencies: ["TypeWhisperPluginSDK"],
            path: "Plugins/FillerWordsPlugin",
            exclude: ["Tests"],
            resources: [
                .process("manifest.json"),
            ]
        ),
        .testTarget(
            name: "TypeWhisperPluginSDKTests",
            dependencies: ["TypeWhisperPluginSDK"]
        ),
        .testTarget(
            name: "ParakeetPluginTests",
            dependencies: [
                "TypeWhisperPluginSDK",
                "TypeWhisperPluginSDKTesting",
                "ParakeetPlugin",
            ],
            path: "Plugins/ParakeetPlugin/Tests"
        ),
        .testTarget(
            name: "SpeechAnalyzerPluginTests",
            dependencies: [
                "TypeWhisperPluginSDK",
            ],
            path: "Plugins/SpeechAnalyzerPlugin/Tests"
        ),
        .testTarget(
            name: "FillerWordsPluginTests",
            dependencies: [
                "TypeWhisperPluginSDK",
                "TypeWhisperPluginSDKTesting",
                "FillerWordsPlugin",
            ],
            path: "Plugins/FillerWordsPlugin/Tests"
        ),
    ]
)
