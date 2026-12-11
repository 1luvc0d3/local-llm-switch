// `swift run switch-demo <out-dir> [scene ...]`
//
// Records the demo video's app takes. It renders the app's real SwiftUI views (ContentView inside
// a drawn window frame) in an offscreen window, drives AppState through a script in demo mode, and
// captures frames as fast as it can into <out-dir>/<scene>/00000.png ..., with <scene>/frames.txt
// (an ffmpeg concat list holding each frame's real duration, since SwiftUI animates in real time)
// and <scene>.json with the timing the video pipeline needs. Demo mode runs nothing: no shell commands, no network. The
// state is scripted, which the video says on screen.
import AppKit
import SwiftUI
import SwitchApp
import SwitchCore

let windowSize = CGSize(width: 500, height: 860)

// MARK: State fixtures

let gemma = Config.models[0].tag
let qwen = Config.models[1].tag
let gb: Int64 = 1_073_741_824

func system(ollama: Bool = true, service: Bool = true, running: Bool = true) -> SystemStatus {
    var s = SystemStatus()
    s.brewPath = "/opt/homebrew/bin/brew"
    s.ollamaPath = ollama ? "/opt/homebrew/bin/ollama" : ""
    s.cliVersion = ollama ? "0.40.21" : ""
    s.plistExists = service
    s.serviceLoaded = service && running
    s.loginEnabled = true
    s.memoryFreePercent = 71
    s.totalMemory = 24 * UInt64(gb)
    s.freeDisk = 230 * UInt64(gb)
    s.orbStackInstalled = true
    s.orbStackRunning = false
    s.webUI = .vmOff
    return s
}

func up(installed: [String] = [gemma, qwen], running: [String] = []) -> OllamaSnapshot {
    let sizes = [gemma: 17 * gb, qwen: 15 * gb]
    return OllamaSnapshot(
        up: true, version: "0.40.21",
        running: running.map { RunningModel(name: $0, size: sizes[$0], sizeVRAM: sizes[$0]) },
        installed: installed.map { InstalledModel(name: $0, size: sizes[$0]) })
}

// MARK: Scenes

/// One cue: at `t` seconds into the take, do something to the app or the pointer.
struct Cue {
    let t: Double
    let run: @MainActor (AppState, DemoPointer) -> Void
}

struct Scene {
    let name: String
    let seconds: Double
    let setup: @MainActor (AppState) -> Void
    let cues: [Cue]
    /// Take time when the payoff is on screen (the video's callout lands here).
    let payoffAt: Double
    /// Take times of the pointer clicks, for click sounds.
    var clickTimes: [Double] = []
}

@MainActor func point(_ t: Double, _ target: String) -> Cue { Cue(t: t) { _, p in p.visible = true; p.target = target } }
@MainActor func click(_ t: Double) -> Cue { Cue(t: t) { _, p in p.clicks += 1 } }
@MainActor func hide(_ t: Double) -> Cue { Cue(t: t) { _, p in p.visible = false } }
@MainActor func at(_ t: Double, _ f: @escaping @MainActor (AppState) -> Void) -> Cue { Cue(t: t) { s, _ in f(s) } }

/// Lines like `brew install ollama` prints, appended one at a time between `from` and `to`.
@MainActor func streamLines(_ lines: [String], from: Double, to: Double) -> [Cue] {
    lines.enumerated().map { i, line in
        at(from + (to - from) * Double(i) / Double(max(1, lines.count - 1))) { s in
            guard var job = s.job else { return }
            job.lines.append(line)
            s.demo(job: .some(job))
        }
    }
}

