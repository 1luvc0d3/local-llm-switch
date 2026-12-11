import SwiftUI
import SwitchCore

enum Palette {
    static let sky = Color(red: 0.31, green: 0.70, blue: 0.91)
    static let hot = Color(red: 1.0, green: 0.48, blue: 0.10)
    static let ok = Color(red: 0.20, green: 0.66, blue: 0.42)
}

private struct Card: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color(nsColor: .separatorColor), lineWidth: 1))
    }
}
extension View { func card() -> some View { modifier(Card()) } }

/// Where named controls sit, so the demo recorder can move its pointer to them. Costs nothing in the app.
public struct DemoTargetKey: PreferenceKey {
    public static let defaultValue: [String: Anchor<CGRect>] = [:]
    public static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}
extension View {
    func demoTarget(_ id: String) -> some View { anchorPreference(key: DemoTargetKey.self, value: .bounds) { [id: $0] } }
}

public struct ContentView: View {
    public init() {}
    @EnvironmentObject var state: AppState

    public var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 12) {
                    PowerSection().id("power")
                    if state.system != nil {
                        SetupSection().id("setup")
                        if state.job != nil { JobSection().id("job") }
                        MemorySection().id("memory")
                        ModelsSection().id("models")
                        WebUISection()
                        SettingsSection()
                    }
                    if !state.message.isEmpty {
                        Text(state.message)
                            .font(.callout)
                            .foregroundStyle(state.messageIsError ? Palette.hot : .secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .padding(.horizontal, 4)
                    }
                }
                .padding(16)
            }
            .onChange(of: state.demoScrollRequest) {
                guard let id = state.demoScrollTarget else { return }
                withAnimation(.easeInOut(duration: 0.6)) { proxy.scrollTo(id, anchor: id == "job" ? .bottom : .top) }
            }
        }
        .frame(minWidth: 380, idealWidth: 440, minHeight: 520, idealHeight: 800)
    }
}

// MARK: Power

struct PowerSection: View {
    @EnvironmentObject var state: AppState
    @State private var pulse = false

    private var title: String {
        guard let s = state.system else { return "Checking…" }
        if state.otherOllama { return "Another Ollama is on" }
        if !s.plistExists { return "Finish setup" }
        return state.isOn ? "Ollama is on" : s.serviceLoaded ? "Starting…" : "Ollama is off"
    }
    private var subtitle: String {
        guard let s = state.system else { return "" }
        if state.otherOllama { return "Port \(Config.ollamaPort) is held by another Ollama (the Ollama app or brew services). Quit it so this switch controls the server." }
        if !s.plistExists { return "Install what's missing below, then use the switch." }
        if state.isOn {
            let n = state.ollama.running.count
            return n == 0 ? "Running, no model in memory (0 GB)" : "\(n) model loaded · \(formatGB(state.ollama.usedBytes)) in memory"
        }
        return "Memory is free for other work"
    }

    var body: some View {
        VStack(spacing: 12) {
            Button(action: state.togglePower) {
                ZStack {
                    Circle()
                        .fill(state.isOn ? Palette.sky : Color.gray.opacity(0.35))
                        .shadow(color: state.isOn ? Palette.sky.opacity(0.5) : .black.opacity(0.15), radius: 16, y: 8)
                    Image(systemName: "power").font(.system(size: 58, weight: .semibold)).foregroundStyle(.white)
                }
                .frame(width: 150, height: 150)
                .opacity(state.busy && pulse ? 0.6 : 1)
            }
            .buttonStyle(.plain)
            .disabled(state.locked || !state.serviceReady)
            .accessibilityLabel(state.isOn ? "Shut down Ollama" : "Turn on Ollama")
            .demoTarget("power")
            .onAppear { withAnimation(.easeInOut(duration: 0.9).repeatForever()) { pulse = true } }

            Text(title).font(.system(size: 24, weight: .semibold))
            Text(subtitle).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 340)
        }
        .padding(.top, 8)
        .padding(.bottom, 6)
    }
}

// MARK: Setup

struct SetupSection: View {
    @EnvironmentObject var state: AppState

    private var summary: String {
        let steps = state.steps
        let todo = steps.filter { !$0.optional && $0.needsWork }.count
        if todo > 0 { return "\(todo) step\(todo > 1 ? "s" : "") left" }
        return steps.contains { $0.optional && $0.needsWork } ? "Ready · optional extras available" : "All set"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { state.setupExpanded.toggle() }
            } label: {
                HStack {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .rotationEffect(.degrees(state.setupExpanded ? 90 : 0))
                        .foregroundStyle(.secondary)
                    Text("Setup").font(.headline)
                    Spacer()
                    Text(summary).font(.callout).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Setup, \(summary)")
            .accessibilityHint(state.setupExpanded ? "Collapse" : "Expand")

            if state.setupExpanded {
                ForEach(Array(state.steps.enumerated()), id: \.element.id) { i, step in
                    if i == 4 { Text("Optional: browser chat").font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 10) }
                    if i > 0 && i != 4 { Divider() }
                    StepRow(step: step)
                }
                .padding(.top, 6)
            }
        }
        .card()
    }
}

