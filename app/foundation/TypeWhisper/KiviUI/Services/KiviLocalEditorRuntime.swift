import Foundation
import Darwin

/// Own loopback-only runtime and cloned model cache. It never stops or configures
/// the existing Ollama services on 11434/11436.
@MainActor final class KiviLocalEditorRuntime {
    static let shared = KiviLocalEditorRuntime()
    private var process: Process?
    private var starting: Task<Void, Never>?
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 2; config.connectionProxyDictionary = [:]
        return URLSession(configuration: config)
    }()
    func ensureRunning() async {
        guard !AppConstants.isRunningTests,
              let port = Bundle.main.object(forInfoDictionaryKey: "KiviCombinedEditorPort") as? Int,
              let models = Bundle.main.object(forInfoDictionaryKey: "KiviCombinedModels") as? String else { return }
        if let starting { await starting.value; return }
        let url = URL(string: "http://127.0.0.1:\(port)/api/tags")!
        let model = Bundle.main.object(forInfoDictionaryKey: "KiviCombinedEditorModel") as? String
        starting = Task { @MainActor in
            if await responds(url) {
                // A server Kivi started earlier can outlive a moved checkout and then serve an empty
                // model folder forever. Replace only a server Kivi recorded as its own.
                guard let model, Self.modelIsInstalled(model, in: models), await !serves(model, url),
                      replaceRecordedServer() else { return }
                for _ in 0..<20 { if await !responds(url) { break }; try? await Task.sleep(for: .milliseconds(150)) }
            }
            guard FileManager.default.isExecutableFile(atPath: "/usr/local/bin/ollama"), FileManager.default.fileExists(atPath: models) else { return }
            let task = Process(); task.executableURL = URL(fileURLWithPath: "/usr/local/bin/ollama"); task.arguments = ["serve"]
            var environment = ProcessInfo.processInfo.environment
            environment["OLLAMA_HOST"] = "127.0.0.1:\(port)"; environment["OLLAMA_MODELS"] = models; environment["OLLAMA_NO_CLOUD"] = "1"
            task.environment = environment
            let log = AppConstants.appSupportDirectory.appendingPathComponent("editor-server.log")
            FileManager.default.createFile(atPath: log.path, contents: nil)
            if let handle = try? FileHandle(forWritingTo: log) { task.standardOutput = handle; task.standardError = handle }
            do { try task.run(); process = task } catch { return }
            try? String(task.processIdentifier).write(to: Self.pidFile, atomically: true, encoding: .utf8)
            for _ in 0..<20 { if await responds(url) { return }; try? await Task.sleep(for: .milliseconds(150)) }
        }
        await starting?.value; starting = nil
    }
    private func responds(_ url: URL) async -> Bool {
        guard let (_, response) = try? await session.data(from: url) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }
    private func serves(_ model: String, _ url: URL) async -> Bool {
        struct Tags: Decodable { struct Model: Decodable { let name: String }; let models: [Model] }
        guard let (data, _) = try? await session.data(from: url), let tags = try? JSONDecoder().decode(Tags.self, from: data) else { return true }
        return tags.models.contains { $0.name == model }
    }

    static var pidFile: URL { AppConstants.appSupportDirectory.appendingPathComponent("editor-server.pid") }

    /// True when the configured model's manifest is in this build's own model folder.
    nonisolated static func modelIsInstalled(_ model: String, in folder: String) -> Bool {
        let parts = model.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return false }
        return FileManager.default.fileExists(atPath: folder + "/manifests/registry.ollama.ai/library/\(parts[0])/\(parts[1])")
    }

    /// Stops the server only if the recorded process is still an Ollama binary.
    private func replaceRecordedServer() -> Bool {
        guard let text = try? String(contentsOf: Self.pidFile, encoding: .utf8), let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 0 else { return false }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0,
              String(cString: buffer).hasSuffix("/ollama") else { try? FileManager.default.removeItem(at: Self.pidFile); return false }
        kill(pid, SIGTERM)
        try? FileManager.default.removeItem(at: Self.pidFile)
        return true
    }

    func stopOwnedServer() { if process?.isRunning == true { process?.terminate() }; process = nil }
}
