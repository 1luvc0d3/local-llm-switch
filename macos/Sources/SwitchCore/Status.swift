import Foundation

// MARK: - What the status script reports

public enum WebUIState: String, Sendable {
    case running = "true", stopped = "false", missing, unknown, vmOff = "vmoff"
    /// The container exists (running or not).
    public var exists: Bool { self == .running || self == .stopped }
}

public struct SystemStatus: Equatable, Sendable {
    public var serviceLoaded = false
    public var loginEnabled = true
    public var plistExists = false
    public var brewPath = ""
    public var ollamaPath = ""
    public var cliVersion = ""
    public var memoryFreePercent: Int?
    public var totalMemory: UInt64 = 0
    public var freeDisk: UInt64 = 0
    public var orbStackInstalled = false
    public var orbStackRunning = false
    public var webUI: WebUIState = .vmOff

    public init() {}

    /// Parses the `KEY=value` lines printed by `Scripts.status`.
    public static func parse(_ text: String, totalMemory: UInt64) -> SystemStatus {
        var kv: [String: String] = [:]
        for line in text.split(separator: "\n") {
            guard let eq = line.firstIndex(of: "=") else { continue }
            kv[String(line[..<eq])] = String(line[line.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
        }
        var s = SystemStatus()
        s.serviceLoaded = kv["LOADED"] == "1"
        s.loginEnabled = kv["LOGIN"] != "0"
        s.plistExists = kv["PLIST"] == "1"
        s.brewPath = kv["BREW"] ?? ""
        s.ollamaPath = kv["OLLAMA"] ?? ""
        s.cliVersion = kv["CLIVER"] ?? ""
        s.memoryFreePercent = kv["MEM"].flatMap { Int($0.replacingOccurrences(of: "%", with: "")) }
        s.totalMemory = totalMemory
        s.freeDisk = (kv["DISK"].flatMap { UInt64($0) } ?? 0) * 1024
        s.orbStackInstalled = kv["ORBAPP"] == "1"
        s.orbStackRunning = kv["ORB"] == "1"
        s.webUI = kv["WEBUI"].flatMap(WebUIState.init(rawValue:)) ?? .vmOff
        return s
    }
}

// MARK: - What Ollama's API reports

public struct RunningModel: Decodable, Equatable, Sendable {
    public let name: String
    public let size: Int64?
    public let sizeVRAM: Int64?
    enum CodingKeys: String, CodingKey { case name, size, sizeVRAM = "size_vram" }
    public init(name: String, size: Int64?, sizeVRAM: Int64?) { self.name = name; self.size = size; self.sizeVRAM = sizeVRAM }
    public var memoryBytes: Int64 { sizeVRAM ?? size ?? 0 }
}

public struct InstalledModel: Decodable, Equatable, Sendable {
    public let name: String
    public let size: Int64?
    public init(name: String, size: Int64?) { self.name = name; self.size = size }
}

public struct OllamaSnapshot: Equatable, Sendable {
    public var up: Bool
    public var version: String
    public var running: [RunningModel]
    public var installed: [InstalledModel]
    public static let down = OllamaSnapshot(up: false, version: "", running: [], installed: [])
    public init(up: Bool, version: String, running: [RunningModel], installed: [InstalledModel]) {
        self.up = up; self.version = version; self.running = running; self.installed = installed
    }
    public var usedBytes: Int64 { running.reduce(0) { $0 + $1.memoryBytes } }
    public func has(_ tag: String) -> Bool { installed.contains { $0.name == tag || $0.name == tag + ":latest" } }
}

// MARK: - Versions

public func parseVersion(_ text: String) -> [Int]? {
    guard let r = text.range(of: #"\d+\.\d+\.\d+"#, options: .regularExpression) else { return nil }
    return text[r].split(separator: ".").compactMap { Int($0) }
}

/// True when `version` is at least `minimum`, or when the version is unknown.
public func versionAtLeast(_ version: String, _ minimum: [Int] = Config.minimumOllamaVersion) -> Bool {
    guard let v = parseVersion(version) else { return true }
    for i in 0..<3 where v[i] != minimum[i] { return v[i] > minimum[i] }
    return true
}

// MARK: - Setup checklist

public enum StepState: Sendable { case ok, missing, outdated, unknown }

public enum StepAction: Equatable, Sendable {
    case installHomebrew, installOllama, upgradeOllama, createService, turnOn
    case pull(String)
    case installOrbStack, startOrbStack, createWebUI
}

public struct SetupStep: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let detail: String
    public let state: StepState
    public let action: StepAction?
    public let buttonTitle: String?
    public let blockedBy: String?
    public let optional: Bool
    public var needsWork: Bool { state == .missing || state == .outdated }
}

/// The checklist. An item that can't be checked right now is `.unknown`, never `.missing`.
public func setupSteps(_ s: SystemStatus, _ o: OllamaSnapshot) -> [SetupStep] {
    let main = Config.mainModel
    let version = o.up && !o.version.isEmpty ? o.version : s.cliVersion
    let versionOK = versionAtLeast(version)
    let hasBrew = !s.brewPath.isEmpty, hasOllama = !s.ollamaPath.isEmpty
    let ctx = "\(Config.contextLength / 1024)K"
    var steps: [SetupStep] = []

    steps.append(SetupStep(
        id: "brew", title: "Homebrew",
        detail: hasBrew ? "Installs and updates the tools below" : "Package manager for the tools below. Its installer opens in Terminal and asks for your Mac password.",
        state: hasBrew ? .ok : .missing, action: hasBrew ? nil : .installHomebrew,
        buttonTitle: hasBrew ? nil : "Install in Terminal", blockedBy: nil, optional: false))

    let ollamaDetail = !hasOllama ? "Runs the models on this Mac"
        : versionOK ? "Version \(version.isEmpty ? "installed" : version)"
        : "Version \(version); Claude Code needs \(Config.minimumOllamaVersion.map(String.init).joined(separator: ".")) or later"
    steps.append(SetupStep(
        id: "ollama", title: "Ollama", detail: ollamaDetail,
        state: !hasOllama ? .missing : versionOK ? .ok : .outdated,
        action: !hasOllama ? (hasBrew ? .installOllama : nil) : versionOK ? nil : .upgradeOllama,
        buttonTitle: !hasOllama ? (hasBrew ? "Install" : nil) : versionOK ? nil : "Update",
        blockedBy: !hasOllama && !hasBrew ? "Needs Homebrew" : nil, optional: false))

    steps.append(SetupStep(
        id: "service", title: "Background service",
        detail: s.plistExists ? "Ollama on \(Config.hostPort) only, \(ctx) context"
            : "Runs Ollama on \(Config.hostPort) only with \(ctx) context. Stops the Ollama menu bar app or brew services if they're running, so they don't clash.",
        state: s.plistExists ? .ok : .missing,
        action: s.plistExists || !hasOllama ? nil : .createService,
        buttonTitle: s.plistExists || !hasOllama ? nil : "Create",
        blockedBy: !s.plistExists && !hasOllama ? "Needs Ollama" : nil, optional: false))

    let modelState: StepState = !o.up ? .unknown : o.has(main.tag) ? .ok : .missing
    steps.append(SetupStep(
        id: "model", title: main.name,
        detail: !o.up ? "Turn Ollama on to check" : o.has(main.tag) ? main.tag : "\(main.tag), about a \(main.gigabytes) GB download",
        state: modelState,
        action: modelState == .unknown ? (s.plistExists ? .turnOn : nil) : modelState == .missing ? .pull(main.tag) : nil,
        buttonTitle: modelState == .unknown ? (s.plistExists ? "Turn on to check" : nil) : modelState == .missing ? "Download \(main.gigabytes) GB" : nil,
        blockedBy: modelState == .unknown && !s.plistExists ? "Needs the service" : nil, optional: false))

    steps.append(SetupStep(
        id: "orbstack", title: "OrbStack", detail: "Runs the Open WebUI container",
        state: s.orbStackInstalled ? .ok : .missing,
        action: s.orbStackInstalled || !hasBrew ? nil : .installOrbStack,
        buttonTitle: s.orbStackInstalled || !hasBrew ? nil : "Install",
        blockedBy: !s.orbStackInstalled && !hasBrew ? "Needs Homebrew" : nil, optional: true))

    let w = s.webUI
    let webState: StepState = w.exists ? .ok : w == .missing ? .missing : .unknown
    steps.append(SetupStep(
        id: "webui", title: "Open WebUI",
        detail: w.exists ? "Container \(Config.webUIContainer) on localhost:\(Config.webUIPort)"
            : w == .missing ? "Browser chat on localhost:\(Config.webUIPort); the first download is a few GB"
            : "Start OrbStack to check",
        state: webState,
        action: webState == .missing ? .createWebUI : webState == .unknown && s.orbStackInstalled ? .startOrbStack : nil,
        buttonTitle: webState == .missing ? "Create" : webState == .unknown && s.orbStackInstalled ? "Start OrbStack" : nil,
        blockedBy: webState == .unknown && !s.orbStackInstalled ? "Needs OrbStack" : nil, optional: true))
    return steps
}

// MARK: - Download progress from /api/pull

public struct PullProgress: Sendable {
    private var layers: [String: (total: Int64, completed: Int64)] = [:]
    public private(set) var status = ""
    public private(set) var error: String?
    public private(set) var succeeded = false
    public init() {}

    public var total: Int64 { layers.values.reduce(0) { $0 + $1.total } }
    public var completed: Int64 { layers.values.reduce(0) { $0 + $1.completed } }
    public var fraction: Double? { total > 0 ? Double(completed) / Double(total) : nil }

    /// Applies one line of the streamed JSON. Returns a line worth logging, if any.
    public mutating func apply(_ line: String) -> String? {
        guard let data = line.data(using: .utf8),
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let e = j["error"] as? String { error = e; return "Error: \(e)" }
        let st = j["status"] as? String ?? ""
        if st == "success" { succeeded = true }
        if let digest = j["digest"] as? String, let t = (j["total"] as? NSNumber)?.int64Value, t > 0 {
            layers[digest] = (t, (j["completed"] as? NSNumber)?.int64Value ?? 0)
            status = st
            return nil
        }
        defer { status = st }
        return st.isEmpty || st == status ? nil : st
    }
}

// MARK: - Helpers

/// Strips terminal colour codes and keeps only what follows the last carriage return.
public func cleanTerminalLine(_ raw: String) -> String {
    var t = raw.replacingOccurrences(of: "\u{1B}\\[[0-9;?]*[A-Za-z]", with: "", options: .regularExpression)
    t = t.replacingOccurrences(of: "\u{1B}\\][^\u{07}]*\u{07}", with: "", options: .regularExpression)
    let last = t.split(separator: "\r", omittingEmptySubsequences: false).last.map(String.init) ?? t
    return last.trimmingCharacters(in: .whitespaces)
}

/// Accepts names like `gemma4:e4b` or `user/model:tag`.
public func isValidModelName(_ name: String) -> Bool {
    name.range(of: #"^[A-Za-z0-9][A-Za-z0-9._\-/]*(:[A-Za-z0-9._\-]+)?$"#, options: .regularExpression) != nil
}

public func formatGB(_ bytes: Int64) -> String { String(format: "%.1f GB", Double(bytes) / 1_073_741_824) }
public func formatGB(_ bytes: UInt64) -> String { formatGB(Int64(clamping: bytes)) }