struct StepRow: View {
    @EnvironmentObject var state: AppState
    let step: SetupStep

    private var icon: (String, Color) {
        switch step.state {
        case .ok: return ("checkmark.circle.fill", Palette.ok)
        case .missing, .outdated: return ("exclamationmark.circle.fill", Palette.hot)
        case .unknown: return ("questionmark.circle", .secondary)
        }
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: icon.0).foregroundStyle(icon.1).font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(step.title).fontWeight(.medium)
                Text(step.detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if let blocked = step.blockedBy {
                Text(blocked).font(.callout).foregroundStyle(.secondary)
            } else if let action = step.action, let label = step.buttonTitle {
                Group {
                    if step.needsWork {
                        Button(label) { state.perform(action) }.buttonStyle(.borderedProminent).tint(Palette.sky).disabled(state.locked)
                    } else {
                        Button(label) { state.perform(action) }.disabled(state.locked)
                    }
                }
                .demoTarget("step.\(step.id)")
            }
        }
        .padding(.vertical, 8)
    }
}

// MARK: Task card

struct JobSection: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        if let job = state.job {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(job.title).font(.headline).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if job.phase == .failed, job.terminalFallback != nil {
                        Button("Run in Terminal Instead", action: state.runJobInTerminal)
                    }
                    Button(job.phase == .running ? "Cancel" : "Close", action: state.cancelOrCloseJob)
                }
                if let f = job.fraction { ProgressView(value: f).tint(Palette.sky) }
                else if job.phase == .running { ProgressView().progressViewStyle(.linear).tint(Palette.sky) }
                Text(job.note).font(.callout).foregroundStyle(job.phase == .failed ? Palette.hot : .secondary)
                if !job.lines.isEmpty {
                    ScrollViewReader { proxy in
                        ScrollView {
                            Text(job.lines.suffix(80).joined(separator: "\n"))
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(8)
                            Color.clear.frame(height: 1).id("end")
                        }
                        .frame(maxHeight: 160)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
                        .onChange(of: job.lines.count) { proxy.scrollTo("end") }
                    }
                }
            }
            .card()
        }
    }
}

// MARK: Memory

struct MemorySection: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        let total = Double(state.system?.totalMemory ?? 0)
        let free = state.system?.memoryFreePercent
        let llm = total > 0 ? min(1, Double(state.ollama.usedBytes) / total) : 0
        let other = free.map { max(0, (100 - Double($0)) / 100 - llm) } ?? 0
        let tight = (free ?? 100) < 20
        VStack(alignment: .leading, spacing: 8) {
            Text("Mac memory").font(.headline)
            GeometryReader { g in
                HStack(spacing: 0) {
                    Rectangle().fill(Palette.sky).frame(width: g.size.width * llm)
                    Rectangle().fill(tight ? Palette.hot : Color.secondary.opacity(0.6)).frame(width: g.size.width * other)
                    Spacer(minLength: 0)
                }
            }
            .frame(height: 12)
            .background(Color.secondary.opacity(0.18))
            .clipShape(Capsule())
            HStack(spacing: 14) {
                Label { Text("LLM ") + Text(formatGB(state.ollama.usedBytes)).bold() } icon: { Circle().fill(Palette.sky).frame(width: 9) }
                Label { Text("Everything else") } icon: { Circle().fill(tight ? Palette.hot : Color.secondary).frame(width: 9) }
                if let free { Text("Free ") + Text("\(free)%").bold() + Text(" of \(formatGB(UInt64(total)))\(tight ? " · tight" : "")") }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        .card()
    }
}

// MARK: Models

