import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: AppModel!
    private let hotkeys = HotKeys()
    private let popover = NSPopover()
    private var item: NSStatusItem!
    private var widget: FloatingPanel!
    private var bag = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ n: Notification) {
        do {
            try Offline.lock()
            model = AppModel(store: try Store())
        } catch {
            NSAlert(error: error).runModal()
            NSApp.terminate(nil)
            return
        }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(togglePopover)
        popover.behavior = .transient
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
        model.hotkeyProblem = ok.contains(false)

        widget = FloatingPanel(model: model)
        // objectWillChange fires before the change; receive(on:) reads the updated state.
        model.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] in self?.refresh() }.store(in: &bag)
        refresh()
    }

    @objc private func togglePopover() {
        guard let b = item.button else { return }
        if popover.isShown { popover.performClose(nil); return }
        model.canPaste = Paster.allowed
        model.refreshModels()
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
    }

    private func refresh() {
        let recording = model.active != nil
        let icon = NSImage(systemSymbolName: recording ? "record.circle.fill" : "waveform", accessibilityDescription: "Dito")
        icon?.isTemplate = true
        item.button?.image = icon
        item.button?.contentTintColor = recording ? .systemRed : nil
        let time = recording ? " " + clock(model.elapsed) : ""
        if item.button?.title != time {
            item.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            item.button?.imagePosition = .imageLeading
            item.button?.title = time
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
            let now = Date()
            for (id, kind, status) in [("1", Kind.later, Status.pending), ("2", .transcribe, .recording), ("3", .dictation, .transcribing)] {
                try FileManager.default.copyItem(atPath: wav, toPath: store.url(id, "wav").path)
                try store.save(Recording(id: id, createdAt: now, duration: status == .recording ? 0 : 65, kind: kind, status: status))
            }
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
            snap(FloatingView(model: m), out + "/button.png")
            m.active = Recording(id: "x", createdAt: now, kind: .dictation, status: .recording)
            m.elapsed = 12
            m.levels = (0..<AppModel.barCount).map { abs(sin(Float($0) * 0.7)) }
            snap(PanelView(model: m), out + "/panel-recording.png")
            snap(FloatingView(model: m), out + "/button-recording.png")
            m.active = nil

            // Real widget on screen, going through each state.
            m.floating = false
            let w = FloatingPanel(model: m)
            func settle() async throws { try await Task.sleep(for: .milliseconds(250)) }
            func fits() -> Bool { w.panel.isVisible && w.panel.frame.size == NSHostingView(rootView: FloatingView(model: m)).fittingSize }
            try await settle()
            expect(!w.panel.isVisible, "widget hidden when idle")
            m.active = Recording(id: "x", createdAt: now, kind: .dictation, status: .recording)
            try await settle()
            expect(fits(), "widget appears when recording")
            m.active = nil; m.dictating = true
            try await settle()
            expect(fits(), "widget shows it's transcribing, at the right size")
            m.dictating = false; m.show("Pasted")
            try await settle()
            expect(fits(), "widget shows the result, at the right size")
            try await Task.sleep(for: .seconds(1.8))
            expect(!w.panel.isVisible, "widget goes away on its own at the end")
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
            snap(FloatingView(model: m), "\(out)/\(t)-w1.png")
            m.active = nil; m.dictating = true
            snap(FloatingView(model: m), "\(out)/\(t)-w2.png")
            m.dictating = false; m.messageIcon = "checkmark.circle.fill"; m.message = "Pasted"
            snap(FloatingView(model: m), "\(out)/\(t)-w3.png")
            m.message = nil
            snap(FloatingView(model: m), "\(out)/\(t)-w4.png")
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
} else if args.count == 3, args[1] == "--shots" {
    app.setActivationPolicy(.prohibited)
    try MainActor.assumeIsolated { try Dev.shots(args[2]) }
} else if args.count == 4, args[1] == "--check" {
    app.setActivationPolicy(.prohibited)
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
