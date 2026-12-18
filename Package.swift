// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TrueMac",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "TrueMac", targets: ["TrueMac"]),
        .executable(name: "truemac-smc-helper", targets: ["TrueMacSMCHelper"])
    ],
    targets: [
        .executableTarget(
            name: "TrueMac",
            path: "Sources/TrueMac",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("IOKit"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("ColorSync"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("Carbon"),
                .linkedFramework("Network"),
                .linkedFramework("CoreImage"),
                .linkedFramework("CoreWLAN"),
                .linkedFramework("SystemConfiguration")
            ]
        ),
        .executableTarget(
            name: "TrueMacSMCHelper",
            path: "Sources/TrueMacSMCHelper",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("Foundation")
            ]
        )
    ]
)
