// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PanelHelper",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "PanelHelperCore", targets: ["PanelHelperCore"]),
        .executable(name: "PanelHelper", targets: ["PanelHelper"]),
        .executable(name: "PanelHelperCoreTests", targets: ["PanelHelperCoreTests"]),
        .executable(name: "UpdateHarness", targets: ["UpdateHarness"])
    ],
    dependencies: [
        .package(path: "../PanelProbe")
    ],
    targets: [
        .target(
            name: "PanelHelperCore",
            dependencies: [
                .product(name: "PanelProbeCore", package: "PanelProbe")
            ],
            linkerSettings: [
                .linkedFramework("ServiceManagement")
            ]
        ),
        .executableTarget(
            name: "PanelHelper",
            dependencies: ["PanelHelperCore"],
            exclude: ["Info.plist"]
        ),
        .executableTarget(
            name: "PanelHelperCoreTests",
            dependencies: ["PanelHelperCore"],
            path: "Tests/PanelHelperCoreTests"
        ),
        .executableTarget(
            name: "UpdateHarness",
            dependencies: ["PanelHelperCore"],
            path: "Sources/UpdateHarness"
        )
    ]
)
