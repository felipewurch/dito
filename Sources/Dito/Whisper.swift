import Foundation

struct WhisperError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

final class Whisper: @unchecked Sendable {
    private var running: [Process] = []
    private let lock = NSLock()

    static func model(_ name: String) -> String? {
        Bundle.main.url(forResource: name, withExtension: "bin", subdirectory: "models")?.path
    }

    static var binary: String? {
        ["/opt/homebrew/bin/whisper-cli", "/usr/local/bin/whisper-cli"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Returns the text and, if `keep` is given, writes keep.txt and keep.srt.
    func transcribe(_ wav: URL, language: String, keep: URL? = nil) async throws -> String {
        guard let bin = Self.binary else {
            throw WhisperError(message: "whisper-cli not found. Run: brew install whisper-cpp")
        }
        guard FileManager.default.fileExists(atPath: wav.path) else {
            throw WhisperError(message: "The audio file no longer exists.")
        }
        guard let model = Self.model("ggml-large-v3-turbo-q5_0"), let vad = Self.model("ggml-silero-v5.1.2") else {
            throw WhisperError(message: "Models not found in the app. Run build.sh again.")
        }
        return try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                cont.resume(with: Result { try self.run(bin, model, vad, wav, language, keep) })
            }
        }
    }

    private func run(_ bin: String, _ model: String, _ vad: String, _ wav: URL, _ lang: String, _ keep: URL?) throws -> String {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("dito-\(UUID().uuidString)")
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }
        let out = tmp.appendingPathComponent("out"), log = tmp.appendingPathComponent("log")
        fm.createFile(atPath: log.path, contents: nil)
        let logHandle = try FileHandle(forWritingTo: log)
        defer { try? logHandle.close() }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = ["-m", model, "-l", lang, "--vad", "-vm", vad, "-sns", "-np",
                       "-otxt", "-osrt", "-of", out.path, "-f", wav.path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = logHandle
        try p.run()
        lock.withLock { running.append(p) }
        p.waitUntilExit()
        lock.withLock { running.removeAll { $0 === p } }

        let txt = out.appendingPathExtension("txt"), srt = out.appendingPathExtension("srt")
        guard p.terminationStatus == 0 else {
            let tail = (try? String(contentsOf: log, encoding: .utf8))?.split(separator: "\n").last.map(String.init)
            throw WhisperError(message: tail ?? "Whisper failed (code \(p.terminationStatus)).")
        }
        let text = ((try? String(contentsOf: txt, encoding: .utf8)) ?? "")
            .split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: "\n")
        if let keep, !text.isEmpty {
            try text.write(to: keep.appendingPathExtension("txt"), atomically: true, encoding: .utf8)
            if let data = try? Data(contentsOf: srt) { try data.write(to: keep.appendingPathExtension("srt")) }
        }
        return text
    }

    func stopAll() { lock.withLock { running.forEach { $0.terminate() } } }
}
