import SwiftUI

// MARK: Style

enum Brand {
    static let coral = dynamic(light: (0.86, 0.24, 0.22), dark: (1.0, 0.42, 0.38))
    static let heroTop = Color(red: 0.91, green: 0.27, blue: 0.22)
    static let heroBottom = Color(red: 0.76, green: 0.10, blue: 0.27)
    /// Recording and progress, on dark backgrounds and in the menu bar.
    static let glow = Color(nsColor: signal)
    static let signal = NSColor(srgbRed: 1, green: 0.36, blue: 0.32, alpha: 1)
    static let night = Color(red: 0.085, green: 0.10, blue: 0.15)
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

struct Meter: View {
    let levels: ArraySlice<Float>
    var height: CGFloat = 24
    var width: CGFloat = 3
    var color: Color = Brand.coral

    var body: some View {
        HStack(spacing: width) {
            ForEach(Array(levels.enumerated()), id: \.offset) { i, v in
                Capsule().fill(color)
                    .frame(width: width, height: width + CGFloat(v) * (height - width))
                    .opacity(0.3 + 0.7 * Double(i + 1) / Double(levels.count))
            }
        }
        .frame(height: height)
        .animation(.linear(duration: 0.06), value: levels)
        .accessibilityHidden(true)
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
    @State private var listHeight: CGFloat = 330

    init(model: AppModel, open: String? = nil) {
        self.model = model
        _open = State(initialValue: open)
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                if let r = model.active { RecordingCard(model: model, r: r) } else { actions }
                if !model.canPaste { permission }
                if model.hotkeyProblem {
                    Text("Another app already uses one of the shortcuts. The buttons still work.")
                        .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(12)
            if model.recordings.isEmpty { empty } else { history }
            Divider().opacity(0.6)
            footer
        }
        .frame(width: 368)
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
            Menu {
                Picker("Spoken language", selection: $model.language) {
                    let sorted = model.sortedLanguages
                    Text(AppModel.languageName("auto")).tag("auto")
                    ForEach(sorted.mine, id: \.self) { Text(AppModel.languageName($0)).tag($0) }
                    Divider()
                    ForEach(sorted.others, id: \.self) { Text(AppModel.languageName($0)).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                Label(AppModel.languageName(model.language), systemImage: "globe")
                    .labelStyle(.titleAndIcon)
            }
            .accessibilityLabel("Spoken language")
            Spacer()
            Menu {
                Toggle("Keep button below the notch", isOn: $model.floating)
                Toggle("Open at login", isOn: Binding(get: { model.openAtLogin }, set: { model.setOpenAtLogin($0) }))
                Divider()
                Picker("Model", selection: $model.speechModel) {
                    ForEach(model.models, id: \.self) { m in
                        Text(m.replacingOccurrences(of: "ggml-", with: "").replacingOccurrences(of: ".bin", with: "")).tag(m)
                    }
                }
                Button("Open models folder") { NSWorkspace.shared.open(Whisper.modelsDir) }
                Button("Open recordings folder") { NSWorkspace.shared.open(model.store.dir) }
                Text("Internet access: blocked")
                Button("Paste permission…") { model.openSettings("Privacy_Accessibility") }
                Divider()
                Button("Quit Dito") { NSApp.terminate(nil) }
            } label: { Image(systemName: "gearshape") }
            .menuIndicator(.hidden)
            .accessibilityLabel("Settings")
        }
        .menuStyle(.borderlessButton).fixedSize(horizontal: false, vertical: true)
        .font(.callout).opacity(0.7)
        .padding(.horizontal, 16).padding(.vertical, 8)
    }
}

struct HeroButton: View {
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "mic.fill").font(.system(size: 17, weight: .semibold)).foregroundStyle(Brand.heroBottom)
                    .frame(width: 40, height: 40).background(.white, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text("Record and transcribe").font(.system(size: 15, weight: .semibold))
                    Text("Text appears here when done").font(.callout)
                }
                Spacer(minLength: 0)
                Keys(keys: "⌃⌥R", onColor: true)
            }
            .foregroundStyle(.white)
            .padding(14)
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
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: icon).font(.system(size: 15, weight: .medium)).foregroundStyle(Brand.coral).frame(height: 18)
                    Spacer()
                    Keys(keys: keys)
                }
                Text(title).fontWeight(.medium).lineLimit(1)
            }
            .padding(12)
            .background(Color.primary.opacity(hover ? 0.09 : 0.05), in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(Press()).onHover { hover = $0 }
    }
}

struct RecordingCard: View {
    @ObservedObject var model: AppModel
    let r: Recording

    private var stopLabel: String {
        switch r.kind {
        case .transcribe: return "Stop and transcribe"
        case .later: return "Stop and save"
        case .dictation: return "Stop and paste"
        }
    }

    var body: some View {
        VStack(spacing: 14) {
            Text(clock(model.elapsed)).font(.system(size: 34, weight: .medium, design: .rounded).monospacedDigit())
            Meter(levels: model.levels[...], height: 44, color: Color(red: 1, green: 0.45, blue: 0.40))
            HStack(spacing: 8) {
                Button { model.cancel() } label: {
                    Text("Discard").padding(.horizontal, 14).frame(height: 34)
                        .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                }
                Button { model.stop() } label: {
                    Label(stopLabel, systemImage: "stop.fill").fontWeight(.semibold)
                        .frame(maxWidth: .infinity).frame(height: 34)
                        .background(Brand.hero, in: RoundedRectangle(cornerRadius: 9))
                }
            }
            .buttonStyle(Press())
        }
        .foregroundStyle(.white)
        .padding(14).padding(.top, 2)
        .background(Brand.night, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.08)))
    }
}

