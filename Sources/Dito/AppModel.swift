import AppKit
import AVFoundation
import ServiceManagement

/// What Dito is doing, as shown by the menu bar icon.
enum Phase { case idle, recording, processing, done, failed }

/// What the tab below the notch shows.
enum Tab { case button, actions, recording, processing, message, result }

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
    /// The text that just came out of Record and transcribe, ready to copy in the notch.
    @Published private(set) var result: Recording?
    private var resultID = 0
    @Published var message: String?
    @Published var messageIcon = "info.circle.fill"
    @Published var hotkeyProblem = false
    @Published var canPaste = Paster.allowed
    @Published var language = prefs.string(forKey: "language") ?? "auto" {
        didSet { prefs.set(language, forKey: "language") }
    }
    @Published var options = Options.load() {
        didSet {
            var fixed = options
            fixed.keepReachable()
            if fixed != options { options = fixed } // runs this again with the fixed value
            else if options != oldValue { options.save() }
        }
    }
    /// The pointer is at the notch.
    @Published var pointing = false
    @Published var panelOpen = false
    /// The panel is open below the notch, which keeps the tab out.
    @Published var panelAtNotch = false
    @Published var models = Whisper.models()
    @Published var speechModel = Whisper.current() ?? "" {
        didSet {
            prefs.set(speechModel, forKey: "model")
            refreshLanguages()
        }
    }
    @Published var languages: [String] = []
    /// A model on its way, and how the last download ended.
    @Published var download: Download?
    @Published var downloadNote: String?
    private var downloadTimer: Timer?
    @Published var openAtLogin = SMAppService.mainApp.status == .enabled

    let store: Store
    let whisper = Whisper()
    var lastApp: NSRunningApplication?
    var closePopover: () -> Void = {}
    var openFromNotch: () -> Void = {}
    var pointerOnTab: () -> Bool = { false }

    private var recorder: AVAudioRecorder?
    private var timer: Timer?
    private var awake: NSObjectProtocol?
    private var call: AnyObject?
    private var callChecked = 0.0
    /// When the recording last moved forward, to notice a microphone that went away.
    private var moved = 0.0
    private var restarts = 0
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
        guard options.inNotch || panelAtNotch else { return nil }
        if active != nil { return .recording }
        if dictating { return .processing }
        if message != nil { return .message }
        if result != nil { return .result }
        if peeking { return .processing }
        if panelAtNotch || (pointing && options.hover) { return .actions }
        return options.floating ? .button : nil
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
            if !Paster.allowed, !prefs.bool(forKey: "askedPaste") {
                prefs.set(true, forKey: "askedPaste")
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
            if #available(macOS 14.4, *), kind != .dictation, options.calls {
                // It takes a moment, and longer the first time, when macOS asks for permission.
                let url = store.url(r.id, "call.wav"), began = CACurrentMediaTime(), id = r.id
                Task {
                    let started = await Task.detached { try? CallAudio(url, began: began) }.value
                    if active?.id == id { call = started } else { started?.stop(); try? FileManager.default.removeItem(at: url) }
                }
            }
            active = r
            elapsed = 0
            moved = CACurrentMediaTime()
            keepAwake()
            message = nil
            outcome = nil
            result = nil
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
        let now = CACurrentMediaTime()
        if recorder.isRecording, recorder.currentTime > elapsed { (elapsed, moved) = (recorder.currentTime, now) }
        else if now - moved > 4 { interrupted(); return }
        if elapsed > 60 { restarts = 0 }
        recorder.updateMeters()
        levels.removeFirst()
        var level = max(0, min(1, (recorder.averagePower(forChannel: 0) + 50) / 45))
        if #available(macOS 14.4, *), let call = call as? CallAudio {
            level = max(level, min(1, (20 * log10(max(call.level(), 1e-6)) + 50) / 45))
            if now - callChecked > 1 { callChecked = now; call.followOutput() }
        }
        levels.append(level)
        heard.append(level)
    }

    private func finishRecorder() -> Recording? {
        guard var r = active, let rec = recorder else { return nil }
        r.duration = max(elapsed, rec.currentTime)
        rec.stop()
        if #available(macOS 14.4, *) { (call as? CallAudio)?.stop() }
        call = nil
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

    /// The microphone went away, such as headphones that disconnected: keeps what there is and goes on with the current one.
    private func interrupted() {
        guard let kind = active?.kind else { return }
        stop()
        guard kind != .dictation else { return }
        restarts += 1
        if restarts <= 3 { Task { await start(kind) } } else { restarts = 0; show("The microphone stopped", icon: "mic.slash.fill") }
    }

    /// Recording and transcribing go on with the screen off. Closing the lid still puts the Mac to sleep.
    private func keepAwake() {
        guard awake == nil else { return }
        awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Recording or transcribing")
        Task {
            while active != nil || working || dictating { try? await Task.sleep(for: .seconds(2)) }
            if let awake { ProcessInfo.processInfo.endActivity(awake) }
            awake = nil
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
        keepAwake()
        Task {
            while let next = queue.first {
                if let r = recordings.first(where: { $0.id == next }) {
                    let r = await process(r)
                    try? await Task.sleep(for: .milliseconds(200)) // lets the bar reach the end
                    let ok = r.status == .done
                    if announce.remove(next) != nil {
                        peeking = false
                        if !ok { show("Failed. The audio is saved in the list") }
                        else if r.text.isEmpty { show("No speech detected") }
                        else if options.inNotch, !panelOpen { present(r) }
                        else { show("Text ready in the list", icon: "checkmark.circle.fill") }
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
            let mic = store.url(id, "wav"), others = store.url(id, "call.wav")
            if FileManager.default.fileExists(atPath: others.path) {
                await Task.detached { try? CallMix.join(mic, others) }.value // if it fails, the microphone alone is still there
            }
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
    var shownID: String? { dictationID ?? queue.first }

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

    /// Keeps the text in the notch for a while, and for as long as the pointer is on it.
    func present(_ r: Recording, for seconds: Double = 12) {
        result = r
        resultID += 1
        let id = resultID
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            while id == resultID, result != nil, pointerOnTab() { try? await Task.sleep(for: .seconds(1.5)) }
            if id == resultID { result = nil }
        }
    }

    func dismissResult() { result = nil }

    func copyResult() {
        guard let text = result?.text else { return }
        Paster.copy(text)
        result = nil
        show("Copied", icon: "checkmark.circle.fill")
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
        if let m = Whisper.current(), m != speechModel { speechModel = m } // the dito command can change it
        else { refreshLanguages() }
        if downloadTimer == nil, Download.running() { followDownload() } // Dito was closed meanwhile
    }

    // MARK: Models to download

    /// Asks the separate downloader for a model; "best" lets it choose for this Mac.
    func getModel(_ name: String) {
        guard download == nil else { return }
        downloadNote = nil
        do { try Download.start(name) } catch { downloadNote = error.localizedDescription; return }
        followDownload()
    }

    func cancelDownload() {
        Download.cancel()
        endDownload("Stopped. Download it again to continue where it was.")
    }

    private func followDownload() {
        let began = Date()
        download = Download()
        downloadTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                guard let now = Download.status() else {
                    if Date().timeIntervalSince(began) > 20 { self.endDownload("The downloader didn't start. Try: ~/.local/bin/dito model best") }
                    return
                }
                switch now.state {
                case .done:
                    let file = "ggml-\(now.name).bin"
                    self.models = Whisper.models()
                    if self.models.contains(file), file != self.speechModel { self.speechModel = file }
                    self.endDownload(now.message)
                    self.show("Model ready", icon: "checkmark.circle.fill")
                case .failed:
                    self.endDownload(now.message)
                    self.show("Couldn't get the model", icon: "exclamationmark.triangle.fill")
                case .looking, .downloading:
                    if now.alive { self.download = now } else { self.endDownload("The download stopped. Try again to continue where it was.") }
                }
            }
        }
    }

    private func endDownload(_ note: String) {
        downloadTimer?.invalidate()
        downloadTimer = nil
        download = nil
        downloadNote = note
        Download.clear()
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
