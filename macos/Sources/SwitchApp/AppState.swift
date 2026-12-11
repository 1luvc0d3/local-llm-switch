import AppKit
import SwiftUI
import SwitchCore

/// A long task shown in the task card: an install, a container download or a model download.
public struct Job {
    public enum Phase { case running, succeeded, failed }
    public var title: String
    public var lines: [String] = []
    public var fraction: Double?
    public var note = "Keep this app open until it finishes; quitting stops the task."
    public var phase: Phase = .running
    public var terminalFallback: String?
    public var cancelled = false
    public init(title: String, terminalFallback: String? = nil) { self.title = title; self.terminalFallback = terminalFallback }
}

@MainActor
public final class AppState: ObservableObject {
    @Published private(set) var system: SystemStatus?
    @Published private(set) var ollama = OllamaSnapshot.down
    @Published private(set) var busy = false
    @Published private(set) var message = ""
    @Published private(set) var messageIsError = false
    @Published public internal(set) var job: Job?
    @Published var setupExpanded = false
    /// Demo only: the section the window scrolls to, and a counter so the same section can be asked for again.
    @Published private(set) var demoScrollTarget: String?
    @Published private(set) var demoScrollRequest = 0

    /// Scrolls the window to a section ("power", "setup", "job", "memory", "models"). Demo mode only.
    public func demoScroll(to id: String) {
        guard isDemo else { return }
        demoScrollTarget = id
        demoScrollRequest += 1
    }
    @Published var stopWebUIOnShutdown: Bool {
        didSet { UserDefaults.standard.set(stopWebUIOnShutdown, forKey: "stopWebUIOnShutdown") }
    }

    private var cancelJob: (() -> Void)?
    private var refreshing = false
    private var expandedOnce = false

    /// When true, nothing runs: no polling, no commands. The demo recorder drives the state with `demo(...)`.
    public let isDemo: Bool

