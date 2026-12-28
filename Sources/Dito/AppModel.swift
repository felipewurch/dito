import AppKit
import AVFoundation
import ServiceManagement

/// What Dito is doing, as shown by the menu bar icon.
enum Phase { case idle, recording, processing, done, failed }

/// What the tab below the notch shows.
enum Tab { case button, recording, processing, message }

@MainActor
final class AppModel: ObservableObject {
    static let barCount = 48
    static let voiceCount = 26

    @Published var recordings: [Recording] = []
    @Published var active: Recording?
    @Published var elapsed: Double = 0
    @Published var levels = [Float](repeating: 0, count: AppModel.barCount)
    @Published var dictating = false
    /// Transcription in progress, from 0 to 1.
    @Published var progress: Double = 0
    /// The shape of the whole recording, which fills up during transcription.
    @Published var voice = [Float](repeating: 0, count: AppModel.voiceCount)
    @Published private var working = false
    @Published private var outcome: Phase?
    @Published private var peeking = false
    @Published var message: String?
    @Published var messageIcon = "info.circle.fill"
    @Published var hotkeyProblem = false
    @Published var canPaste = Paster.allowed
    @Published var language = UserDefaults.standard.string(forKey: "language") ?? "auto" {
        didSet { UserDefaults.standard.set(language, forKey: "language") }
    }
    @Published var floating = UserDefaults.standard.object(forKey: "floating") as? Bool ?? false {
        didSet { UserDefaults.standard.set(floating, forKey: "floating") }
    }
    @Published var models = Whisper.models()
    @Published var speechModel = Whisper.current() ?? "" {
        didSet {
            UserDefaults.standard.set(speechModel, forKey: "model")
            refreshLanguages()
        }
    }
    @Published var languages: [String] = []
    @Published var openAtLogin = SMAppService.mainApp.status == .enabled

    let store: Store
    let whisper = Whisper()
    var lastApp: NSRunningApplication?
    var closePopover: () -> Void = {}

    private var recorder: AVAudioRecorder?
    private var timer: Timer?
    private var starting = false
    private var estimates: [String: Estimate] = [:]
    private var progressTimer: Timer?
    private var dictationID: String?
    private var announce = Set<String>()
    private var heard: [Float] = []
    private var outcomeID = 0
    private var queue: [String] = []
    private var messageID = 0

    init(store: Store) {
        self.store = store
        recordings = store.load()
        refreshLanguages()
    }

    var phase: Phase {
        active != nil ? .recording : outcome ?? (dictating || working ? .processing : .idle)
    }

    var tab: Tab? {
        if active != nil { return .recording }
        if dictating { return .processing }
        if message != nil { return .message }
        if peeking { return .processing }
        return floating ? .button : nil
    }

    var pending: [Recording] { recordings.filter { $0.status == .pending || $0.status == .failed } }

    // MARK: Recording

    func toggle(_ kind: Kind) {
        if active != nil { stop() } else { Task { await start(kind) } }
    }