struct Row: View {
    @ObservedObject var model: AppModel
    let r: Recording
    let open: Bool
    let tap: () -> Void
    @State private var hover = false
    @State private var copied = false

    private var title: String {
        switch r.status {
        case .done: return r.text.isEmpty ? "No speech detected" : r.text.replacingOccurrences(of: "\n", with: " ")
        case .failed: return "Couldn't transcribe"
        case .transcribing: return "Transcribing…"
        default: return "Saved audio"
        }
    }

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
            HStack(alignment: .top, spacing: 6) {
                Button(action: tap) {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: r.status == .failed ? "exclamationmark.triangle" : icon)
                            .font(.system(size: 12)).foregroundStyle(r.status == .failed ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                            .frame(width: 18, height: 18)
                        VStack(alignment: .leading, spacing: 3) {
                            if !(open && hasText) {
                                Text(title).lineLimit(2).multilineTextAlignment(.leading)
                                    .foregroundStyle(hasText ? .primary : .secondary)
                            }
                            Text("\(r.createdAt.formatted(.dateTime.hour().minute()))  ·  \(clock(r.duration))")
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                .frame(minHeight: open && hasText ? 18 : 0)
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
        .padding(10)
        .background(Color.primary.opacity(open ? 0.06 : hover ? 0.04 : 0), in: RoundedRectangle(cornerRadius: 11))
        .onHover { hover = $0 }
    }

    @ViewBuilder private var trailing: some View {
        if r.status == .transcribing {
            ProgressView().controlSize(.small).frame(width: 26, height: 26)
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

    var body: some View {
        bars(.white.opacity(0.25))
            .overlay { bars(Brand.glow).mask(alignment: .leading) { GeometryReader { g in Rectangle().frame(width: g.size.width * fill) } } }
            .accessibilityHidden(true)
    }

    private func bars(_ color: Color) -> some View {
        HStack(spacing: 2.5) {
            ForEach(Array(levels.enumerated()), id: \.offset) { _, v in
                Capsule().fill(color).frame(width: 2.5, height: 3 + CGFloat(v) * 19)
            }
        }
        .frame(height: 22)
    }
}

/// Drawn as a single path: the built-in shape is drawn in pieces that come apart while moving.
struct NotchShape: Shape {
    func path(in rect: CGRect) -> Path {
        let r: CGFloat = 19, pull: CGFloat = 5 // a softer corner than a plain arc, like the notch's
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

    /// 42 for the tab and 16 below it for the spring.
    static func size(_ notch: CGSize) -> CGSize { CGSize(width: notch.width, height: notch.height + 58) }

    private var tab: Tab? { state.open ? model.tab : nil }
    private var depth: CGFloat { tab == .button ? 30 : tab != nil || still ? 42 : 0 }

    var body: some View {
        NotchShape().fill(.black)
            .overlay(alignment: .bottom) { content.frame(width: state.notch.width, height: tab == .button ? 30 : 42) }
            .frame(width: state.notch.width, height: Self.size(state.notch).height)
            .geometryGroup() // the content moves with the tab, even while it fades
            .offset(y: depth - 58) // slides without changing size, so the edges stay clean
            .opacity(still && tab == nil ? 0 : 1)
            .animation(still ? .easeInOut(duration: 0.2) : .spring(response: 0.4, dampingFraction: 0.72), value: tab)
            .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private var content: some View {
        ZStack {
            switch tab {
            case .recording, .processing:
                let recording = tab == .recording
                HStack(spacing: 0) {
                    if recording {
                        circle("xmark", "Discard", AnyShapeStyle(.white.opacity(0.16))) { model.cancel() }.transition(.scale.combined(with: .opacity))
                        Spacer(minLength: 0)
                    }
                    FillBars(levels: recording ? Array(model.levels.suffix(AppModel.voiceCount)) : model.voice, fill: recording ? 1 : model.progress)
                        .animation(.linear(duration: 0.08), value: model.levels)
                        .animation(.easeOut(duration: 0.2), value: model.progress)
                    Spacer(minLength: 0)
                    if recording {
                        circle(model.active?.kind == .dictation ? "checkmark" : "stop.fill", "Stop", AnyShapeStyle(Brand.hero)) { model.stop() }
                            .transition(.scale.combined(with: .opacity))
                    } else {
                        Text("\(Int(model.progress * 100))%").font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                            .transition(.opacity).accessibilityLabel("Transcribing, \(Int(model.progress * 100)) percent")
                    }
                }
                .padding(.leading, recording ? 9 : 18).padding(.trailing, recording ? 9 : 18)
                .transition(.opacity)
            case .message:
                HStack(spacing: 7) {
                    Image(systemName: model.messageIcon).foregroundStyle(Brand.glow)
                    Text(model.message ?? "").lineLimit(2).minimumScaleFactor(0.85)
                }
                .font(.system(size: 12, weight: .medium)).padding(.horizontal, 14)
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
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

    private func circle(_ icon: String, _ label: String, _ fill: AnyShapeStyle, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 11, weight: .bold))
                .frame(width: 26, height: 26).background(fill, in: Circle()).contentShape(Circle())
        }
        .buttonStyle(Press()).help(label).accessibilityLabel(label)
    }
}
