// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PanelProbe",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "PanelProbeCore", targets: ["PanelProbeCore"]),
        .executable(name: "PanelHost", targets: ["PanelHost"]),
        .executable(name: "axprobe", targets: ["axprobe"]),
        .executable(name: "PanelProbeCoreTests", targets: ["PanelProbeCoreTests"])
    ],
    targets: [
        .target(name: "PanelProbeCore"),
        .executableTarget(name: "PanelHost", dependencies: ["PanelProbeCore"], exclude: ["Info.plist"]),
        .executableTarget(name: "axprobe", dependencies: ["PanelProbeCore"]),
        .executableTarget(
            name: "PanelProbeCoreTests",
            dependencies: ["PanelProbeCore"],
            path: "Tests/PanelProbeCoreTests"
        )
    ]
)
