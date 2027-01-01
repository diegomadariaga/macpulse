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
        ),
        .executable(
            name: "MacPulseWidget",
            targets: ["MacPulseWidget"]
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
                .linkedFramework("Security"),
                .linkedFramework("UserNotifications"),
                .linkedFramework("Carbon")
            ]
        ),
        .executableTarget(
            name: "MacPulse",
            dependencies: ["MacPulseCore"],
            path: "Sources/MacPulse",
            resources: [
                .copy("Resources/PrivacyInfo.xcprivacy"),
                .copy("Resources/AppIcon.icns"),
                .copy("Resources/es.lproj"),
                .copy("Resources/en.lproj")
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("AppIntents")
            ]
        ),
        .executableTarget(
            name: "MacPulseWidget",
            dependencies: ["MacPulseCore"],
            path: "Sources/MacPulseWidget",
            linkerSettings: [
                .linkedFramework("SwiftUI"),
                .linkedFramework("WidgetKit")
            ]
        ),
        .testTarget(
            name: "MacPulseTests",
            dependencies: ["MacPulseCore"],
            path: "Tests/MacPulseTests"
        )
    ]
)
