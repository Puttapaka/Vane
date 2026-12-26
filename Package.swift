// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Vane",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "VaneCore", targets: ["VaneCore"]),
        .executable(name: "Vane", targets: ["Vane"]),
        .executable(name: "vane-smc-helper", targets: ["VaneHelper"])
    ],
    targets: [
        .target(
            name: "VaneCore",
            path: "Sources/Vane",
            exclude: [
                "MenuBar",
                "UI",
                "VaneApp.swift"
            ],
            sources: [
                "Core/Models.swift",
                "Core/ThermalCurve.swift",
                "Core/Airflow.swift",
                "Core/Automation.swift",
                "Core/BusyApps.swift",
                "Core/ChipInfo.swift",
                "Core/DayHistory.swift",
                "Core/FanCheck.swift",
                "Core/FanController.swift",
                "SMC/SMCClient.swift",
                "SMC/PrivilegedWriter.swift"
            ],
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("Foundation")
            ]
        ),
        .executableTarget(
            name: "Vane",
            dependencies: ["VaneCore"],
            path: "Sources/Vane",
            exclude: [
                "Core/Models.swift",
                "Core/ThermalCurve.swift",
                "Core/Airflow.swift",
                "Core/Automation.swift",
                "Core/BusyApps.swift",
                "Core/ChipInfo.swift",
                "Core/DayHistory.swift",
                "Core/FanCheck.swift",
                "Core/FanController.swift",
                "SMC/SMCClient.swift",
                "SMC/PrivilegedWriter.swift"
            ],
            sources: [
                "UI",
                "MenuBar",
                "VaneApp.swift"
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("QuartzCore")
            ]
        ),
        .executableTarget(
            name: "VaneHelper",
            path: "Sources/VaneHelper",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("Foundation")
            ]
        ),
        .testTarget(
            name: "VaneTests",
            dependencies: ["VaneCore"],
            path: "Tests/VaneTests"
        )
    ]
)
