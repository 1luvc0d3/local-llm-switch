import Foundation
import SwitchCore

struct AppError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Talks to the local Ollama server over HTTP. Model names travel as JSON, never through a shell.
enum OllamaClient {
    private struct PS: Decodable { let models: [RunningModel] }
    private struct Tags: Decodable { let models: [InstalledModel] }
    private struct Version: Decodable { let version: String }

    private static func url(_ path: String) -> URL { Config.apiBase.appendingPathComponent(path) }

    private static func get<T: Decodable>(_ path: String, _ type: T.Type, timeout: TimeInterval) async -> T? {
        var req = URLRequest(url: url(path))
        req.timeoutInterval = timeout
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    static func snapshot() async -> OllamaSnapshot {
        guard let ps = await get("api/ps", PS.self, timeout: 1.5) else { return .down }
        async let tags = get("api/tags", Tags.self, timeout: 3)
        async let ver = get("api/version", Version.self, timeout: 1.5)
        return OllamaSnapshot(up: true, version: await ver?.version ?? "", running: ps.models, installed: await tags?.models ?? [])
    }

    private static func post(_ path: String, _ body: [String: Any], timeout: TimeInterval) -> URLRequest {
        var req = URLRequest(url: url(path))
        req.httpMethod = "POST"
        req.timeoutInterval = timeout
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return req
    }

    /// Loads a model (keepAlive "10m") or unloads it (keepAlive 0).
    static func setKeepAlive(_ model: String, _ keepAlive: Any) async throws {
        let (data, resp) = try await URLSession.shared.data(for: post("api/generate", ["model": model, "keep_alive": keepAlive], timeout: 180))
        let body = String(decoding: data, as: UTF8.self)
        if (resp as? HTTPURLResponse)?.statusCode != 200 || body.localizedCaseInsensitiveContains("\"error\"") {
            throw AppError("Ollama said: " + String(body.prefix(200)))
        }
    }

    /// Streams the lines of a model download.
    static func pullLines(_ model: String) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { cont in
            let task = Task {
                do {
                    let (bytes, _) = try await URLSession.shared.bytes(for: post("api/pull", ["model": model, "stream": true], timeout: 300))
                    for try await line in bytes.lines { cont.yield(line) }
                    cont.finish()
                } catch { cont.finish(throwing: error) }
            }
            cont.onTermination = { _ in task.cancel() }
        }
    }
}
