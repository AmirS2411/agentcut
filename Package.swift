// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "AgentCut",
    platforms: [.macOS("15.0")],
    products: [
        .executable(name: "AgentCut", targets: ["AgentCut"]),
        .executable(name: "agentcut-mcp", targets: ["AgentCutMCP"]),
    ],
    targets: [
        .executableTarget(
            name: "AgentCut",
            path: "Sources/AgentCut",
            linkerSettings: [
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreMediaIO"),
                .linkedFramework("CoreImage"),
                .linkedFramework("Carbon"),
            ]
        ),
        .executableTarget(
            name: "AgentCutMCP",
            path: "Sources/AgentCutMCP"
        ),
    ]
)
