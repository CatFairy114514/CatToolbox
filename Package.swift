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
        .target(name: "UUDisplay", dependencies: ["ClipboardCore"]),
        .executableTarget(name: "CatToolbox", dependencies: ["ToolboxKit", "ClipboardCore", "UUDisplay"]),
        .executableTarget(
            name: "CatDisplaySession", dependencies: ["UUDisplay"], path: "Developer/DisplaySession"),
        .testTarget(name: "UUDisplayTests", dependencies: ["UUDisplay", "ClipboardCore"]),
        .testTarget(name: "ClipboardCoreTests", dependencies: ["ClipboardCore"]),
        .testTarget(name: "ToolboxKitTests", dependencies: ["ToolboxKit"]),
        .testTarget(
            name: "CatToolboxTests", dependencies: ["CatToolbox", "ClipboardCore", "ToolboxKit", "UUDisplay"]),
    ],
    swiftLanguageModes: [.v6]
)