    public init(demo: Bool = false) {
        isDemo = demo
        stopWebUIOnShutdown = demo ? true : UserDefaults.standard.object(forKey: "stopWebUIOnShutdown") as? Bool ?? true
        if demo { return }
        Task { [weak self] in
            while let self, !Task.isCancelled {
                await self.refresh()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    /// Sets state directly, for the demo recorder. Ignored outside demo mode.
    public func demo(system: SystemStatus? = nil, ollama: OllamaSnapshot? = nil, busy: Bool? = nil,
                     message: String? = nil, error: Bool = false, job: Job?? = nil, setupExpanded: Bool? = nil) {
        guard isDemo else { return }
        if let system { self.system = system }
        if let ollama { self.ollama = ollama }
        if let busy { self.busy = busy }
        if let message { self.message = message; messageIsError = error }
        if let job { self.job = job }
        if let setupExpanded { self.setupExpanded = setupExpanded }
    }

    // MARK: Derived state

    var locked: Bool { busy || job != nil }
    var steps: [SetupStep] { system.map { setupSteps($0, ollama) } ?? [] }
    var serviceReady: Bool { system?.plistExists ?? false }
    var isOn: Bool { ollama.up }
    /// Port 11434 answers, but not from this app's service.
    var otherOllama: Bool { ollama.up && !(system?.serviceLoaded ?? false) }
    var missingRecommended: [RecommendedModel] { ollama.up ? Config.models.filter { !ollama.has($0.tag) } : [] }

    func refresh() async {
        guard !refreshing, !isDemo else { return }
        refreshing = true
        async let status = Shell.run(Scripts.status, timeout: 10)
        async let snap = OllamaClient.snapshot()
        let (r, s) = await (status, snap)
        system = SystemStatus.parse(r.out, totalMemory: ProcessInfo.processInfo.physicalMemory)
        ollama = s
        if !expandedOnce, steps.prefix(4).contains(where: \.needsWork) { setupExpanded = true; expandedOnce = true }
        refreshing = false
    }

    private func say(_ text: String, error: Bool = false) { message = text; messageIsError = error }

    /// Runs a quick action, one at a time, then refreshes.
    private func act(_ label: String, _ op: @escaping () async throws -> String) {
        guard !locked, !isDemo else { return }
        busy = true
        say(label)
        Task {
            do { say(try await op()) } catch { say(error.localizedDescription, error: true) }
            busy = false
            await refresh()
        }
    }

    // MARK: Power

    func togglePower() { isOn || (system?.serviceLoaded ?? false) ? shutDown() : turnOn() }

    func turnOn() { act("Starting Ollama…") { try await self.startService() } }

    private func startService() async throws -> String {
        let r = await Shell.run(Scripts.startService(keepLoginDisabled: !(system?.loginEnabled ?? true)), timeout: 25)
        guard r.ok else { throw AppError("Ollama didn't answer in 15 s. Check ~/Library/Logs/ollama/ollama.err.log") }
        return "Ollama is on. Models load when you first use them."
    }

    func shutDown() {
        act("Shutting down…") {
            let orbWasOn = self.system?.orbStackRunning ?? false
            for m in self.ollama.running { try? await OllamaClient.setKeepAlive(m.name, 0) }
            _ = await Shell.run(Scripts.stopService)
            if self.stopWebUIOnShutdown, self.system?.webUI == .running { _ = await Shell.run(Scripts.stopWebUI, timeout: 40) }
            guard orbWasOn else { return "Off. Memory is freed." }
            let others = await Shell.run(Scripts.otherContainers, timeout: 10).out
                .split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard self.confirmStopOrbStack(others) else { return "Off. OrbStack is still running." }
            self.say("Stopping OrbStack…")
            _ = await Shell.run(Scripts.stopOrbStack, timeout: 60)
            return "Off. Ollama and OrbStack are stopped; memory is freed."
        }
    }

    private func confirmStopOrbStack(_ others: [String]) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Stop OrbStack too?"
        alert.informativeText = "OrbStack keeps about 1–2 GB of memory while it runs. "
            + (others.isEmpty ? "No other containers are running in it."
               : "Also running in OrbStack: \(others.joined(separator: ", ")). Stopping OrbStack stops these too.")
        alert.addButton(withTitle: "Keep It Running")
        alert.addButton(withTitle: "Stop OrbStack")
        NSApp.activate()
        return alert.runModal() == .alertSecondButtonReturn
    }

    func setLogin(_ on: Bool) {
        act(on ? "Turning on start at login…" : "Turning off start at login…") {
            _ = await Shell.run(Scripts.setLogin(on))
            return on ? "Ollama will start when you log in." : "Ollama won't start at login. Use the switch when you need it."
        }
    }

    // MARK: Models

    func unloadAll() {
        act("Unloading models…") {
            for m in self.ollama.running { try await OllamaClient.setKeepAlive(m.name, 0) }
            return "Models unloaded. Ollama is still running (it uses almost no memory idle)."
        }
    }

    func unload(_ name: String) {
        act("Unloading \(name)…") { try await OllamaClient.setKeepAlive(name, 0); return "\(name) unloaded." }
    }

    func load(_ name: String) {
        act("Loading \(name) (can take 20–60 s)…") {
            for m in self.ollama.running where m.name != name { try await OllamaClient.setKeepAlive(m.name, 0) }
            try await OllamaClient.setKeepAlive(name, Config.keepAlive)
            return "\(name) is in memory (unloads after \(Config.keepAlive.dropLast()) idle minutes)."
        }
    }

    func pull(_ tag: String) {
        guard !locked, !isDemo, let sys = system else { return }
        guard isValidModelName(tag) else { return say("Enter a model name like gemma4:e4b or user/model:tag.", error: true) }
        let gb = Int64(Config.models.first { $0.tag == tag }?.gigabytes ?? 5) + 5
        let need = gb * 1_073_741_824
        if sys.freeDisk > 0, Int64(clamping: sys.freeDisk) < need {
            return say("Not enough disk space: \(tag) needs about \(formatGB(need)) free and this Mac has \(formatGB(sys.freeDisk)).", error: true)
        }
        Task {
            if !ollama.up {
                guard sys.plistExists else { return say("Create the background service first.", error: true) }
                busy = true; say("Starting Ollama…")
                do { _ = try await startService() } catch { busy = false; return say(error.localizedDescription, error: true) }
                busy = false
                await refresh()
            }
            startPull(tag)
        }
    }

    private func startPull(_ tag: String) {
        job = Job(title: "Downloading \(tag)")
        let task = Task {
            var progress = PullProgress()
            var failure: String?
            do {
                for try await line in OllamaClient.pullLines(tag) {
                    if let s = progress.apply(line) { job?.lines.append(s) }
                    if let f = progress.fraction {
                        job?.fraction = f
                        job?.note = "\(formatGB(progress.completed)) of \(formatGB(progress.total)) · keep this app open until it finishes"
                    }
                }
            } catch { failure = error.localizedDescription }
            let cancelled = job?.cancelled ?? false
            if cancelled { finishJob(ok: false, note: "Cancelled. Download again to resume.") }
            else if let e = progress.error ?? failure { finishJob(ok: false, note: "Download failed: \(e)") }
            else if progress.succeeded { finishJob(ok: true, note: "\(tag) is downloaded. Load it below.") }
            else { finishJob(ok: false, note: "The download stopped before it finished. Try again; it resumes.") }
            await refresh()
        }
        cancelJob = { task.cancel() }
    }

    // MARK: Setup

    func perform(_ action: StepAction) {
        switch action {
        case .installHomebrew:
            act("Opening the Homebrew installer in Terminal…") {
                try await self.openInTerminal("install-homebrew", Scripts.installHomebrew)
                return "Follow the installer in Terminal (it asks for your Mac password). This app notices when Homebrew is ready."
            }
        case .installOllama:
            runJob("Installing Ollama", Scripts.installOllama, done: "Ollama installed. Next: create the background service.", fallback: Scripts.installOllama)
        case .upgradeOllama:
            runJob("Updating Ollama", Scripts.upgradeOllama, done: "Ollama updated. Turn it off and on to use the new version.", fallback: Scripts.upgradeOllama)
        case .createService:
            act("Creating the Ollama service…") { try await self.createService() }
        case .turnOn:
            turnOn()
        case .pull(let tag):
            pull(tag)
        case .installOrbStack:
            runJob("Installing OrbStack", Scripts.installOrbStack, done: "OrbStack installed. Finish its first-run window if it shows one, then create Open WebUI.", fallback: Scripts.installOrbStack)
        case .startOrbStack:
            act("Starting OrbStack…") {
                let r = await Shell.run(Scripts.waitForDocker, timeout: 70)
                guard r.ok else { throw AppError(r.out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "OrbStack didn't start." : r.out) }
                return "OrbStack is running."
            }
        case .createWebUI:
            runJob("Creating Open WebUI", Scripts.createWebUI, done: "Open WebUI is starting at localhost:\(Config.webUIPort). Create the admin account on first visit.", fallback: nil)
        }
    }

    private func createService() async throws -> String {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let agents = home.appendingPathComponent("Library/LaunchAgents")
        let logs = home.appendingPathComponent("Library/Logs/ollama")
        let plist = agents.appendingPathComponent("\(Config.serviceLabel).plist")
        if fm.fileExists(atPath: plist.path) { return "A service file already exists; left it as it is." }
        guard let bin = system?.ollamaPath, !bin.isEmpty else { throw AppError("Ollama isn't installed yet.") }
        _ = await Shell.run(Scripts.stopOtherOllama, timeout: 30)
        try fm.createDirectory(at: agents, withIntermediateDirectories: true)
        try fm.createDirectory(at: logs, withIntermediateDirectories: true)
        try Config.launchAgentPlist(ollamaPath: bin, logDirectory: logs.path).write(to: plist, atomically: true, encoding: .utf8)
        let lint = await Shell.run(Scripts.lintPlist)
        guard lint.ok else { throw AppError("The service file didn't validate: " + String(lint.out.prefix(200))) }
        let r = await Shell.run(Scripts.startService(keepLoginDisabled: false), timeout: 25)
        guard r.ok else { throw AppError("Service created, but Ollama didn't answer in 15 s. Check ~/Library/Logs/ollama/ollama.err.log") }
        return "Service created. Ollama is on and starts at login."
    }

    private func openInTerminal(_ name: String, _ command: String) async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(name).command")
        let body = "#!/bin/bash\n\(Config.shellPrelude)\n\(command)\necho\necho \"Finished. You can close this window and go back to Local LLM Switch.\"\n"
        try body.write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else {
            throw AppError("Couldn't find Terminal.")
        }
        NSWorkspace.shared.open([file], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
    }

    // MARK: Long tasks

    private func runJob(_ title: String, _ script: String, done: String, fallback: String?) {
        guard !locked, !isDemo else { return }
        job = Job(title: title, terminalFallback: fallback)
        let proc = StreamingProcess(script) { line in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    let l = cleanTerminalLine(line)
                    guard !l.isEmpty, self.job != nil else { return }
                    self.job?.lines.append(l)
                    if (self.job?.lines.count ?? 0) > 400 { self.job?.lines.removeFirst(100) }
                }
            }
        }
        cancelJob = { proc.cancel() }
        Task {
            do { try proc.start() } catch {
                finishJob(ok: false, note: error.localizedDescription)
                return
            }
            let code = await proc.wait()
            try? await Task.sleep(nanoseconds: 200_000_000) // let the last lines land
            if proc.cancelled { finishJob(ok: false, note: "Cancelled.") }
            else if code == 0 { finishJob(ok: true, note: done) }
            else { finishJob(ok: false, note: "Failed (exit \(code)). See the output above." + (fallback != nil ? " If it needed a password, run it in Terminal instead." : "")) }
            await refresh()
        }
    }

