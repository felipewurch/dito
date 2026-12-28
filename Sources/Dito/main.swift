import AppKit
import AVFoundation
import Carbon.HIToolbox
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var model: AppModel!
    private let hotkeys = HotKeys()
    let popover = NSPopover()
    private(set) var item: NSStatusItem!
    private var widget: FloatingPanel!
    private var icon: StatusIcon!
    private var applied: Options?
    private var closedAt = 0.0
    private var moving = false
    private var shortcutsOK = true
    private var bag = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ n: Notification) {
        do {
            try Offline.lock()
            start(AppModel(store: try Store()))
        } catch {
            NSAlert(error: error).runModal()
            NSApp.terminate(nil)
        }
    }

    func start(_ model: AppModel) {
        self.model = model
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(clickedIcon)
        popover.behavior = .transient
        popover.delegate = self
        popover.contentViewController = NSHostingController(rootView: PanelView(model: model))
        (popover.contentViewController as? NSHostingController<PanelView>)?.sizingOptions = .preferredContentSize
        model.closePopover = { [weak self] in self?.popover.performClose(nil) }

        model.lastApp = NSWorkspace.shared.frontmostApplication
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .compactMap { $0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication }
            .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            .sink { [weak self] in self?.model.lastApp = $0 }
            .store(in: &bag)

        let ok = [hotkeys.add(kVK_ANSI_D) { [weak self] in self?.model.toggle(.dictation) },
                  hotkeys.add(kVK_ANSI_R) { [weak self] in self?.model.toggle(.transcribe) },
                  hotkeys.add(kVK_ANSI_G) { [weak self] in self?.model.toggle(.later) }]
        shortcutsOK = !ok.contains(false)
        model.hotkeyProblem = !shortcutsOK
        model.openFromNotch = { [weak self] in self?.togglePanel(atNotch: true) }

        widget = FloatingPanel(model: model)
        if let button = item.button { icon = StatusIcon(button: button, model: model) }
        // objectWillChange fires before the change; receive(on:) reads the updated state.
        model.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] in self?.refresh() }.store(in: &bag)
        refresh()
        if !model.options.inBar { model.show("Dito is ready", icon: "checkmark.circle.fill") }
    }

    private func refresh() {
        icon?.refresh()
        let options = model.options
        guard options != applied else { return }
        let before = applied
        applied = options
        item.isVisible = options.inBar
        if options.shortcut != (before?.shortcut ?? false) {
            if options.shortcut {
                let ok = hotkeys.add(kVK_ANSI_O) { [weak self] in self?.togglePanel() }
                model.hotkeyProblem = !shortcutsOK || !ok
            } else {
                hotkeys.remove(kVK_ANSI_O)
                model.hotkeyProblem = !shortcutsOK
            }
        }
        // The open panel moves if the place it points to is gone.
        if popover.isShown, model.panelAtNotch ? !options.inNotch : !options.inBar {
            moving = true
            popover.close()
        }
    }

    @objc private func clickedIcon() { togglePanel(atNotch: false) }

    /// Opening Dito again, from Finder or Spotlight, always shows the panel.
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !popover.isShown { togglePanel() }
        return false
    }

    private func togglePanel(atNotch: Bool? = nil) {
        if popover.isShown { popover.performClose(nil); return }
        // The click that closed the panel shouldn't open it again.
        guard CACurrentMediaTime() - closedAt > 0.3 else { return }
        model.canPaste = Paster.allowed
        model.refreshModels()
        model.dismissResult()
        if atNotch ?? !model.options.inBar {
            let wait = model.tab == nil
            model.panelAtNotch = true
            Task {
                if wait { try? await Task.sleep(for: .seconds(0.35)) } // the tab comes out first
                guard let view = widget.panel.contentView, widget.panel.isVisible else { model.panelAtNotch = false; return }
                NSApp.activate(ignoringOtherApps: true)
                popover.show(relativeTo: widget.anchor, of: view, preferredEdge: view.isFlipped ? .maxY : .minY)
            }
        } else if let b = item.button {
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
        }
    }

    func popoverWillShow(_ n: Notification) { model.panelOpen = true }

    func popoverDidClose(_ n: Notification) {
        model.panelOpen = false
        closedAt = CACurrentMediaTime()
        model.panelAtNotch = false
        guard moving else { return }
        moving = false
        Task {
            try? await Task.sleep(for: .seconds(0.35)) // the menu bar icon takes a moment to come back
            togglePanel()
        }
    }

    func applicationWillTerminate(_ n: Notification) { model?.shutdown() }
}