@MainActor func scenes() -> [Scene] {
    var list: [Scene] = []

    // 1. A Mac with Homebrew but no Ollama: install it, then create the background service.
    let brewLines = [
        "==> Fetching downloads for: ollama",
        "==> Fetching ollama",
        "==> Downloading https://ghcr.io/v2/homebrew/core/ollama/blobs/sha256:5c1f…",
        "######################################################################## 100.0%",
        "==> Pouring ollama--0.40.21.arm64_sequoia.bottle.tar.gz",
        "==> Caveats",
        "To start ollama now and restart at login: brew services start ollama",
        "==> Summary",
        "🍺  /opt/homebrew/Cellar/ollama/0.40.21: 8 files, 61.2MB",
    ]
    list.append(Scene(
        name: "setup", seconds: 11,
        setup: { s in s.demo(system: system(ollama: false, service: false), ollama: .down, setupExpanded: true) },
        cues: [
            point(0.7, "step.ollama"), click(1.5), hide(2.3),
            at(1.6) { s in s.demo(job: .some(Job(title: "Installing Ollama"))) },
            at(1.8) { s in s.demoScroll(to: "job") },
        ] + streamLines(brewLines, from: 1.9, to: 5.0) + [
            // The output box grows as lines arrive: keep the card's bottom in view.
            at(2.6) { s in s.demoScroll(to: "job") },
            at(3.6) { s in s.demoScroll(to: "job") },
            at(5.1) { s in s.demoScroll(to: "job") },
            at(5.3) { s in
                guard var job = s.job else { return }
                job.phase = .succeeded
                job.note = "Ollama installed. Next: create the background service."
                s.demo(system: system(ollama: true, service: false), job: .some(job))
            },
            point(6.2, "step.service"), click(7.0),
            at(7.1) { s in s.demo(busy: true, message: "Creating the Ollama service…", job: .some(nil)) },
            at(7.4) { s in s.demoScroll(to: "power") },
            at(8.3) { s in s.demo(system: system(), ollama: up(installed: [gemma]), busy: false, message: "Service created. Ollama is on and starts at login.") },
            hide(9.4),
        ],
        payoffAt: 8.4, clickTimes: [1.5, 7.0]))

    // 2. The power button: off to on.
    list.append(Scene(
        name: "power", seconds: 6.5,
        setup: { s in s.demo(system: system(running: false), ollama: .down, message: "") },
        cues: [
            point(0.7, "power"), click(1.5),
            at(1.6) { s in s.demo(system: system(), busy: true, message: "Starting Ollama…") },
            at(2.9) { s in s.demo(ollama: up(), busy: false, message: "Ollama is on. Models load when you first use them.") },
            hide(4.4),
        ],
        payoffAt: 3.0, clickTimes: [1.5]))

    // 3. Load a model into memory, then unload everything.
    list.append(Scene(
        name: "models", seconds: 10,
        setup: { s in s.demo(system: system(), ollama: up(), message: "") },
        cues: [
            point(0.8, "model.\(gemma)"), click(1.6),
            at(1.7) { s in s.demo(busy: true, message: "Loading \(gemma) (can take 20–60 s)…") },
            at(3.4) { s in s.demo(ollama: up(running: [gemma]), busy: false, message: "\(gemma) is in memory (unloads after 10 idle minutes).") },
            point(5.2, "unload-all"), click(6.0),
            at(6.1) { s in s.demo(busy: true, message: "Unloading models…") },
            at(7.0) { s in s.demo(ollama: up(), busy: false, message: "Models unloaded. Ollama is still running (it uses almost no memory idle).") },
            hide(8.4),
        ],
        payoffAt: 3.5, clickTimes: [1.6, 6.0]))

    // 4. Download a recommended model with live progress.
    let progressCues: [Cue] = (0...40).map { (i: Int) -> Cue in
        at(2.2 + Double(i) * 0.12) { s in
            guard var job = s.job else { return }
            let total = 17.0, f = min(1, Double(i) / 40)
            job.fraction = f
            job.note = String(format: "%.1f GB of %.1f GB · keep this app open until it finishes", f * total, total)
            if i == 1 { job.lines.append("pulling 7121486771cb") }
            if i == 40 { job.lines += ["verifying sha256 digest", "writing manifest", "success"] }
            s.demo(job: .some(job))
        }
    }
    var downloadCues: [Cue] = [
        point(0.8, "pull.\(gemma)"), click(1.6),
        at(1.7) { s in
            var job = Job(title: "Downloading \(gemma)")
            job.lines = ["pulling manifest"]
            s.demo(job: .some(job))
        },
        hide(2.2),
    ]
    downloadCues += progressCues
    downloadCues.append(at(7.3) { s in
        guard var job = s.job else { return }
        job.phase = .succeeded
        job.note = "\(gemma) is downloaded. Load it below."
        s.demo(ollama: up(installed: [gemma, qwen]), job: .some(job))
    })
    list.append(Scene(
        name: "download", seconds: 10,
        setup: { s in s.demo(system: system(), ollama: up(installed: [qwen]), message: "") },
        cues: downloadCues,
        payoffAt: 7.4, clickTimes: [1.6]))

    // 5. Shut everything down: memory comes back.
    list.append(Scene(
        name: "shutdown", seconds: 6.5,
        setup: { s in s.demo(system: system(), ollama: up(running: [gemma]), message: "") },
        cues: [
            point(0.7, "power"), click(1.5),
            at(1.6) { s in s.demo(busy: true, message: "Shutting down…") },
            at(2.9) { s in s.demo(system: system(running: false), ollama: .down, busy: false, message: "Off. Memory is freed.") },
            hide(4.4),
        ],
        payoffAt: 3.0, clickTimes: [1.5]))
    return list
}

