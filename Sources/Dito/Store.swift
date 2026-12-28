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
                r.status = .pending
                try? save(r)
            }
            return r
        }.sorted { $0.id > $1.id }
    }

    func trash(_ id: String) throws {
        for ext in ["wav", "txt", "srt", "json"] {
            let u = url(id, ext)
            if FileManager.default.fileExists(atPath: u.path) {
                try FileManager.default.trashItem(at: u, resultingItemURL: nil)
            }
        }
    }
}