    private func finishJob(ok: Bool, note: String) {
        guard job != nil else { return }
        job?.phase = ok ? .succeeded : .failed
        job?.note = note
        if ok, job?.fraction != nil { job?.fraction = 1 }
        cancelJob = nil
    }

    func cancelOrCloseJob() {
        if job?.phase == .running { job?.cancelled = true; cancelJob?() } else { job = nil }
    }

    func runJobInTerminal() {
        guard let cmd = job?.terminalFallback else { return }
        job = nil
        Task {
            do { try await openInTerminal("local-llm-task", cmd); say("Running in Terminal. This app notices when it's done.") }
            catch { say(error.localizedDescription, error: true) }
        }
    }

    // MARK: Open WebUI

    func openWebUI() { NSWorkspace.shared.open(Config.webUIURL) }

    func toggleWebUI() {
        if system?.webUI == .running {
            act("Stopping Open WebUI…") { _ = await Shell.run(Scripts.stopWebUI, timeout: 40); return "Open WebUI stopped." }
        } else {
            act("Starting Open WebUI (starts OrbStack if needed)…") {
                let r = await Shell.run(Scripts.startWebUI, timeout: 80)
                guard r.ok else { throw AppError("Couldn't start Open WebUI: " + String((r.err.isEmpty ? r.out : r.err).prefix(200))) }
                return "Open WebUI is starting at localhost:\(Config.webUIPort) (give it about 10 s)."
            }
        }
    }
}
