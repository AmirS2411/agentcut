// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "VidRec",
    platforms: [.macOS("15.0")],
    products: [
        .executable(name: "VidRec", targets: ["VidRec"]),
        .executable(name: "vidrec-mcp", targets: ["VidRecMCP"]),
    ],
    targets: [
        .executableTarget(
            name: "VidRec",
            path: "Sources/VidRec",
            linkerSettings: [
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreMediaIO"),
                .linkedFramework("CoreImage"),
                .linkedFramework("Carbon"),
            ]
        ),
        .executableTarget(
            name: "VidRecMCP",
            path: "Sources/VidRecMCP"
        ),
    ]
)
