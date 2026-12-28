import SwiftUI

// MARK: Style

enum Brand {
    static let coral = dynamic(light: (0.86, 0.24, 0.22), dark: (1.0, 0.42, 0.38))
    static let safe = dynamic(light: (0.08, 0.50, 0.27), dark: (0.36, 0.83, 0.53))
    static let heroTop = Color(red: 0.91, green: 0.27, blue: 0.22)
    static let heroBottom = Color(red: 0.76, green: 0.10, blue: 0.27)
    /// Recording and progress, on dark backgrounds and in the menu bar.
    static let glow = Color(nsColor: signal)
    static let signal = NSColor(srgbRed: 1, green: 0.36, blue: 0.32, alpha: 1)
    static let hero = LinearGradient(colors: [heroTop, heroBottom], startPoint: .topLeading, endPoint: .bottomTrailing)

    private static func dynamic(light: (Double, Double, Double), dark: (Double, Double, Double)) -> Color {
        Color(nsColor: NSColor(name: nil) { a in
            let c = a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)
        })
    }
}

/// Fades and shrinks slightly while pressed.
struct Press: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var still
    func makeBody(configuration c: Configuration) -> some View {
        c.label.scaleEffect(c.isPressed && !still ? 0.97 : 1).opacity(c.isPressed ? 0.85 : 1)
            .animation(.easeOut(duration: 0.12), value: c.isPressed)
    }
}

struct Keys: View {
    let keys: String
    var onColor = false
    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(keys.enumerated()), id: \.offset) { _, k in
                Text(String(k)).font(.system(size: 10, weight: .medium, design: .rounded))
                    .frame(width: 16, height: 16)
                    .background(onColor ? Color.white.opacity(0.18) : Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 4))
            }
        }
        .foregroundStyle(onColor ? Color.white : Color.secondary)
        .accessibilityHidden(true)
    }
}

struct IconButton: View {
    let icon: String, label: String
    var action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 12, weight: .medium))
                .foregroundStyle(hover ? .primary : .secondary)
                .frame(width: 26, height: 26)
                .background(Color.primary.opacity(hover ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }
        .buttonStyle(Press()).onHover { hover = $0 }.help(label).accessibilityLabel(label)
    }
}

// MARK: Menu bar panel

struct PanelView: View {
    @ObservedObject var model: AppModel
    @State private var open: String?
    @State private var settings: Bool
    @State private var showAll = false
    @State private var listHeight: CGFloat = 330

    init(model: AppModel, open: String? = nil, settings: Bool = false) {
        self.model = model
        _open = State(initialValue: open)
        _settings = State(initialValue: settings)
    }

    private var compact: Bool { model.options.panel == .compact }

