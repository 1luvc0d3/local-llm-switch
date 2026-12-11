import SwiftUI
import SwitchApp

@main
struct LocalLLMSwitchApp: App {
    @StateObject private var state = AppState()

    var body: some Scene {
        Window("Local LLM Switch", id: "main") {
            ContentView().environmentObject(state)
        }
        .defaultSize(width: 440, height: 800)
        .windowResizability(.contentMinSize)

        MenuBarExtra {
            MenuBarMenu().environmentObject(state)
        } label: {
            MenuBarLabel().environmentObject(state)
        }
    }
}