/// Test modes used in development: they don't open the app or use the microphone.
@MainActor
enum Dev {
    static func transcribe(_ path: String) async -> Int32 {
        do {
            try Offline.lock()
            print(try await Whisper().transcribe(URL(fileURLWithPath: path), language: "auto"))
            return 0
        } catch { print("ERROR: \(error.localizedDescription)"); return 1 }
    }

    /// Records what the Mac plays for a few seconds, without the microphone.
    static func listen(_ path: String) async -> Int32 {
        guard #available(macOS 14.4, *) else { print("Needs macOS 14.4"); return 1 }
        do {
            try Offline.lock()
            let now = CACurrentMediaTime()
            let c = try CallAudio(URL(fileURLWithPath: path), began: now)
            print("ready in", CACurrentMediaTime() - now)
            for _ in 0..<8 { try await Task.sleep(for: .seconds(1)); print("level", c.level()); c.followOutput() }
            c.stop()
            print("seconds", Double(try AVAudioFile(forReading: URL(fileURLWithPath: path)).length) / 16000)
            return 0
        } catch { print("ERROR: \(error.localizedDescription)"); return 1 }
    }

    /// Gets a model the way the settings do: Dito offline, the downloader on its own.
    static func get(_ name: String) async -> Int32 {
        do {
            try Offline.lock()
            guard await !Offline.downloads("https://huggingface.co/robots.txt") else { print("ERROR: Dito isn't offline"); return 1 }
            let m = AppModel(store: try Store(dir: FileManager.default.temporaryDirectory.appendingPathComponent("get-\(UUID().uuidString)")))
            m.getModel(name)
            var last = -1
            let stop = ProcessInfo.processInfo.environment["DITO_STOP_AT"].flatMap(Double.init) ?? 2 // tests stopping halfway
            while let d = m.download {
                if case let now = Int(d.fraction * 100), now != last { print(d.state, d.name, "\(now)%"); last = now }
                if d.fraction >= stop { m.cancelDownload(); break }
                try await Task.sleep(for: .milliseconds(200))
            }
            print(m.downloadNote ?? "", "| in use:", m.speechModel)
            return m.download == nil && m.message == "Model ready" ? 0 : 1
        } catch { print("ERROR: \(error.localizedDescription)"); return 1 }
    }