    var body: some View {
        ZStack(alignment: .top) {
            if settings {
                SettingsView(model: model) { withAnimation(.snappy(duration: 0.25)) { settings = false } }
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            } else {
                main.transition(.move(edge: .leading).combined(with: .opacity))
            }
        }
        .frame(width: compact && !settings ? 320 : 368)
        .clipped()
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.85)) // keeps text readable over any window
    }

    private var main: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                if model.active != nil { RecordingCard(model: model, compact: compact) } else if compact { quickActions } else { actions }
                if !model.canPaste { permission }
                if model.hotkeyProblem {
                    Text("Another app already uses one of the shortcuts. The buttons still work.")
                        .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(12)
            if model.recordings.isEmpty { empty } else if compact && !showAll { latest } else { history }
            Divider().opacity(0.6)
            footer
        }
    }

    private var actions: some View {
        VStack(spacing: 8) {
            HeroButton { model.toggle(.transcribe) }
            HStack(spacing: 8) {
                Tile(title: "Speak and paste", keys: "⌃⌥D", icon: "text.cursor") { model.toggle(.dictation) }
                Tile(title: "Record and save", keys: "⌃⌥G", icon: "tray.and.arrow.down") { model.toggle(.later) }
            }
        }
    }

    private var quickActions: some View {
        HStack(spacing: 8) {
            Button { model.toggle(.transcribe) } label: {
                Label(Action.transcribe.name, systemImage: Action.transcribe.icon).fontWeight(.semibold).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 44).background(Brand.hero, in: RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(Press()).help(tip(.transcribe))
            small(.paste) { model.toggle(.dictation) }
            small(.save) { model.toggle(.later) }
        }
    }

    private func tip(_ a: Action) -> String { "\(a.what)  \(a.keys(model.options))" }

    private func small(_ a: Action, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            VStack(spacing: 2) {
                Image(systemName: a.icon).font(.system(size: 13, weight: .medium)).foregroundStyle(Brand.coral).frame(height: 17)
                Text(a.name).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
            }
            .frame(width: 58, height: 44).background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(Press()).help(tip(a)).accessibilityLabel(a.name).accessibilityHint(a.what)
    }

    /// Compact panel: the last three, one line each.
    private var latest: some View {
        VStack(spacing: 1) {
            ForEach(model.recordings.prefix(3)) { r in
                Row(model: model, r: r, open: open == r.id, compact: true) { open = open == r.id ? nil : r.id }
            }
        }
        .padding(.horizontal, 8).padding(.bottom, 8)
    }

    private var permission: some View {
        HStack(spacing: 10) {
            Image(systemName: "hand.raised.fill").foregroundStyle(.orange)
            Text("To paste automatically, allow Accessibility.").font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Allow") { model.openSettings("Privacy_Accessibility") }.controlSize(.small)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Image(systemName: "waveform").font(.system(size: 26, weight: .light)).foregroundStyle(Brand.coral)
            Text("No recordings yet").fontWeight(.medium)
            Text("Audio and text stay on this Mac. Dito has no internet access.").font(.callout).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 24).frame(maxWidth: .infinity).padding(.top, 22).padding(.bottom, 32)
    }

    private var days: [(String, [Recording])] {
        let cal = Calendar.current
        var out: [(String, [Recording])] = []
        for r in model.recordings {
            let name = cal.isDateInToday(r.createdAt) ? "Today" : cal.isDateInYesterday(r.createdAt) ? "Yesterday"
                : r.createdAt.formatted(.dateTime.day().month(.wide))
            if out.last?.0 == name { out[out.count - 1].1.append(r) } else { out.append((name, [r])) }
        }
        return out
    }

    private var history: some View {
        VStack(spacing: 0) {
            if !model.pending.isEmpty {
                HStack {
                    Text(model.pending.count == 1 ? "1 recording to transcribe" : "\(model.pending.count) recordings to transcribe")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(model.pending.count == 1 ? "Transcribe" : "Transcribe all") { model.transcribePending() }
                        .buttonStyle(.plain).fontWeight(.medium).foregroundStyle(Brand.coral)
                }
                .font(.callout).padding(.horizontal, 20).padding(.top, 2).padding(.bottom, 8)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(days, id: \.0) { day, items in
                        Text(day).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            .padding(.leading, 10).padding(.top, 8).padding(.bottom, 3)
                        ForEach(items) { r in
                            Row(model: model, r: r, open: open == r.id) { open = open == r.id ? nil : r.id }
                        }
                    }
                }
                .padding(.horizontal, 10).padding(.bottom, 10)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
            }
            .frame(height: min(listHeight, 330))
            .mask {
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .black.opacity(listHeight > 330 ? 0 : 1)], startPoint: .top, endPoint: .bottom).frame(height: 28)
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 4) {
            if !compact {
                LanguageMenu(model: model) {
                    Label(AppModel.languageName(model.language), systemImage: "globe").labelStyle(.titleAndIcon)
                }
                .menuStyle(.borderlessButton).fixedSize().opacity(0.7)
            } else if model.recordings.count > 3 {
                Button(showAll ? "Show less" : "Show all") { showAll.toggle() }.buttonStyle(.plain).foregroundStyle(.secondary)
            }
            Spacer()
            IconButton(icon: "gearshape", label: "Settings") { withAnimation(.snappy(duration: 0.25)) { settings = true } }
        }
        .font(.callout)
        .padding(.leading, 16).padding(.trailing, 10).padding(.vertical, 5)
    }
}

