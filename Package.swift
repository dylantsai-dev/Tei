// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Tei",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "TeiCore",
            targets: ["TeiCore"]
        ),
        .executable(
            name: "Tei",
            targets: ["Tei"]
        ),
    ],
    targets: [
        .target(
            name: "TeiCore",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Carbon"),
                .linkedFramework("CoreImage"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("Metal"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("VideoToolbox"),
                .linkedFramework("WebKit"),
            ]
        ),
        .executableTarget(
            name: "Tei",
            dependencies: ["TeiCore"]
        ),
        .testTarget(
            name: "TeiCoreTests",
            dependencies: ["TeiCore"]
        ),
    ]
)