    /// Uses a temporary folder with fake recordings; checks the life cycle and saves interface images.
    static func check(_ wav: String, _ out: String) async -> Int32 {
        var bad: Int32 = 0
        func expect(_ ok: Bool, _ what: String) { print(ok ? "ok   " : "FAIL ", what); if !ok { bad = 1 } }
        do {
            guard let server = Offline.listen() else { throw WhisperError(message: "couldn't start the test server") }
            let before = Offline.connect(server.port) == 0 && Offline.childConnects(server.port)
            try Offline.lock()
            expect(before && Offline.connect(server.port) == EPERM, "network: connections are blocked")
            expect(before && !Offline.childConnects(server.port), "network: blocked for launched programs too")
            expect(!Offline.resolves("example.com"), "network: address lookup is blocked")
            let downloaded = await Offline.downloads("https://example.com")
            expect(!downloaded, "network: downloads are blocked")
            let store = try Store(dir: URL(fileURLWithPath: out).appendingPathComponent("store-\(UUID().uuidString)"))
            for (vocabulary, count, last) in [(51864, 1, "en"), (51865, 99, "su"), (51866, 100, "yue")] {
                let header = [0x67676d6c, UInt32(vocabulary)].flatMap { v in (0..<4).map { UInt8(v >> ($0 * 8) & 0xff) } }
                try Data(header).write(to: store.dir.appendingPathComponent("model.bin"))
                let found = Whisper.languages("model.bin", in: store.dir)
                expect(found.count == count && found.last == last, "model with \(count) language(s) recognized")
            }
            let answer = Download("downloading\t42\tsmall-q5_1\t190085487\t\n")
            expect(answer?.state == .downloading && answer?.name == "small-q5_1" && answer?.bytes == 190085487, "understands the downloader")
            expect(Download("downloading\t42") == nil && Download("") == nil, "ignores an incomplete answer")
            expect(Download.available().contains { $0.name == "large-v3-turbo-q5_0" }, "lists the models to download")
            let now = Date()
            for (id, kind, status) in [("1", Kind.later, Status.pending), ("2", .transcribe, .recording), ("3", .dictation, .transcribing)] {
                try FileManager.default.copyItem(atPath: wav, toPath: store.url(id, "wav").path)
                try store.save(Recording(id: id, createdAt: now, duration: status == .recording ? 0 : 65, kind: kind, status: status))
            }
            // A call: both sides end up in one file, with nothing lost if they have different lengths.
            func tone(_ url: URL, _ value: Int16, _ count: AVAudioFrameCount) throws {
                let kind = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!
                let file = try AVAudioFile(forWriting: url, settings: kind.settings, commonFormat: .pcmFormatInt16, interleaved: true)
                let b = AVAudioPCMBuffer(pcmFormat: kind, frameCapacity: count)!
                b.frameLength = count
                for i in 0..<Int(count) { b.int16ChannelData![0][i] = value }
                try file.write(from: b)
            }
            let mic = store.url("mix", "wav"), others = store.url("mix", "call.wav")
            try tone(mic, 1000, 100_000)
            try tone(others, 32000, 150_000)
            try CallMix.join(mic, others)
            let both = try AVAudioFile(forReading: mic, commonFormat: .pcmFormatInt16, interleaved: true)
            let sum = AVAudioPCMBuffer(pcmFormat: both.processingFormat, frameCapacity: 150_000)!
            var heard: [Int16] = []
            while both.framePosition < both.length { try both.read(into: sum); heard += (0..<Int(sum.frameLength)).map { sum.int16ChannelData![0][$0] } }
            expect(heard.count == 150_000 && heard[50_000] == 32767 && heard[149_999] == 32000 && !FileManager.default.fileExists(atPath: others.path),
                   "both sides of a call are joined")
            try "not audio".write(to: others, atomically: true, encoding: .utf8)
            try? CallMix.join(mic, others)
            expect((try? AVAudioFile(forReading: mic).length) == 150_000, "a broken call file doesn't harm the microphone's")
            // The file of a recording that ended in a crash: the length was never written.
            var cut = try Data(contentsOf: store.url("2", "wav"))
            if let data = cut.range(of: Data("data".utf8)) { cut.replaceSubrange(data.upperBound..<data.upperBound + 4, with: Data(count: 4)) }
            try cut.write(to: store.url("2", "wav"))
            let m = AppModel(store: store)
            expect(m.recordings.map(\.id) == ["3", "2", "1"], "newest first")
            expect(m.pending.count == 3, "interrupted ones come back as pending")
            expect(m.recordings[1].duration > 1, "duration recovered from the file")
            m.transcribe("1")
            snap(PanelView(model: m), out + "/panel.png")
            m.transcribePending()
            for _ in 0..<400 where m.recordings.contains(where: { $0.status == .transcribing }) { try await Task.sleep(for: .milliseconds(100)) }
            expect(m.recordings.allSatisfy { $0.status == .done && !$0.text.isEmpty }, "queue transcribes everything")
            expect(FileManager.default.fileExists(atPath: store.url("1", "srt").path), "creates .srt")
            expect(AppModel(store: store).recordings == m.recordings, "history persists")
            snap(PanelView(model: m), out + "/panel-done.png")
            m.active = Recording(id: "x", createdAt: now, kind: .dictation, status: .recording)
            m.elapsed = 12
            m.levels = (0..<AppModel.barCount).map { abs(sin(Float($0) * 0.7)) }
            snap(PanelView(model: m), out + "/panel-recording.png")
            m.active = nil

            // Real tab on screen, going through each state.
            m.options.floating = false
            let w = FloatingPanel(model: m)
            func settle(_ s: Double = 0.7) async throws { try await Task.sleep(for: .seconds(s)) }
            try await settle(2)
            expect(!w.panel.isVisible && m.phase == .idle, "tab hidden and icon at rest when idle")
            m.active = Recording(id: "x", createdAt: now, kind: .dictation, status: .recording)
            try await settle()
            let screen = NSScreen.main!, notched = screen.safeAreaInsets.top > 0
            expect(w.panel.isVisible && m.tab == .recording && m.phase == .recording, "tab and icon show the recording")
            expect(w.panel.frame.width == w.state.notch.width && w.panel.frame.maxY == (notched ? screen.frame : screen.visibleFrame).maxY,
                   "tab is as wide as the notch and touches it")
            m.active = nil; m.dictating = true; m.progress = 0.4
            try await settle()
            expect(w.panel.isVisible && m.tab == .processing && m.phase == .processing, "tab and icon show the transcription")
            m.dictating = false; m.show("Pasted")
            try await settle()
            expect(w.panel.isVisible && m.tab == .message, "tab shows the result")
            try await settle(1.8)
            expect(!w.panel.isVisible, "tab goes back in on its own at the end")

            // Record and transcribe leaves the text in the notch, then puts it away.
            m.present(m.recordings[0], for: 1.2)
            try await settle()
            expect(w.panel.isVisible && m.tab == .result, "tab shows the text, ready to copy")
            try await settle(1.4)
            expect(m.tab == nil && !w.panel.isVisible || m.pointerOnTab(), "the text goes away on its own")

            // Each setting shows and hides the right parts.
            m.pointing = true
            expect(m.tab == nil, "pointing at the notch does nothing unless chosen")
            m.options.hover = true
            try await settle()
            expect(m.tab == .actions && w.panel.isVisible, "pointing at the notch brings out the quick actions")
            m.pointing = false
            m.options.place = .menuBar
            m.active = Recording(id: "x", createdAt: now, kind: .dictation, status: .recording)
            expect(m.tab == nil && m.phase == .recording, "menu bar only: no tab, the icon still shows it")
            m.active = nil
            m.options.place = .notch
            m.options.hover = false
            expect(m.options.hover, "notch only: there's always a way to open the panel")
            m.options.shortcut = true
            m.options.hover = false
            expect(!m.options.hover && Options.load() == m.options, "the shortcut is enough, and settings are remembered")
            m.options = Options()

            // The whole app: opening the panel from the menu bar and from the notch.
            let d = AppDelegate()
            d.start(m)
            try await settle(0.5)
            _ = d.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)
            try await settle()
            expect(d.popover.isShown && !m.panelAtNotch && d.item.isVisible, "opening Dito again shows the panel at the menu bar")
            m.options.place = .notch
            try await settle(1.5)
            expect(d.popover.isShown && m.panelAtNotch && !d.item.isVisible, "hiding the menu bar icon moves the open panel to the notch")
            d.popover.close()
            try await settle(1.2)
            expect(!m.panelAtNotch && m.tab == nil, "closing the panel puts the tab back in")
            _ = d.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)
            try await settle(1.5)
            expect(d.popover.isShown && m.panelAtNotch, "without the icon, opening Dito again shows the panel at the notch")
            m.options.place = .menuBar
            try await settle(1.5)
            expect(d.popover.isShown && !m.panelAtNotch && m.tab == nil, "hiding the notch moves the panel to the menu bar")
            d.popover.close()
            NSStatusBar.system.removeStatusItem(d.item)
            m.options = Options()

