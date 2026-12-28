import SwiftUI

/// Each setting, with a sentence about what it changes.
enum Topic {
    case place, panel, tab, barText, floating, hover, shortcut, login, calls, language, model, microphone, paste, privacy

    func text(_ o: Options) -> String {
        switch self {
        case .place:
            switch o.place {
            case .both: return "The menu bar icon and the notch both show what's happening."
            case .menuBar: return "Only the icon. The result appears as text next to it."
            case .notch: return "No icon in the menu bar. Open Dito from the notch, with ⌃⌥O or from Spotlight."
            }
        case .panel:
            return o.panel == .full ? "Big buttons, shortcuts and all your recordings, by day." : "One row of buttons and your last three recordings."
        case .tab:
            switch o.tab {
            case .minimal: return "Only your voice. Click the tab to stop."
            case .standard: return "Your voice, with buttons to discard and to stop."
            case .detailed: return "Like Standard, and shows how long you've been recording."
            }
        case .barText: return "When on, the time and then the progress appear next to the icon."
        case .floating: return "When on, a microphone stays below the notch. Click it to speak and paste."
        case .hover: return "When on, point at the notch to record or to open Dito, without shortcuts."
        case .shortcut: return "When on, press Control + Option + O in any app to open this panel."
        case .login: return "When on, Dito starts by itself with your Mac."
        case .calls: return "When on, recordings include what you hear in calls, even with headphones. Speak and paste only hears you."
        case .language: return "Detecting works for most people. Choose one if Dito gets it wrong."
        case .model: return "The arrow gets the best model for this Mac. A separate program downloads it, so Dito stays offline."
        case .microphone: return "Needed to record. The audio stays on this Mac."
        case .paste: return "Needed to paste for you. Without it, Dito only copies the text."
        case .privacy: return "Your audio and text never leave this Mac: macOS blocks Dito from the internet."
        }
    }
}

/// A small screen that acts out the current settings.
struct SettingsPreview: View {
    let options: Options
    let topic: Topic?
    let playing: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var start = Date()

    private static let notch = CGSize(width: 104, height: 18)

