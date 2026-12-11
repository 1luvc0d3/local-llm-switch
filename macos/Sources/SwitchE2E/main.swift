// End-to-end check against a real Ollama server and the real status script.
// The unit tests use canned strings; this catches changes in Ollama's API (the JSON the app
// decodes) and in the tools the status script calls.
//
//   ollama serve &                       # on 127.0.0.1:11434
//   swift run switch-e2e [model]         # default model: a ~270 MB one, pulled and removed again
//
// Prints a Markdown table (also appended to $GITHUB_STEP_SUMMARY) and exits 1 if any check fails.
import Foundation
import SwitchCore

let model = CommandLine.arguments.dropFirst().first ?? "smollm2:135m"
var results: [(String, Bool, String)] = []

func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    results.append((name, ok, detail))
    print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : " — \(detail)")")
}

func request(_ path: String, body: [String: Any]? = nil, timeout: TimeInterval = 30) -> URLRequest {
    var r = URLRequest(url: Config.apiBase.appendingPathComponent(path))
    r.timeoutInterval = timeout
    if let body {
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try? JSONSerialization.data(withJSONObject: body)
    }
    return r
}

func get(_ path: String) async -> Data? {
    guard let (d, resp) = try? await URLSession.shared.data(for: request(path)),
          (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
    return d
}

struct PS: Decodable { let models: [RunningModel] }
struct Tags: Decodable { let models: [InstalledModel] }
struct Version: Decodable { let version: String }

func bash(_ script: String) -> String {
    let p = Process(), pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: "/bin/bash")
    p.arguments = ["-c", Config.shellPrelude + script]
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    try? p.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return String(decoding: data, as: UTF8.self)
}

// 1. Version
let versionData = await get("api/version")
let version = versionData.flatMap { try? JSONDecoder().decode(Version.self, from: $0) }?.version ?? ""
check("GET /api/version decodes", !version.isEmpty, version)
check("Ollama meets the minimum version", versionAtLeast(version) && parseVersion(version) != nil,
      "\(version) vs \(Config.minimumOllamaVersion.map(String.init).joined(separator: "."))")

// 2. Pull, streamed, through PullProgress
var progress = PullProgress()
var sawFraction = false
do {
    let (bytes, _) = try await URLSession.shared.bytes(for: request("api/pull", body: ["model": model, "stream": true], timeout: 600))
    for try await line in bytes.lines {
        _ = progress.apply(line)
        if progress.fraction != nil { sawFraction = true }
    }
} catch { check("POST /api/pull streams", false, error.localizedDescription) }
check("POST /api/pull reports success", progress.succeeded && progress.error == nil, progress.error ?? model)
check("Pull progress has layer totals", sawFraction, "digest/total/completed fields")

// 3. Tags
let tags = await get("api/tags").flatMap { try? JSONDecoder().decode(Tags.self, from: $0) }
check("GET /api/tags decodes", tags != nil)
let snapshot = OllamaSnapshot(up: true, version: version, running: [], installed: tags?.models ?? [])
check("Pulled model is listed", snapshot.has(model), model)

// 4. Load and unload, the way the app does it
func keepAlive(_ value: Any) async -> Bool {
    guard let (d, resp) = try? await URLSession.shared.data(for: request("api/generate", body: ["model": model, "keep_alive": value], timeout: 180)) else { return false }
    return (resp as? HTTPURLResponse)?.statusCode == 200 && !String(decoding: d, as: UTF8.self).contains("\"error\"")
}
check("Load (keep_alive \(Config.keepAlive))", await keepAlive(Config.keepAlive))
let loaded = await get("api/ps").flatMap { try? JSONDecoder().decode(PS.self, from: $0) }
let entry = loaded?.models.first { $0.name == model || $0.name == model + ":latest" }
check("GET /api/ps shows it in memory", entry != nil && (entry?.memoryBytes ?? 0) > 0, entry.map { formatGB($0.memoryBytes) } ?? "not listed")
check("Unload (keep_alive 0)", await keepAlive(0))
var gone = false
for _ in 0..<20 {
    if let ps = await get("api/ps").flatMap({ try? JSONDecoder().decode(PS.self, from: $0) }), !ps.models.contains(where: { $0.name.hasPrefix(model) }) { gone = true; break }
    try? await Task.sleep(nanoseconds: 500_000_000)
}
check("Model leaves memory after unload", gone)

// 5. The status script on this machine
let status = SystemStatus.parse(bash(Scripts.status), totalMemory: ProcessInfo.processInfo.physicalMemory)
check("Status script finds brew", !status.brewPath.isEmpty, status.brewPath)
check("Status script finds ollama", !status.ollamaPath.isEmpty, status.ollamaPath)
check("Status script reads the CLI version", parseVersion(status.cliVersion) != nil, status.cliVersion)
check("Status script reads free disk", status.freeDisk > 0, formatGB(status.freeDisk))
check("Status script reads memory pressure", status.memoryFreePercent != nil, status.memoryFreePercent.map { "\($0)% free" } ?? "missing")

// Clean up the model so runs don't accumulate
var del = request("api/delete", body: ["model": model])
del.httpMethod = "DELETE"
_ = try? await URLSession.shared.data(for: del)

// Report
let failed = results.filter { !$0.1 }.count
var md = "### End-to-end against Ollama \(version)\n\n| Check | Result | Detail |\n| --- | --- | --- |\n"
for (name, ok, detail) in results { md += "| \(name) | \(ok ? "✅" : "❌") | \(detail.replacingOccurrences(of: "|", with: "\\|")) |\n" }
md += "\n\(results.count - failed) of \(results.count) passed.\n"
if let summary = ProcessInfo.processInfo.environment["GITHUB_STEP_SUMMARY"], let h = FileHandle(forWritingAtPath: summary) {
    h.seekToEndOfFile(); h.write(Data(md.utf8)); try? h.close()
}
print("\n\(results.count - failed)/\(results.count) checks passed")
exit(failed == 0 ? 0 : 1)
