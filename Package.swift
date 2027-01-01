// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MacPulse",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "MacPulseCore",
            targets: ["MacPulseCore"]
        ),
        .executable(
            name: "MacPulse",
            targets: ["MacPulse"]
        )
    ],
    targets: [
        .target(
            name: "MacPulseCore",
            path: "Sources/MacPulseCore",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("Network"),
                .linkedFramework("CoreWLAN"),
                .linkedFramework("AppKit"),
                .linkedFramework("Security")
            ]
        ),
        .executableTarget(
            name: "MacPulse",
            dependencies: ["MacPulseCore"],
            path: "Sources/MacPulse",
            resources: [
                .copy("Resources/PrivacyInfo.xcprivacy"),
                .copy("Resources/AppIcon.icns")
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI")
            ]
        ),
        .testTarget(
            name: "MacPulseTests",
            dependencies: ["MacPulseCore"],
            path: "Tests/MacPulseTests"
        )
    ]
)
