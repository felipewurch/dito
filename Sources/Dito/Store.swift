import Foundation

enum Kind: String, Codable { case transcribe, later, dictation }
enum Status: String, Codable { case recording, pending, transcribing, done, failed }

struct Recording: Codable, Identifiable, Equatable {
    var id: String
    var createdAt: Date
    var duration: Double = 0
    var kind: Kind
    var status: Status
    var text = ""
    var error: String?
}

/// Each recording is a set of files with the same name: .wav, .json and, once transcribed, .txt and .srt.
struct Store {
    let dir: URL

    init(dir: URL? = nil) throws {
        self.dir = dir ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Dito/Recordings")
        try FileManager.default.createDirectory(at: self.dir, withIntermediateDirectories: true)
    }

    func url(_ id: String, _ ext: String) -> URL { dir.appendingPathComponent("\(id).\(ext)") }

    static func newID() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd_HH-mm-ss-SSS"
        return f.string(from: Date())
    }

    func save(_ r: Recording) throws {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        try e.encode(r).write(to: url(r.id, "json"), options: .atomic)
    }

    /// Anything interrupted (app closed or crashed) comes back as pending, without losing the audio.
    func load() -> [Recording] {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap { file -> Recording? in
            guard let data = try? Data(contentsOf: file), var r = try? d.decode(Recording.self, from: data) else { return nil }
            if r.status == .recording || r.status == .transcribing {
                guard FileManager.default.fileExists(atPath: url(r.id, "wav").path) else { return nil }
                if r.duration == 0, let size = try? FileManager.default.attributesOfItem(atPath: url(r.id, "wav").path)[.size] as? Int {
                    r.duration = Double(max(0, size - 4096)) / 32000
                }
                Self.repair(url(r.id, "wav"))
                r.status = .pending
                try? save(r)
            }
            return r
        }.sorted { $0.id > $1.id }
    }

    /// A WAV file only gets its length when the recording ends. After a crash or a power cut it says zero, and
    /// Whisper can't read it: this writes the length of what was saved.
    static func repair(_ wav: URL) {
        guard let file = try? FileHandle(forUpdating: wav) else { return }
        defer { try? file.close() }
        func number(_ d: Data) -> UInt64 { d.reversed().reduce(0) { $0 << 8 | UInt64($1) } }
        func bytes(_ n: UInt64) -> Data { Data((0..<4).map { UInt8(truncatingIfNeeded: n >> ($0 * 8)) }) }
        guard let end = try? file.seekToEnd(), end < UInt64(UInt32.max), (try? file.seek(toOffset: 0)) != nil,
              let head = try? file.read(upToCount: 12), head.count == 12, head.prefix(4) == Data("RIFF".utf8) else { return }
        var at: UInt64 = 12
        while at + 8 <= end, (try? file.seek(toOffset: at)) != nil, let chunk = try? file.read(upToCount: 8), chunk.count == 8 {
            let size = number(chunk.suffix(4)), start = at + 8
            if chunk.prefix(4) == Data("data".utf8) {
                guard size == 0 || start + size > end else { return }
                try? file.seek(toOffset: at + 4)
                try? file.write(contentsOf: bytes((end - start) & ~1))
                try? file.seek(toOffset: 4)
                try? file.write(contentsOf: bytes(end - 8))
                return
            }
            at = start + size + size % 2
        }
    }

    func trash(_ id: String) throws {
        for ext in ["wav", "call.wav", "txt", "srt", "json"] {
            let u = url(id, ext)
            if FileManager.default.fileExists(atPath: u.path) {
                try FileManager.default.trashItem(at: u, resultingItemURL: nil)
            }
        }
    }
}
