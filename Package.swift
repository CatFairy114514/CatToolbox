// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "CatToolbox",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "CatToolbox", targets: ["CatToolbox"]),
        .library(name: "ToolboxKit", targets: ["ToolboxKit"]),
        .library(name: "ClipboardCore", targets: ["ClipboardCore"]),
    ],
    targets: [
        .target(name: "ToolboxKit"),
        .target(name: "ClipboardCore"),
        .executableTarget(name: "CatToolbox", dependencies: ["ToolboxKit", "ClipboardCore"]),
        .testTarget(name: "ClipboardCoreTests", dependencies: ["ClipboardCore"]),
        .testTarget(name: "ToolboxKitTests", dependencies: ["ToolboxKit"]),
        .testTarget(name: "CatToolboxTests", dependencies: ["CatToolbox", "ClipboardCore", "ToolboxKit"]),
    ],
    swiftLanguageModes: [.v6]
)
