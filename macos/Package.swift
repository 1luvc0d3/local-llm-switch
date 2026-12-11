// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "LocalLLMSwitch",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "LocalLLMSwitch", targets: ["LocalLLMSwitch"]),
    ],
    targets: [
        // Pure logic: settings, scripts, status parsing, setup steps, download progress. Unit-tested.
        .target(name: "SwitchCore"),
        // The SwiftUI app: window, menu bar item, process and network calls.
        .executableTarget(name: "LocalLLMSwitch", dependencies: ["SwitchCore"]),
        .testTarget(name: "SwitchCoreTests", dependencies: ["SwitchCore"]),
    ]
)
