// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "AntigravityBar",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "AntigravityBar", targets: ["AntigravityBar"])
    ],
    targets: [
        .executableTarget(
            name: "AntigravityBar",
            path: "Sources/AntigravityBar",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("UserNotifications"),
                .linkedFramework("WebKit")
            ]
        )
    ]
)
