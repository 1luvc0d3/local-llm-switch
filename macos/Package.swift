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
        // The app's state, actions, process runner, Ollama client and SwiftUI views.
        .target(name: "SwitchApp", dependencies: ["SwitchCore"]),
        // The app itself: window and menu bar item.
        .executableTarget(name: "LocalLLMSwitch", dependencies: ["SwitchApp"]),
        // `swift run switch-demo <dir>`: renders the real views with scripted state into frames for the demo video.
        .executableTarget(name: "switch-demo", dependencies: ["SwitchApp", "SwitchCore"], path: "Sources/SwitchDemo"),
        .testTarget(name: "SwitchCoreTests", dependencies: ["SwitchCore"]),
        // `swift run switch-e2e`: checks the app's assumptions against a real Ollama (CI: e2e.yml).
        .executableTarget(name: "switch-e2e", dependencies: ["SwitchCore"], path: "Sources/SwitchE2E"),
    ]
)
