// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "NothingAudioHub",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "NothingAudioHubCore",
            targets: ["NothingAudioHubCore"]
        ),
        .library(
            name: "NothingAudioHubHardware",
            targets: ["NothingAudioHubHardware"]
        ),
        .executable(
            name: "NothingAudioHubApp",
            targets: ["NothingAudioHubApp"]
        ),
        .executable(
            name: "Phase1Harness",
            targets: ["Phase1Harness"]
        ),
    ],
    targets: [
        .target(
            name: "CLockFreeRingBuffer"
        ),
        .target(
            name: "NothingAudioHubCore",
            resources: [
                .copy("Resources/acoustic_profiles.json")
            ]
        ),
        .target(
            name: "NothingAudioHubHardware",
            dependencies: [
                "NothingAudioHubCore",
                "CLockFreeRingBuffer",
            ],
            linkerSettings: [
                .linkedFramework("IOBluetooth"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("AppKit"),
            ]
        ),
        .executableTarget(
            name: "NothingAudioHubApp",
            dependencies: [
                "NothingAudioHubCore",
                "NothingAudioHubHardware",
            ],
            linkerSettings: [
                .linkedFramework("SwiftUI"),
                .linkedFramework("AppKit"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("IOBluetooth"),
                .linkedFramework("CoreAudio"),
            ]
        ),
        .executableTarget(
            name: "Phase1Harness",
            dependencies: [
                "NothingAudioHubCore",
                "NothingAudioHubHardware",
            ]
        ),
        .testTarget(
            name: "NothingAudioHubCoreTests",
            dependencies: [
                "NothingAudioHubCore",
                "CLockFreeRingBuffer",
            ]
        ),
    ]
)
