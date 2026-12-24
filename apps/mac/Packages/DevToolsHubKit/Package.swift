// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DevToolsHubKit",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "Core", targets: ["Core"]),
        .library(name: "DevTools", targets: ["DevTools"]),
        .library(name: "Clipboard", targets: ["Clipboard"]),
        .library(name: "Windows", targets: ["Windows"]),
        .library(name: "Links", targets: ["Links"]),
        .library(name: "Awake", targets: ["Awake"]),
        .library(name: "Spaces", targets: ["Spaces"]),
    ],
    targets: [
        .target(name: "Core"),
        .target(name: "Windows"),
        .target(name: "Clipboard", resources: [.copy("Resources/file-icons.json"), .copy("Resources/FileIconsLicense.txt")]),
        .target(name: "Links"),
        .target(name: "Awake", linkerSettings: [.linkedFramework("IOKit")]),
        .target(name: "Spaces"),
        .target(name: "DevTools", resources: [.copy("Resources/formatters.js"), .copy("Resources/ThirdPartyNotices.txt")],
                linkerSettings: [.linkedLibrary("xml2")]),
        .testTarget(name: "CoreTests", dependencies: ["Core"]),
        .testTarget(name: "ClipboardTests", dependencies: ["Clipboard"]),
        .testTarget(name: "DevToolsTests", dependencies: ["DevTools"]),
        .testTarget(name: "WindowsTests", dependencies: ["Windows"]),
        .testTarget(name: "LinksTests", dependencies: ["Links"]),
        .testTarget(name: "AwakeTests", dependencies: ["Awake"]),
        .testTarget(name: "SpacesTests", dependencies: ["Spaces"]),
    ]
)
