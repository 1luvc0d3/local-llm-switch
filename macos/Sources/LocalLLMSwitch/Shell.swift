import Foundation
import SwitchCore

struct ShellResult {
    let code: Int32
    let out: String
    let err: String
    var ok: Bool { code == 0 }
}

/// Collects a process's output from background threads.
private final class OutputBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var out = Data(), err = Data()
    func add(_ d: Data, toErr: Bool) { lock.lock(); if toErr { err.append(d) } else { out.append(d) }; lock.unlock() }
    func strings() -> (String, String) { lock.lock(); defer { lock.unlock() }; return (String(decoding: out, as: UTF8.self), String(decoding: err, as: UTF8.self)) }
}

/// Splits streamed output into lines.
private final class LineSplitter: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = ""
    private let onLine: @Sendable (String) -> Void
    init(_ onLine: @escaping @Sendable (String) -> Void) { self.onLine = onLine }
    func add(_ d: Data) {
        lock.lock()
        buffer += String(decoding: d, as: UTF8.self)
        var lines = buffer.components(separatedBy: "\n")
        buffer = lines.removeLast()
        lock.unlock()
        lines.forEach(onLine)
    }
    func flush() { lock.lock(); let rest = buffer; buffer = ""; lock.unlock(); if !rest.isEmpty { onLine(rest) } }
}

enum Shell {
    private static func makeProcess(_ script: String) -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = ["-c", Config.shellPrelude + script]
        return p
    }

    /// Ends the process and the programs it started (brew, curl, docker).
    static func terminateTree(_ p: Process) {
        guard p.isRunning else { return }
        let pkill = Process()
        pkill.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        pkill.arguments = ["-TERM", "-P", String(p.processIdentifier)]
        try? pkill.run()
        pkill.waitUntilExit()
        p.terminate()
    }

    /// Runs a short script and returns its output. Killed after `timeout` seconds.
    static func run(_ script: String, input: String? = nil, timeout: TimeInterval = 20) async -> ShellResult {
        await withCheckedContinuation { cont in
            let p = makeProcess(script)
            let out = Pipe(), err = Pipe(), inPipe = Pipe()
            p.standardOutput = out
            p.standardError = err
            p.standardInput = input == nil ? FileHandle.nullDevice : inPipe
            let buf = OutputBuffer()
            out.fileHandleForReading.readabilityHandler = { buf.add($0.availableData, toErr: false) }
            err.fileHandleForReading.readabilityHandler = { buf.add($0.availableData, toErr: true) }
            p.terminationHandler = { proc in
                out.fileHandleForReading.readabilityHandler = nil
                err.fileHandleForReading.readabilityHandler = nil
                buf.add(out.fileHandleForReading.readDataToEndOfFile(), toErr: false)
                buf.add(err.fileHandleForReading.readDataToEndOfFile(), toErr: true)
                let (o, e) = buf.strings()
                cont.resume(returning: ShellResult(code: proc.terminationStatus, out: o, err: e))
            }
            do { try p.run() } catch {
                cont.resume(returning: ShellResult(code: -1, out: "", err: error.localizedDescription))
                return
            }
            if let input {
                inPipe.fileHandleForWriting.write(Data(input.utf8))
                try? inPipe.fileHandleForWriting.close()
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { terminateTree(p) }
        }
    }
}

/// A long-running script whose output arrives line by line.
final class StreamingProcess: @unchecked Sendable {
    private let process: Process
    private let splitter: LineSplitter
    private var continuation: CheckedContinuation<Int32, Never>?
    private var exitCode: Int32?
    private let lock = NSLock()
    private(set) var cancelled = false

    init(_ script: String, onLine: @escaping @Sendable (String) -> Void) {
        process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-c", Config.shellPrelude + script]
        splitter = LineSplitter(onLine)
    }

    func start() throws {
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { [splitter] h in splitter.add(h.availableData) }
        process.terminationHandler = { [weak self] p in
            pipe.fileHandleForReading.readabilityHandler = nil
            guard let self else { return }
            self.splitter.add(pipe.fileHandleForReading.readDataToEndOfFile())
            self.splitter.flush()
            self.lock.lock()
            self.exitCode = p.terminationStatus
            let c = self.continuation; self.continuation = nil
            self.lock.unlock()
            c?.resume(returning: p.terminationStatus)
        }
        try process.run()
    }

    func wait() async -> Int32 {
        await withCheckedContinuation { c in
            lock.lock()
            if let code = exitCode { lock.unlock(); c.resume(returning: code); return }
            continuation = c
            lock.unlock()
        }
    }

    func cancel() {
        cancelled = true
        DispatchQueue.global().async { [process] in Shell.terminateTree(process) }
    }
}
