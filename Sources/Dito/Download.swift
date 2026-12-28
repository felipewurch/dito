import AppKit

/// Dito can't use the internet, so a separate program, Dito Downloader, gets the models. They talk through two
/// small files: Dito writes the name in "request", and the downloader answers in "status".
struct Download: Equatable {
    enum State: String { case looking, downloading, done, failed }
    var state = State.looking
    var pid: Int32 = 0
    var name = ""
    var bytes = 0
    var message = ""
    var fraction = 0.0

    var alive: Bool { pid > 1 && kill(pid, 0) == 0 }

    private static let dir = Whisper.modelsDir.deletingLastPathComponent().appendingPathComponent("Download")
    private static let answer = dir.appendingPathComponent("status")

    /// One line: state, process, model, bytes and message, separated by tabs.
    init?(_ line: String) {
        let parts = line.split(separator: "\n").first?.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) ?? []
        guard parts.count == 5, let state = State(rawValue: parts[0]), let pid = Int32(parts[1]), let bytes = Int(parts[3]) else { return nil }
        (self.state, self.pid, self.name, self.bytes, self.message) = (state, pid, parts[2], bytes, parts[4])
    }

    init() {}

    static func status() -> Download? {
        guard let line = try? String(contentsOf: answer, encoding: .utf8), var d = Download(line) else { return nil }
        if d.bytes > 0 {
            let part = Whisper.modelsDir.appendingPathComponent("ggml-\(d.name).bin.part").path
            let size = (try? FileManager.default.attributesOfItem(atPath: part)[.size] as? Int) ?? 0
            d.fraction = min(1, Double(size) / Double(d.bytes))
        }
        return d
    }

    static func running() -> Bool { status().map { [.looking, .downloading].contains($0.state) && $0.alive } ?? false }

    static func start(_ name: String) throws {
        let app = Whisper.toolsDir.appendingPathComponent("Dito Downloader.app")
        guard FileManager.default.fileExists(atPath: app.path) else { throw WhisperError(message: "The downloader is missing. Install Dito again.") }
        clear()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try name.write(to: dir.appendingPathComponent("request"), atomically: true, encoding: .utf8)
        let how = NSWorkspace.OpenConfiguration()
        how.activates = false
        how.addsToRecentItems = false
        how.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: app, configuration: how)
    }

    /// Stops the downloader and what it started. The part already downloaded stays.
    static func cancel() {
        if let d = status(), d.alive, getpgid(d.pid) == d.pid { kill(-d.pid, SIGTERM) }
    }

    static func clear() { try? FileManager.default.removeItem(at: answer) }

    /// The models in the list that came with Dito, except the ones that only understand English.
    static func available() -> [(name: String, size: String)] {
        let list = (try? String(contentsOf: Whisper.toolsDir.appendingPathComponent("models.txt"), encoding: .utf8)) ?? ""
        return list.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: " ").map(String.init)
            guard !line.hasPrefix("#"), parts.count == 5, !parts[0].contains(".en"), let bytes = Int(parts[2]) else { return nil }
            return (parts[0], size(bytes))
        }
    }

    static func size(_ bytes: Int) -> String {
        bytes >= 1_000_000_000 ? String(format: "%.1f GB", Double(bytes) / 1e9) : "\(bytes / 1_000_000) MB"
    }
}