struct HeroButton: View {
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "mic.fill").font(.system(size: 15, weight: .semibold)).foregroundStyle(Brand.heroBottom)
                    .frame(width: 34, height: 34).background(.white, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text("Record and transcribe").font(.system(size: 14, weight: .semibold))
                    Text("Text appears here when done").font(.caption).opacity(0.85)
                }
                Spacer(minLength: 0)
                Keys(keys: "⌃⌥R", onColor: true)
            }
            .foregroundStyle(.white)
            .padding(11)
            .background(Brand.hero, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).fill(.white.opacity(hover ? 0.08 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(Press()).onHover { hover = $0 }
    }
}

struct Tile: View {
    let title: String, keys: String, icon: String
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon).font(.system(size: 15, weight: .medium)).foregroundStyle(Brand.coral).frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).fontWeight(.medium).lineLimit(1)
                    Text(keys).font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 11).padding(.vertical, 9)
            .background(Color.primary.opacity(hover ? 0.09 : 0.05), in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(Press()).onHover { hover = $0 }
    }
}

struct RecordingCard: View {
    @ObservedObject var model: AppModel
    var compact = false

    private var stopLabel: String {
        switch model.active?.kind {
        case .later: return "Stop and save"
        case .dictation: return "Stop and paste"
        default: return "Stop and transcribe"
        }
    }

    var body: some View {
        Group {
            if compact {
                HStack(spacing: 10) {
                    RoundButton(icon: "xmark", label: "Discard") { model.cancel() }
                    FillBars(levels: Array(model.levels.suffix(28)), fill: 1).frame(maxWidth: .infinity)
                    Text(clock(model.elapsed)).fontWeight(.medium).monospacedDigit()
                    RoundButton(icon: model.active?.kind == .dictation ? "checkmark" : "stop.fill", label: stopLabel, main: true) { model.stop() }
                }
                .padding(9)
            } else {
                VStack(spacing: 14) {
                    Text(clock(model.elapsed)).font(.system(size: 32, weight: .medium, design: .rounded).monospacedDigit())
                    FillBars(levels: model.levels, fill: 1, height: 40)
                    HStack(spacing: 8) {
                        Button { model.cancel() } label: {
                            Text("Discard").padding(.horizontal, 14).frame(height: 34)
                                .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 9))
                        }
                        Button { model.stop() } label: {
                            Label(stopLabel, systemImage: "stop.fill").fontWeight(.semibold)
                                .frame(maxWidth: .infinity).frame(height: 34)
                                .background(Brand.hero, in: RoundedRectangle(cornerRadius: 9))
                        }
                    }
                    .buttonStyle(Press())
                }
                .padding(14).padding(.top, 2)
            }
        }
        .animation(.linear(duration: 0.08), value: model.levels)
        .foregroundStyle(.white)
        .background(.black, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.1)))
    }
}

struct Row: View {
    @ObservedObject var model: AppModel
    let r: Recording
    let open: Bool
    var compact = false
    let tap: () -> Void
    @State private var hover = false
    @State private var copied = false

    private var title: String {
        switch r.status {
        case .done: return r.text.isEmpty ? "No speech detected" : r.text.replacingOccurrences(of: "\n", with: " ")
        case .failed: return "Couldn't transcribe"
        case .transcribing: return percent == nil ? "Waiting…" : "Transcribing…"
        default: return "Saved audio"
        }
    }

    /// Only the one being transcribed; the others wait in the queue.
    private var percent: Int? { r.status == .transcribing && model.shownID == r.id ? Int(model.progress * 100) : nil }

    private var hasText: Bool { r.status == .done && !r.text.isEmpty }