            // Progress: steady, follows Whisper's reports, never goes back.
            var e = Estimate(now: 0, expected: 2)
            let short = stride(from: 0.0, through: 6, by: 0.1).map { e.value(now: $0) }
            expect(short == short.sorted() && short[0] == 0 && short[10] == 0.5 && short.last! < 1, "progress moves without reports")
            e = Estimate(now: 0, expected: 2)
            var long: [Double] = []
            for i in 0...100 { if i % 25 == 0 { e.report(Double(i) / 100, now: Double(i) / 10) }; long.append(e.value(now: Double(i) / 10)) }
            expect(long == long.sorted() && long.last! < 1 && long[74] > 0.7, "progress follows the reports")
            for phase in [Phase.recording, .processing, .done, .failed, .idle] {
                var art = IconArt(IconArt.pose(.idle))
                let target = IconArt.pose(phase, level: 0.8, progress: 0.5)
                for _ in 0..<240 { art.step(to: target, dt: 1 / 120) }
                expect(art.settled(at: target), "icon reaches \(phase)")
            }
            m.canPaste = false
            snap(PanelView(model: m), out + "/panel-permission.png")
        } catch { expect(false, error.localizedDescription) }
        return bad
    }

    static func shots(_ out: String) throws {
        let store = try Store(dir: URL(fileURLWithPath: out).appendingPathComponent("empty-\(UUID().uuidString)"))
        func at(_ h: Double) -> Date { Calendar.current.startOfDay(for: Date()).addingTimeInterval(h * 3600) }
        let long = "The plan is to ship the first version in February, with sign-up and the dashboard ready.\nThe sales report moves to phase two.\nBefore that, we need to sign the supplier contract and review the website copy."
        let list = [
            Recording(id: "7", createdAt: at(14.2), duration: 1284, kind: .transcribe, status: .transcribing),
            Recording(id: "6", createdAt: at(13.8), duration: 9, kind: .dictation, status: .done, text: "Oi, tudo bem? Consigo te entregar a proposta até sexta de manhã."),
            Recording(id: "5", createdAt: at(11.5), duration: 312, kind: .later, status: .pending),
            Recording(id: "4", createdAt: at(10.1), duration: 747, kind: .transcribe, status: .done, text: long),
            Recording(id: "3", createdAt: at(-6), duration: 64, kind: .transcribe, status: .failed, error: "The audio file no longer exists."),
            Recording(id: "2", createdAt: at(-8), duration: 38, kind: .dictation, status: .done, text: "Can we move tomorrow's call to 3 pm? I need the updated numbers first."),
        ]
        for dark in [false, true] {
            NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let t = dark ? "dark" : "light"
            let m = AppModel(store: store)
            m.canPaste = false
            snap(PanelView(model: m), "\(out)/\(t)-1-empty.png")
            m.canPaste = true
            m.recordings = list
            snap(PanelView(model: m), "\(out)/\(t)-2-list.png")
            m.recordings = [list[1], list[3]]
            snap(PanelView(model: m, open: "4"), "\(out)/\(t)-3-open.png")
            m.elapsed = 72
            m.levels = (0..<AppModel.barCount).map { i in let x = Float(i); return abs(sin(x * 0.55) * 0.6 + sin(x * 0.21 + 1) * 0.4) }
            m.active = Recording(id: "x", createdAt: Date(), kind: .dictation, status: .recording)
            snap(PanelView(model: m), "\(out)/\(t)-4-recording.png")
            let state = NotchState()
            state.notch = CGSize(width: 220, height: 38)
            state.open = true
            func tab(_ n: Int) { snap(NotchView(model: m, state: state).padding(.horizontal, 30), "\(out)/\(t)-w\(n).png") }
            tab(1)
            m.active = nil; m.dictating = true; m.progress = 0.42
            m.voice = AppModel.summary(m.levels)
            tab(2)
            m.dictating = false; m.messageIcon = "checkmark.circle.fill"; m.message = "Pasted"
            tab(3)
            m.messageIcon = "doc.on.doc.fill"; m.message = "Copied. Needs permission to paste"
            tab(4)
            m.message = nil; m.options.floating = true
            tab(5)
            m.options.floating = false; m.panelAtNotch = true
            tab(6)
            m.panelAtNotch = false
            snap(NotchView(model: m, state: state, about: .paste, tab: .actions).padding(.horizontal, 30), "\(out)/\(t)-w9.png")
            m.present(list[3])
            tab(10)
            m.present(Recording(id: "s", createdAt: Date(), kind: .transcribe, status: .done, text: "See you at three."))
            tab(11)
            m.dismissResult()
            for (n, detail) in [(7, Options.Detail.minimal), (8, .detailed)] {
                m.options.tab = detail
                m.active = Recording(id: "x", createdAt: Date(), kind: .dictation, status: .recording)
                tab(n)
                m.active = nil
            }
            m.options = Options()
            m.recordings = list
            snap(PanelView(model: m, settings: true), "\(out)/\(t)-5-settings.png")
            for (n, topic, change) in [(1, Topic.hover, { $0.hover = true }), (2, .panel, { $0.place = .notch }), (3, .tab, { $0.tab = .detailed }),
                                       (4, .floating, { $0.floating = true }), (5, .place, { $0.place = .menuBar })] as [(Int, Topic, (inout Options) -> Void)] {
                m.options = Options()
                change(&m.options)
                snap(SettingsView(model: m, topic: topic) {}.frame(width: 368), "\(out)/\(t)-s\(n).png")
            }
            m.options = Options()
            m.download = Download("downloading\t1\tlarge-v3-turbo-q5_0\t574041195\t")
            m.download?.fraction = 0.43
            snap(SettingsView(model: m, topic: .model) {}.frame(width: 368), "\(out)/\(t)-s6.png")
            m.download = nil
            snap(SettingsView(model: m, topic: .model) {}.frame(width: 368), "\(out)/\(t)-s7.png")
            m.options.panel = .compact
            snap(PanelView(model: m), "\(out)/\(t)-6-compact.png")
            m.active = Recording(id: "x", createdAt: Date(), kind: .transcribe, status: .recording)
            snap(PanelView(model: m), "\(out)/\(t)-7-compact-recording.png")
            m.active = nil
            m.options = Options()
            snap(IconSheet(dark: dark), "\(out)/\(t)-icon.png")
        }
    }

    /// The menu bar icon moving between states, one row per change.
    private struct IconSheet: View {
        let dark: Bool
        var body: some View {
            let steps: [(Phase, Phase)] = [(.idle, .recording), (.recording, .processing), (.processing, .done), (.done, .idle), (.processing, .failed)]
            VStack(alignment: .leading, spacing: 10) {
                ForEach(steps.indices, id: \.self) { i in
                    HStack(spacing: 14) { ForEach(0..<10) { f in Image(nsImage: frame(steps[i], f)).resizable().frame(width: 57, height: 48) } }
                }
                HStack(spacing: 14) { ForEach(0..<10) { f in Image(nsImage: IconArt(IconArt.pose(.processing, progress: CGFloat(f) / 9, time: Double(f) * 0.15)).image(ink: dark ? .white : .black)) } }
            }
            .padding(16)
        }
        func frame(_ change: (Phase, Phase), _ f: Int) -> NSImage {
            var art = IconArt(IconArt.pose(change.0, level: 0.8, progress: 1))
            for _ in 0..<(f * 6) { art.step(to: IconArt.pose(change.1, level: 0.8, progress: 0.1), dt: 1 / 120) }
            return art.image(ink: dark ? .white : .black)
        }
    }

    private static func snap<V: View>(_ v: V, _ path: String) {
        let h = NSHostingView(rootView: v.background(Color(nsColor: .windowBackgroundColor)))
        h.frame.size = h.fittingSize
        let w = NSWindow(contentRect: h.frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.contentView = h
        h.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        guard let rep = h.bitmapImageRepForCachingDisplay(in: h.bounds) else { return }
        h.cacheDisplay(in: h.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}

let app = NSApplication.shared
let args = CommandLine.arguments
if args.count == 3, args[1] == "--transcribe" {
    Task { exit(await Dev.transcribe(args[2])) }
    app.setActivationPolicy(.prohibited)
    app.run()
} else if args.count == 3, args[1] == "--listen" {
    Task { exit(await Dev.listen(args[2])) }
    app.setActivationPolicy(.prohibited)
    app.run()
} else if args.count == 3, args[1] == "--get" {
    Task { exit(await Dev.get(args[2])) }
    app.setActivationPolicy(.prohibited)
    app.run()
} else if args.count == 3, args[1] == "--shots" {
    app.setActivationPolicy(.prohibited)
    try MainActor.assumeIsolated { try Dev.shots(args[2]) }
} else if args.count == 4, args[1] == "--check" {
    app.setActivationPolicy(.accessory)
    Task { exit(await Dev.check(args[2], args[3])) }
    app.run()
} else {
    MainActor.assumeIsolated {
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}