    private func start(_ kind: Kind) async {
        guard !starting, active == nil else { return }
        starting = true
        defer { starting = false }
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            show("Allow the microphone in Settings")
            openSettings("Privacy_Microphone")
            return
        }
        if kind == .dictation {
            // The system prompt steals focus: only the first time. After that, the panel shows the alert.
            if !Paster.allowed, !UserDefaults.standard.bool(forKey: "askedPaste") {
                UserDefaults.standard.set(true, forKey: "askedPaste")
                Paster.askPermission()
            }
            closePopover()
        }
        let r = Recording(id: Store.newID(), createdAt: Date(), kind: kind, status: .recording)
        do {
            let rec = try AVAudioRecorder(url: store.url(r.id, "wav"), settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
            ])
            rec.isMeteringEnabled = true
            try store.save(r)
            guard rec.record() else { throw WhisperError(message: "The microphone didn't start.") }
            recorder = rec
            active = r
            elapsed = 0
            message = nil
            outcome = nil
            peeking = false
            heard = []
            levels = levels.map { _ in 0 }
            let t = Timer(timeInterval: 0.06, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } catch {
            try? store.trash(r.id)
            show("Couldn't record: \(error.localizedDescription)")
        }
    }

    private func tick() {
        guard let recorder else { return }
        recorder.updateMeters()
        elapsed = recorder.currentTime
        levels.removeFirst()
        let level = max(0, min(1, (recorder.averagePower(forChannel: 0) + 50) / 45))
        levels.append(level)
        heard.append(level)
    }

    private func finishRecorder() -> Recording? {
        guard var r = active, let rec = recorder else { return nil }
        r.duration = rec.currentTime
        rec.stop()
        timer?.invalidate()
        (timer, recorder, active) = (nil, nil, nil)
        voice = Self.summary(heard)
        return r
    }

    /// The loudest moment of each part of the recording.
    static func summary(_ levels: [Float]) -> [Float] {
        (0..<voiceCount).map { i in
            let from = i * levels.count / voiceCount, to = max(from + 1, (i + 1) * levels.count / voiceCount)
            return levels[min(from, levels.count)..<min(to, levels.count)].max() ?? 0
        }
    }

    func stop() {
        guard var r = finishRecorder() else { return }
        r.status = .pending
        recordings.insert(r, at: 0)
        persist(r)
        switch r.kind {
        case .later: show("Saved for later", icon: "tray.and.arrow.down.fill"); finish(.done)
        case .transcribe:
            announce.insert(r.id)
            transcribe(r.id)
            peek()
        case .dictation: Task { await dictate(r) }
        }
    }

    func cancel() {
        guard let r = finishRecorder() else { return }
        do { try store.trash(r.id); show("Discarded (it's in the Trash)") }
        catch { show(error.localizedDescription) }
    }

    /// On quit: a recording in progress is saved as pending.
    func shutdown() {
        if var r = finishRecorder() { r.status = .pending; persist(r) }
        whisper.stopAll()
    }

    // MARK: Transcription

    func transcribe(_ id: String) {
        guard !queue.contains(id), var r = recordings.first(where: { $0.id == id }), r.status != .transcribing else { return }
        r.status = .transcribing
        r.error = nil
        update(r)
        queue.append(id)
        guard !working else { return }
        working = true
        Task {
            while let next = queue.first {
                if let r = recordings.first(where: { $0.id == next }) {
                    let r = await process(r)
                    try? await Task.sleep(for: .milliseconds(200)) // lets the bar reach the end
                    let ok = r.status == .done
                    if announce.remove(next) != nil {
                        peeking = false
                        show(!ok ? "Failed. The audio is saved in the list" : r.text.isEmpty ? "No speech detected" : "Text ready in the list",
                             icon: ok && !r.text.isEmpty ? "checkmark.circle.fill" : "info.circle.fill")
                    }
                    finish(ok ? .done : .failed)
                }
                queue.removeFirst()
            }
            working = false
        }
    }

    func transcribePending() { pending.reversed().forEach { transcribe($0.id) } }

    private func process(_ recording: Recording) async -> Recording {
        var r = recording
        let id = r.id, model = speechModel, started = CACurrentMediaTime()
        estimates[id] = Estimate(now: started, expected: Estimate.expected(r.duration, model: model))
        followProgress()
        defer {
            if id == shownID { progress = 1 }
            estimates[id] = nil
        }
        do {
            r.text = try await whisper.transcribe(store.url(id, "wav"), language: language,
                                                  keep: store.dir.appendingPathComponent(id)) { p in
                Task { @MainActor in self.estimates[id]?.report(p, now: CACurrentMediaTime()) }
            }
            Estimate.learn(r.duration, took: CACurrentMediaTime() - started, model: model)
            r.status = .done
            r.error = nil
        } catch {
            r.status = .failed
            r.error = error.localizedDescription
        }
        update(r)
        return r
    }

    /// The transcription on display: the one being dictated, or the first in the queue.
    private var shownID: String? { dictationID ?? queue.first }

    private func followProgress() {
        if let id = shownID, estimates[id] != nil { progress = estimates[id]!.value(now: CACurrentMediaTime()) }
        guard progressTimer == nil else { return }
        let t = Timer(timeInterval: 0.06, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.estimates.isEmpty { self.progressTimer?.invalidate(); self.progressTimer = nil } else { self.followProgress() }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        progressTimer = t
    }

    /// Shows the result in the menu bar icon for a moment.
    private func finish(_ result: Phase) {
        outcome = result
        outcomeID += 1
        let id = outcomeID
        Task {
            try? await Task.sleep(for: .seconds(1.4))
            if id == outcomeID { outcome = nil }
        }
    }

    /// Long transcriptions show the tab briefly; the menu bar icon follows the rest.
    private func peek() {
        peeking = true
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            peeking = false
        }
    }

    private func dictate(_ recording: Recording) async {
        (dictationID, dictating) = (recording.id, true)
        var r = recording
        r.status = .transcribing
        update(r)
        r = await process(r)
        defer { (dictationID, dictating) = (nil, false) }
        if r.status == .failed { show("Failed. The audio is saved in the list"); finish(.failed); return }
        if r.text.isEmpty { show("No speech detected"); finish(.failed); return }
        let text = r.text.replacingOccurrences(of: "\n", with: " ")
        let pasted = await Paster.paste(text, fallback: lastApp)
        canPaste = Paster.allowed
        show(pasted ? "Pasted" : canPaste ? "Copied. Paste with ⌘V" : "Copied. Needs permission to paste",
             icon: pasted ? "checkmark.circle.fill" : "doc.on.doc.fill")
        finish(.done)
    }

    // MARK: List

    private func persist(_ r: Recording) {
        do { try store.save(r) } catch { show("Couldn't save: \(error.localizedDescription)") }
    }

    private func update(_ r: Recording) {
        guard let i = recordings.firstIndex(where: { $0.id == r.id }) else { return }
        recordings[i] = r
        persist(r)
    }

    func delete(_ r: Recording) {
        do { try store.trash(r.id); recordings.removeAll { $0.id == r.id } }
        catch { show(error.localizedDescription) }
    }

    func reveal(_ r: Recording) { NSWorkspace.shared.activateFileViewerSelecting([store.url(r.id, "wav")]) }

    func show(_ text: String, icon: String = "info.circle.fill") {
        messageIcon = icon
        message = text
        messageID += 1
        let id = messageID
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            if id == messageID { message = nil }
        }
    }

    func setOpenAtLogin(_ on: Bool) {
        do { try on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister() }
        catch { show(error.localizedDescription) }
        openAtLogin = SMAppService.mainApp.status == .enabled
    }

    /// Called when the panel opens, so files added or removed meanwhile show up.
    func refreshModels() {
        models = Whisper.models()
        if !models.contains(speechModel), let m = Whisper.current() { speechModel = m }
        else { refreshLanguages() }
    }

    /// Goes back to automatic if the model doesn't understand the chosen language.
    private func refreshLanguages() {
        languages = Whisper.languages(speechModel)
        if language != "auto", !languages.isEmpty, !languages.contains(language) { language = "auto" }
    }

    static func languageName(_ code: String) -> String {
        code == "auto" ? "Detect language" : Locale(identifier: "en").localizedString(forLanguageCode: code) ?? code
    }

    /// The languages set on this Mac come first, then the rest in alphabetical order.
    var sortedLanguages: (mine: [String], others: [String]) {
        let mac = Locale.preferredLanguages.compactMap { Locale(identifier: $0).language.languageCode?.identifier }
        var mine: [String] = []
        for code in mac where languages.contains(code) && !mine.contains(code) { mine.append(code) }
        let others = languages.filter { !mine.contains($0) }.sorted { Self.languageName($0) < Self.languageName($1) }
        return (mine, others)
    }

    func openSettings(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }
}

func clock(_ s: Double) -> String {
    let t = Int(s)
    return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
}