    private var icon: String {
        switch r.kind {
        case .dictation: return "text.cursor"
        case .later: return "tray"
        case .transcribe: return "waveform"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: open && hasText ? 4 : 10) {
            HStack(alignment: compact && !open ? .center : .top, spacing: 6) {
                Button(action: tap) {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: r.status == .failed ? "exclamationmark.triangle" : icon)
                            .font(.system(size: 12)).foregroundStyle(r.status == .failed ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                            .frame(width: 18, height: 18)
                        VStack(alignment: .leading, spacing: 3) {
                            if !(open && hasText) {
                                Text(title).lineLimit(compact ? 1 : 2).multilineTextAlignment(.leading)
                                    .foregroundStyle(hasText ? .primary : .secondary)
                            }
                            if !compact || open {
                                Text("\(r.createdAt.formatted(.dateTime.hour().minute()))  ·  \(clock(r.duration))")
                                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                    .frame(minHeight: open && hasText ? 18 : 0)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(open ? "Collapse" : "View full text")
                trailing
            }
            if open { details }
        }
        .padding(.horizontal, 10).padding(.vertical, compact ? 4 : 10)
        .background(Color.primary.opacity(open ? 0.06 : hover ? 0.04 : 0), in: RoundedRectangle(cornerRadius: 11))
        .onHover { hover = $0 }
    }

    @ViewBuilder private var trailing: some View {
        if r.status == .transcribing {
            if let percent {
                Text("\(percent)%").font(.callout.weight(.semibold).monospacedDigit()).foregroundStyle(Brand.coral).frame(height: 26)
            } else {
                Image(systemName: "clock").font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 26, height: 26)
            }
        } else if r.status == .done, !r.text.isEmpty {
            IconButton(icon: copied ? "checkmark" : "doc.on.doc", label: "Copy text") {
                Paster.copy(r.text)
                copied = true
                Task { try? await Task.sleep(for: .seconds(1.2)); copied = false }
            }
        } else if r.status != .done {
            Button { model.transcribe(r.id) } label: {
                Text(r.status == .failed ? "Try again" : "Transcribe").font(.callout.weight(.medium)).foregroundStyle(Brand.coral)
                    .padding(.horizontal, 10).frame(height: 26)
                    .background(Brand.coral.opacity(0.12), in: Capsule())
            }
            .buttonStyle(Press())
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let e = r.error { Text(e).font(.callout).foregroundStyle(.secondary) }
            if !r.text.isEmpty {
                ScrollView { Text(r.text).lineSpacing(3).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(maxHeight: 150).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 14) {
                Button("Show in Finder") { model.reveal(r) }
                if r.status == .done { Button("Transcribe again") { model.transcribe(r.id) } }
                Spacer()
                IconButton(icon: "trash", label: "Move to Trash") { model.delete(r) }.disabled(r.status == .transcribing)
            }
            .buttonStyle(.plain).font(.callout.weight(.medium)).foregroundStyle(.secondary)
        }
        .padding(.leading, 28)
    }
}

// MARK: Tab below the notch

/// Bars painted from left to right: the voice while recording, the progress while transcribing.
struct FillBars: View {
    let levels: [Float]
    let fill: Double
    var height: CGFloat = 22

    var body: some View {
        bars(.white.opacity(0.25))
            .overlay { bars(Brand.glow).mask(alignment: .leading) { GeometryReader { g in Rectangle().frame(width: g.size.width * fill) } } }
            .accessibilityHidden(true)
    }

    private func bars(_ color: Color) -> some View {
        HStack(spacing: 2.5) {
            ForEach(Array(levels.enumerated()), id: \.offset) { _, v in
                Capsule().fill(color).frame(width: 2.5, height: 3 + CGFloat(v) * (height - 3))
            }
        }
        .frame(height: height)
    }
}

/// Drawn as a single path: the built-in shape is drawn in pieces that come apart while moving.
struct NotchShape: Shape {
    var corner: CGFloat = 19

    func path(in rect: CGRect) -> Path {
        let r = corner, pull = corner * 0.26 // a softer corner than a plain arc, like the notch's
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        p.addCurve(to: CGPoint(x: rect.maxX - r, y: rect.maxY), control1: CGPoint(x: rect.maxX, y: rect.maxY - pull), control2: CGPoint(x: rect.maxX - pull, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        p.addCurve(to: CGPoint(x: rect.minX, y: rect.maxY - r), control1: CGPoint(x: rect.minX + pull, y: rect.maxY), control2: CGPoint(x: rect.minX, y: rect.maxY - pull))
        p.closeSubpath()
        return p
    }
}

struct NotchView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: NotchState
    @Environment(\.accessibilityReduceMotion) private var still

    static let actionsDepth: CGFloat = 54
    /// Below the notch: the tallest tab, and some room for the spring.
    private static let room: CGFloat = 126

    /// The action under the pointer, explained in an extra line.
    @State private var about: Action?
    private let fixed: Tab?

    init(model: AppModel, state: NotchState, about: Action? = nil, tab: Tab? = nil) {
        (self.model, self.state, fixed) = (model, state, tab)
        _about = State(initialValue: about)
    }

    static func size(_ notch: CGSize) -> CGSize { CGSize(width: notch.width, height: notch.height + room) }

    private var tab: Tab? { fixed ?? (state.open ? model.tab : nil) }
    /// With the panel open below, there's no room for it.
    private var explained: Action? { tab == .actions && !model.panelAtNotch ? about : nil }
    private var detail: Options.Detail { model.options.tab }
    private var tall: CGFloat {
        if tab == .result { return 60 + 15 * CGFloat(resultLines) }
        if tab == .actions { return Self.actionsDepth + (explained == nil ? 0 : 20) }
        return tab == .button ? 30 : detail == .minimal && (tab == .recording || tab == .processing) ? 34 : 42
    }
    private var depth: CGFloat { tab != nil || still ? tall : 0 }

    var body: some View {
        NotchShape().fill(.black)
            .overlay(alignment: .bottom) { content.frame(width: state.notch.width, height: tall) }
            .frame(width: state.notch.width, height: Self.size(state.notch).height)
            .geometryGroup() // the content moves with the tab, even while it fades
            .offset(y: depth - Self.room) // slides without changing size, so the edges stay clean
            .opacity(still && tab == nil ? 0 : 1)
            .animation(still ? .easeInOut(duration: 0.2) : .spring(response: 0.4, dampingFraction: 0.72), value: tab)
            .animation(.easeOut(duration: 0.18), value: explained)
            .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private var content: some View {
        ZStack {
            switch tab {
            case .recording, .processing:
                let recording = tab == .recording, buttons = recording && detail != .minimal
                HStack(spacing: 0) {
                    if buttons {
                        RoundButton(icon: "xmark", label: "Discard") { model.cancel() }.transition(.scale.combined(with: .opacity))
                        Spacer(minLength: 0)
                    }
                    FillBars(levels: recording ? Array(model.levels.suffix(barCount)) : model.voice, fill: recording ? 1 : model.progress)
                        .animation(.linear(duration: 0.08), value: model.levels)
                        .animation(.easeOut(duration: 0.2), value: model.progress)
                    if detail != .minimal { Spacer(minLength: 0) }
                    if recording, detail == .detailed {
                        Text(clock(model.elapsed)).font(Self.digits).fixedSize()
                        Spacer(minLength: 0)
                    }
                    if buttons {
                        RoundButton(icon: model.active?.kind == .dictation ? "checkmark" : "stop.fill", label: "Stop", main: true) { model.stop() }
                            .transition(.scale.combined(with: .opacity))
                    } else if detail != .minimal {
                        Text("\(Int(model.progress * 100))%").font(Self.digits)
                            .transition(.opacity).accessibilityLabel("Transcribing, \(Int(model.progress * 100)) percent")
                    }
                }
                .padding(.horizontal, buttons ? 9 : 18)
                .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
                .onTapGesture { if recording, detail == .minimal { model.stop() } }
                .help(recording && detail == .minimal ? "Click to stop" : "")
                .transition(.opacity)
            case .actions:
                VStack(spacing: 3) {
                    HStack(spacing: 0) {
                        ForEach(Action.all) { a in
                            NotchAction(action: a, on: a == .open && model.panelAtNotch) { if $0 { about = a } } run: { run(a) }
                        }
                    }
                    if let a = explained {
                        Text("\(a.what)  \(Text(a.keys(model.options)).foregroundStyle(.white.opacity(0.55)))")
                            .font(.system(size: 10.5, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                            .frame(height: 16).padding(.horizontal, 8).transition(.opacity)
                    }
                }
                .padding(.horizontal, 8)
                .onHover { if !$0 { about = nil } }
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
            case .message:
                HStack(spacing: 7) {
                    Image(systemName: model.messageIcon).foregroundStyle(Brand.glow)
                    Text(model.message ?? "").lineLimit(2).minimumScaleFactor(0.85)
                }
                .font(.system(size: 12, weight: .medium)).padding(.horizontal, 14)
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
            case .result:
                VStack(alignment: .leading, spacing: 9) {
                    Button { model.dismissResult(); model.openFromNotch() } label: {
                        Text(resultText).font(.system(size: 12, weight: .medium)).lineLimit(3).multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(Press()).help("Open in Dito")
                    HStack(spacing: 7) {
                        RoundButton(icon: "xmark", label: "Close") { model.dismissResult() }
                        Button { model.copyResult() } label: {
                            Label("Copy", systemImage: "doc.on.doc").font(.system(size: 12, weight: .semibold))
                                .frame(maxWidth: .infinity).frame(height: 26).background(Brand.hero, in: Capsule()).contentShape(Capsule())
                        }
                        .buttonStyle(Press())
                    }
                }
                .padding(.horizontal, 14).padding(.top, 6)
                .transition(.opacity)
            case .button:
                Button { model.toggle(.dictation) } label: {
                    Image(systemName: "mic.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(Brand.glow)
                        .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
                }
                .buttonStyle(Press()).help("Speak and paste").accessibilityLabel("Speak and paste")
                .transition(.opacity)
            case nil: EmptyView()
            }
        }
        .foregroundStyle(.white)
    }

    /// How many lines the text takes, up to three.
    private var resultLines: Int {
        let box = (resultText as NSString).boundingRect(with: NSSize(width: state.notch.width - 30, height: 1000), options: .usesLineFragmentOrigin,
                                                        attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium)])
        return min(3, max(1, Int((box.height / 15).rounded())))
    }

    private var resultText: String { (model.result?.text ?? "").prefix(300).replacingOccurrences(of: "\n", with: " ") }

    private static let digits = Font.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit()

    private var barCount: Int { detail == .detailed ? 17 : AppModel.voiceCount }

    private func run(_ action: Action) {
        switch action {
        case .paste: model.toggle(.dictation)
        case .transcribe: model.toggle(.transcribe)
        case .save: model.toggle(.later)
        case .open: model.openFromNotch()
        }
    }
}

/// The same short names and icons in the notch and in the compact panel.
enum Action: Identifiable {
    case paste, transcribe, save, open
    static let all: [Action] = [.paste, .transcribe, .save, .open]
    var id: Self { self }

    var name: String {
        switch self {
        case .paste: return "Paste"
        case .transcribe: return "Transcribe"
        case .save: return "Save"
        case .open: return "Open"
        }
    }

    var icon: String {
        switch self {
        case .paste: return "text.cursor"
        case .transcribe: return "mic.fill"
        case .save: return "tray.and.arrow.down"
        case .open: return "list.bullet"
        }
    }

    var what: String {
        switch self {
        case .paste: return "Speak, and it pastes the text"
        case .transcribe: return "Speak, and it adds to the list"
        case .save: return "Record, transcribe later"
        case .open: return "Recordings and settings"
        }
    }

    func keys(_ options: Options) -> String {
        switch self {
        case .paste: return "⌃⌥D"
        case .transcribe: return "⌃⌥R"
        case .save: return "⌃⌥G"
        case .open: return options.shortcut ? "⌃⌥O" : ""
        }
    }
}

struct NotchAction: View {
    let action: Action, on: Bool
    let pointed: (Bool) -> Void
    let run: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: run) {
            VStack(spacing: 3) {
                Image(systemName: action.icon).font(.system(size: 13, weight: .semibold)).frame(height: 16)
                Text(action.name).font(.system(size: 9.5, weight: .medium)).fixedSize()
            }
            .foregroundStyle(hover || on ? AnyShapeStyle(Brand.glow) : AnyShapeStyle(.white.opacity(0.85)))
            .frame(maxWidth: .infinity).frame(height: 42)
            .background(.white.opacity(hover || on ? 0.14 : 0), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(Press()).onHover { hover = $0; pointed($0) }
        .accessibilityLabel(action.name).accessibilityHint(action.what)
    }
}

struct RoundButton: View {
    let icon: String, label: String
    var main = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(main ? AnyShapeStyle(Brand.hero) : AnyShapeStyle(.white.opacity(0.16)), in: Circle()).contentShape(Circle())
        }
        .buttonStyle(Press()).help(label).accessibilityLabel(label)
    }
}
