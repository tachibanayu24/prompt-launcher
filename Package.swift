// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "PromptLauncher",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(path: "Vendor/KeyboardShortcuts"),  // patched: no resource bundle
        .package(url: "https://github.com/sindresorhus/LaunchAtLogin-Modern", from: "1.1.0"),
    ],
    targets: [
        .executableTarget(
            name: "PromptLauncher",
            dependencies: [
                "KeyboardShortcuts",
                .product(name: "LaunchAtLogin", package: "LaunchAtLogin-Modern"),
            ],
            path: "Sources/PromptLauncher",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "PromptLauncherTests",
            dependencies: ["PromptLauncher"],
            path: "Tests/PromptLauncherTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