// MARK: Recording

@MainActor
func record(_ scene: Scene, into dir: URL) throws {
    let state = AppState(demo: true)
    let pointer = DemoPointer()
    scene.setup(state)

    let host = NSHostingView(rootView: DemoWindow(state: state, pointer: pointer, size: windowSize))
    host.frame = CGRect(origin: .zero, size: windowSize)
    let window = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: windowSize.width, height: windowSize.height),
                          styleMask: [.borderless], backing: .buffered, defer: false)
    window.contentView = host
    window.appearance = NSAppearance(named: .aqua)
    window.orderFrontRegardless()

    let out = dir.appendingPathComponent(scene.name)
    try? FileManager.default.removeItem(at: out)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

    // Let the first layout and the scroll position settle before frame 0.
    RunLoop.main.run(until: Date().addingTimeInterval(0.8))

    let writer = DispatchQueue(label: "png", qos: .userInitiated, attributes: .concurrent)
    let group = DispatchGroup()
    var cues = scene.cues.sorted { $0.t < $1.t }
    var times: [Double] = []
    let start = Date()
    while true {
        let t = Date().timeIntervalSince(start)
        if t >= scene.seconds { break }
        while let c = cues.first, c.t <= t { cues.removeFirst(); c.run(state, pointer) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.004))
        let f = times.count
        times.append(Date().timeIntervalSince(start))
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
        host.cacheDisplay(in: host.bounds, to: rep)
        let file = out.appendingPathComponent(String(format: "%05d.png", f))
        nonisolated(unsafe) let image = rep // only the writer touches it from here on
        group.enter()
        writer.async {
            try? image.representation(using: .png, properties: [:])?.write(to: file)
            group.leave()
        }
    }
    group.wait()
    window.orderOut(nil)

    // Each frame lasts until the next one was taken; the last one until the end of the scene.
    var list = ""
    for (i, t) in times.enumerated() {
        let next = i + 1 < times.count ? times[i + 1] : scene.seconds
        list += "file '\(String(format: "%05d.png", i))'\nduration \(String(format: "%.4f", max(0.001, next - (i == 0 ? 0 : t))))\n"
    }
    // The concat demuxer ignores the last entry's duration unless the file is listed once more.
    if !times.isEmpty { list += "file '\(String(format: "%05d.png", times.count - 1))'\n" }
    try list.write(to: out.appendingPathComponent("frames.txt"), atomically: true, encoding: .utf8)

    let meta: [String: Any] = ["seconds": scene.seconds, "payoffAt": scene.payoffAt, "clicks": scene.clickTimes]
    try JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted, .sortedKeys])
        .write(to: dir.appendingPathComponent("\(scene.name).json"))
    print("\(scene.name): \(times.count) frames in \(scene.seconds) s (\(Int(Double(times.count) / scene.seconds)) fps)")
}

let args = CommandLine.arguments.dropFirst()
guard let outArg = args.first else {
    FileHandle.standardError.write("usage: switch-demo <out-dir> [scene ...]\n".data(using: .utf8)!)
    exit(2)
}
let only = Set(args.dropFirst())
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
MainActor.assumeIsolated {
    let dir = URL(fileURLWithPath: outArg, isDirectory: true)
    do {
        for scene in scenes() where only.isEmpty || only.contains(scene.name) { try record(scene, into: dir) }
    } catch {
        FileHandle.standardError.write("switch-demo: \(error)\n".data(using: .utf8)!)
        exit(1)
    }
}
