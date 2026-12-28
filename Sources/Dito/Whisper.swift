import Foundation

struct WhisperError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

final class Whisper: @unchecked Sendable {
    private var running: [Process] = []
    private let lock = NSLock()

    /// Models live outside the app: swapping one doesn't change Dito, so macOS keeps its permissions.
    static let modelsDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Dito/Models")
    static let toolsDir = modelsDir.deletingLastPathComponent().appendingPathComponent("Tools")

    private static func files() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: modelsDir.path)) ?? []).filter { $0.hasSuffix(".bin") }.sorted()
    }
    private static func isVAD(_ name: String) -> Bool { name.contains("silero") }

    /// Speech models available, such as "ggml-large-v3-turbo-q5_0.bin".
    static func models() -> [String] { files().filter { !isVAD($0) } }

    /// The chosen model, or the first one if it's gone.
    static func current() -> String? {
        let all = models()
        return prefs.string(forKey: "model").flatMap { all.contains($0) ? $0 : nil } ?? all.first
    }

    /// Whisper's languages, in the order its models use.
    private static let allLanguages = """
        en zh de es ru ko fr ja pt tr pl ca nl ar sv it id hi fi vi he uk el ms cs ro da hu ta no th ur hr bg lt la mi ml cy sk \
        te fa lv bn sr az sl kn et mk br eu is hy ne mn bs kk sq sw gl mr pa si km sn yo so af oc ka be tg sd gu am yi lo uz fo \
        ht ps tk nn mt sa lb my bo tl mg as tt haw ln ha ba jw su yue
        """.split(separator: " ").map(String.init)

    /// Languages a model understands. The file's header has the vocabulary size, which tells how many
    /// (the same calculation whisper.cpp does), so new models need no change here.
    static func languages(_ model: String, in dir: URL = modelsDir) -> [String] {
        guard let file = try? FileHandle(forReadingFrom: dir.appendingPathComponent(model)) else { return [] }
        defer { try? file.close() }
        guard let header = try? file.read(upToCount: 8), header.count == 8 else { return [] }
        let vocabulary = header.suffix(4).reversed().reduce(0) { $0 << 8 | Int($1) }
        let count = vocabulary >= 51865 ? vocabulary - 51766 : 1
        return Array(allLanguages.prefix(count))
    }

    /// The engine installed with Dito, or Homebrew's if someone removed it.
    static var binary: String? {
        [toolsDir.appendingPathComponent("whisper-cli").path, "/opt/homebrew/bin/whisper-cli"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Returns the text and, if `keep` is given, writes keep.txt and keep.srt.
    /// `progress` gets 0 to 1, about once per 30 seconds of audio.
    func transcribe(_ wav: URL, language: String, keep: URL? = nil,
                    progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> String {
        guard let bin = Self.binary else {
            throw WhisperError(message: "The Whisper engine is missing. Install Dito again.")
        }
        guard FileManager.default.fileExists(atPath: wav.path) else {
            throw WhisperError(message: "The audio file no longer exists.")
        }
        guard let speech = Self.current(), let detector = Self.files().first(where: Self.isVAD) else {
            throw WhisperError(message: "No Whisper model found. Install Dito again.")
        }
        let model = Self.modelsDir.appendingPathComponent(speech).path, vad = Self.modelsDir.appendingPathComponent(detector).path
        return try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                cont.resume(with: Result { try self.run(bin, model, vad, wav, language, keep, progress) })
            }
        }
    }

    private func run(_ bin: String, _ model: String, _ vad: String, _ wav: URL, _ lang: String, _ keep: URL?,
                     _ progress: (Double) -> Void) throws -> String {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("dito-\(UUID().uuidString)")
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }
        let out = tmp.appendingPathComponent("out"), messages = Pipe()

        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = ["-m", model, "-l", lang, "--vad", "-vm", vad, "-sns", "-np", "-pp",
                       "-otxt", "-osrt", "-of", out.path, "-f", wav.path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = messages
        try p.run()
        lock.withLock { running.append(p) }
        var partial = "", lastLine: String?
        while case let data = messages.fileHandleForReading.availableData, !data.isEmpty {
            var lines = (partial + String(decoding: data, as: UTF8.self)).components(separatedBy: "\n")
            partial = lines.removeLast()
            for line in lines where !line.isEmpty {
                if let m = line.firstMatch(of: #/progress =\s*(\d+)%/#), let percent = Double(m.1) { progress(percent / 100) }
                else { lastLine = line }
            }
        }
        p.waitUntilExit()
        lock.withLock { running.removeAll { $0 === p } }

        let txt = out.appendingPathExtension("txt"), srt = out.appendingPathExtension("srt")
        guard p.terminationStatus == 0 else {
            throw WhisperError(message: (partial.isEmpty ? lastLine : partial) ?? "Whisper failed (code \(p.terminationStatus)).")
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