struct ModelsSection: View {
    @EnvironmentObject var state: AppState
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Models").font(.headline)
                Spacer()
                Button("Unload All", action: state.unloadAll).disabled(state.locked || state.ollama.running.isEmpty)
                    .demoTarget("unload-all")
            }
            if !state.ollama.up {
                Text(state.serviceReady ? "Turn Ollama on to see and download models." : "Finish setup to download models.")
                    .foregroundStyle(.secondary)
            } else {
                let running = Set(state.ollama.running.map(\.name))
                let total = state.system?.totalMemory ?? 0
                ForEach(state.ollama.installed, id: \.name) { m in
                    let on = running.contains(m.name)
                    HStack(spacing: 8) {
                        Text(m.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        if on { Tag(text: "in memory", color: Palette.sky) }
                        else if total > 0, Double(m.size ?? 0) > Double(total) * 0.6 { Tag(text: "tight fit", color: Palette.hot) }
                        Text(formatGB(m.size ?? 0)).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                        Button(on ? "Unload" : "Load") { on ? state.unload(m.name) : state.load(m.name) }.disabled(state.locked)
                            .demoTarget("model.\(m.name)")
                    }
                    .padding(.vertical, 4)
                }
                if !state.missingRecommended.isEmpty {
                    Text("Recommended").font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 6)
                    ForEach(state.missingRecommended) { m in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(m.name).fontWeight(.medium)
                                Text(m.role).font(.callout).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("~\(m.gigabytes) GB").font(.callout).foregroundStyle(.secondary)
                            Button("Download") { state.pull(m.tag) }.disabled(state.locked)
                                .demoTarget("pull.\(m.tag)")
                        }
                        .padding(.vertical, 4)
                    }
                }
                if state.ollama.installed.isEmpty && state.missingRecommended.isEmpty {
                    Text("No models downloaded.").foregroundStyle(.secondary)
                }
            }
            HStack {
                TextField("Download another model, e.g. gemma4:e4b", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(download)
                Button("Download", action: download).disabled(state.locked || !state.serviceReady || name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.top, 6)
        }
        .card()
    }

    private func download() {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        state.pull(n)
        if isValidModelName(n) { name = "" }
    }
}

struct Tag: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text).font(.caption.weight(.semibold)).foregroundStyle(.black.opacity(0.8))
            .padding(.horizontal, 8).padding(.vertical, 1)
            .background(Capsule().fill(color))
    }
}

// MARK: Open WebUI and settings

struct WebUISection: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        let s = state.system ?? SystemStatus()
        let w = s.webUI
        let text: String = {
            switch w {
            case .running: return "Running at localhost:\(Config.webUIPort)"
            case .stopped: return "Stopped"
            case .missing: return "Not installed (see Setup)"
            case .unknown: return "OrbStack is starting…"
            case .vmOff: return s.orbStackInstalled ? "Stopped" : "Not installed (see Setup)"
            }
        }() + (s.orbStackRunning ? " · OrbStack running" : s.orbStackInstalled ? " · OrbStack off" : "")
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Open WebUI").font(.headline)
                Text(text).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Open", action: state.openWebUI).disabled(w != .running)
            Button(w == .running ? "Stop" : "Start", action: state.toggleWebUI)
                .disabled(state.locked || w == .missing || w == .unknown || !s.orbStackInstalled)
        }
        .card()
    }
}

struct SettingsSection: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Start Ollama when I log in", isOn: Binding(
                get: { state.serviceReady && (state.system?.loginEnabled ?? false) },
                set: { state.setLogin($0) }))
                .disabled(state.locked || !state.serviceReady)
            Toggle("Shutting down also stops Open WebUI", isOn: $state.stopWebUIOnShutdown)
        }
        .toggleStyle(.checkbox)
        .card()
    }
}

// MARK: Menu bar

public struct MenuBarLabel: View {
    public init() {}
    @EnvironmentObject var state: AppState
    public var body: some View {
        let used = state.ollama.usedBytes
        if state.isOn && used > 0 {
            Label(String(format: "%.0fG", Double(used) / 1_073_741_824), systemImage: "power.circle.fill").labelStyle(.titleAndIcon)
        } else {
            Image(systemName: state.isOn ? "power.circle.fill" : "power.circle")
        }
    }
}

public struct MenuBarMenu: View {
    public init() {}
    @EnvironmentObject var state: AppState
    @Environment(\.openWindow) private var openWindow

    public var body: some View {
        Text(state.job != nil ? "Task running: \(state.job!.title)" : state.isOn ? "Ollama on · \(formatGB(state.ollama.usedBytes))" : "Ollama off")
        Divider()
        Button(state.isOn || (state.system?.serviceLoaded ?? false) ? "Shut Down" : "Turn On", action: state.togglePower)
            .disabled(state.locked || !state.serviceReady)
        Button("Unload Models", action: state.unloadAll).disabled(state.locked || state.ollama.running.isEmpty)
        Button("Open Open WebUI", action: state.openWebUI).disabled(state.system?.webUI != .running)
        Divider()
        Button("Show Window") { openWindow(id: "main"); NSApp.activate() }
        Button("Quit Local LLM Switch") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}