    private struct Moment {
        var phase = Phase.idle, before = Phase.idle
        var since = 1.0, time = 1.0, progress = 0.0
        var pointing = false, panel = false
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 24, paused: still || !playing)) { context in
            scene(moment(still || !playing ? 1.2 : max(0, context.date.timeIntervalSince(start))))
        }
        .frame(height: 124)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .environment(\.colorScheme, .dark)
        .onChange(of: topic) { start = Date() }
        .accessibilityHidden(true)
    }

    /// Settings about recording play a whole recording; the others show the moment they matter.
    private func moment(_ t: Double) -> Moment {
        var m = Moment()
        m.time = t
        switch topic {
        case .panel, .shortcut: m.panel = true
        case .floating: break
        case .hover: m.pointing = true
        default:
            let s = t.truncatingRemainder(dividingBy: 6.4)
            if s < 2.8 { (m.phase, m.before, m.since) = (.recording, .idle, s) }
            else if s < 4.8 { (m.phase, m.before, m.since, m.progress) = (.processing, .recording, s - 2.8, min(1, (s - 2.8) / 1.8)) }
            else if s < 5.8 { (m.phase, m.before, m.since) = (.done, .processing, s - 4.8) }
            else { (m.before, m.since) = (.done, s - 5.8) }
        }
        return m
    }

    private func scene(_ m: Moment) -> some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [Color(red: 0.33, green: 0.38, blue: 0.56), Color(red: 0.52, green: 0.40, blue: 0.50)], startPoint: .topLeading, endPoint: .bottomTrailing)
            menuBar(m).frame(height: Self.notch.height).background(.black.opacity(0.22))
            tab(m)
            if m.panel { panel.offset(x: options.inBar ? 88 : 0, y: options.inBar ? 24 : Self.notch.height + 26) }
            if m.pointing {
                Image(systemName: "cursorarrow").font(.system(size: 13)).foregroundStyle(.white).shadow(radius: 1)
                    .offset(x: 14, y: options.hover && options.inNotch ? 30 : 10)
            }
        }
    }

    private func menuBar(_ m: Moment) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "apple.logo")
            ForEach([20, 14, 18], id: \.self) { Capsule().fill(.white.opacity(0.35)).frame(width: $0, height: 3) }
            Spacer()
            if options.inBar {
                HStack(spacing: 3) {
                    Image(nsImage: icon(m)).resizable().frame(width: 15, height: 12.6)
                    let text = barText(m)
                    if !text.isEmpty { Text(text).fixedSize() }
                }
            }
            Image(systemName: "wifi")
            Text("9:41")
        }
        .font(.system(size: 8.5, weight: .medium).monospacedDigit()).foregroundStyle(.white).padding(.horizontal, 9)
    }

    private func barText(_ m: Moment) -> String {
        if !options.inNotch, m.phase == .done { return "Pasted" }
        guard options.barText else { return "" }
        switch m.phase {
        case .recording: return clock(12 + m.since)
        case .processing: return "\(Int(m.progress * 100))%"
        default: return ""
        }
    }

    /// The real icon, including the way it moves between shapes.
    private func icon(_ m: Moment) -> NSImage {
        func pose(_ p: Phase, _ progress: Double) -> IconArt.Pose { IconArt.pose(p, level: voice(m.time, 3), progress: progress, time: m.time) }
        var art = IconArt(pose(m.before, 1))
        for _ in 0..<Int(min(m.since, 0.8) * 120) { art.step(to: pose(m.phase, m.progress), dt: 1 / 120) }
        return art.image(ink: .white)
    }

    private func voice(_ t: Double, _ i: Int) -> CGFloat {
        let x = t * 7 - Double(i) * 0.55
        return CGFloat(0.15 + 0.75 * abs(sin(x * 0.7) * sin(x * 0.31 + 1)))
    }

    // MARK: Notch

    private func tab(_ m: Moment) -> some View {
        let simple = options.tab == .minimal
        let kind: Tab? = !options.inNotch ? nil : m.phase == .recording ? .recording : m.phase == .processing ? .processing
            : m.phase == .done ? .message : (m.pointing && options.hover) || (m.panel && !options.inBar) ? .actions : options.floating ? .button : nil
        let depth: CGFloat = kind == nil ? 0 : kind == .button ? 15 : simple && kind != .actions ? 17 : 22
        return NotchShape(corner: 8).fill(.black)
            .overlay(alignment: .bottom) { tabContent(kind, m).frame(height: depth).opacity(kind == nil ? 0 : 1) }
            .frame(width: Self.notch.width, height: Self.notch.height + depth)
            .animation(still ? nil : .spring(response: 0.4, dampingFraction: 0.72), value: kind)
    }

    @ViewBuilder private func tabContent(_ kind: Tab?, _ m: Moment) -> some View {
        let count = options.tab == .detailed ? 13 : 19
        HStack(spacing: 5) {
            switch kind {
            case .recording:
                if options.tab != .minimal { dot("xmark", .white.opacity(0.2)) }
                bars(count, m, fill: 1)
                if options.tab == .detailed { Text(clock(12 + m.since)).fixedSize() }
                if options.tab != .minimal { dot("checkmark", Brand.heroTop) }
            case .processing:
                bars(count, m, fill: m.progress)
                if options.tab != .minimal { Text("\(Int(m.progress * 100))%").fixedSize() }
            case .message:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Brand.glow)
                Text("Pasted")
            case .actions:
                ForEach(Action.all) { Image(systemName: $0.icon).frame(maxWidth: .infinity) }
            case .button: Image(systemName: "mic.fill").foregroundStyle(Brand.glow)
            case .result, nil: EmptyView()
            }
        }
        .font(.system(size: 7.5, weight: .semibold, design: .rounded).monospacedDigit()).foregroundStyle(.white).padding(.horizontal, 7)
    }

    private func dot(_ icon: String, _ color: Color) -> some View {
        Image(systemName: icon).font(.system(size: 5.5, weight: .bold)).frame(width: 12, height: 12).background(color, in: Circle())
    }

    private func bars(_ count: Int, _ m: Moment, fill: Double) -> some View {
        HStack(spacing: 1.3) {
            ForEach(0..<count, id: \.self) { i in
                Capsule().fill(Double(i) < fill * Double(count) ? Brand.glow : .white.opacity(0.28))
                    .frame(width: 1.4, height: 1.5 + 8.5 * voice(m.phase == .recording ? m.time : m.time - m.since, count - i))
            }
        }
    }

    // MARK: Panel

    private var panel: some View {
        let full = options.panel == .full
        return VStack(alignment: .leading, spacing: 5) {
            if full {
                RoundedRectangle(cornerRadius: 4).fill(Brand.hero).frame(height: 15)
                HStack(spacing: 4) { ForEach(0..<2, id: \.self) { _ in RoundedRectangle(cornerRadius: 3).fill(.white.opacity(0.14)).frame(height: 11) } }
            } else {
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 3).fill(Brand.hero)
                    ForEach(0..<2, id: \.self) { _ in RoundedRectangle(cornerRadius: 3).fill(.white.opacity(0.14)).frame(width: 16) }
                }
                .frame(height: 11)
            }
            ForEach(0..<(full ? 5 : 3), id: \.self) { i in
                VStack(alignment: .leading, spacing: 2) {
                    Capsule().fill(.white.opacity(0.5)).frame(width: [78, 62, 70, 54, 74][i], height: 2.5)
                    if full { Capsule().fill(.white.opacity(0.22)).frame(width: 26, height: 2) }
                }
            }
        }
        .padding(6).frame(width: full ? 112 : 98, alignment: .leading)
        .background(Color(white: 0.13), in: RoundedRectangle(cornerRadius: 7))
        .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
    }
}
