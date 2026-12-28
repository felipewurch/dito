import AppKit
import SwiftUI

/// The menu bar drawing: five strokes that move between shapes (bars, check mark, exclamation mark).
struct IconArt {
    static let size = NSSize(width: 19, height: 16)

    struct Pose {
        var strokes: [CGFloat] // x0, y0, x1, y1 for each stroke
        var fill: CGFloat = 0  // how much is painted, from left to right
        var track: CGFloat = 1 // opacity of the unpainted part
        var warm: CGFloat = 1  // painted part: 1 is coral, 0 is the menu bar's color
    }

    private(set) var now: Pose
    private var speed = [CGFloat](repeating: 0, count: 20)

    init(_ pose: Pose) { now = pose }

    static func pose(_ phase: Phase, level: CGFloat = 0, progress: CGFloat = 0, time: Double = 0, still: Bool = false) -> Pose {
        func bars(_ height: (Int) -> CGFloat) -> [CGFloat] {
            (0..<5).flatMap { i -> [CGFloat] in
                let x = 2.3 + CGFloat(i) * 3.6, h = max(0, min(1, height(i))) * 5.8
                return [x, 8 - h, x, 8 + h]
            }
        }
        let t = still ? 0 : time
        switch phase {
        case .idle: return Pose(strokes: bars { [0.25, 0.65, 1, 0.5, 0.25][$0] })
        case .recording:
            return Pose(strokes: bars { 0.12 + level * [0.6, 0.85, 1, 0.8, 0.55][$0] * (0.8 + 0.2 * sin(t * 11 + Double($0) * 1.9)) }, fill: 1)
        case .processing:
            return Pose(strokes: bars { 0.55 + 0.3 * sin(t * 5 - Double($0) * 0.95) }, fill: progress, track: 0.35)
        case .done:
            let short: [CGFloat] = [3, 8, 7.4, 3.6], long: [CGFloat] = [7.4, 3.6, 16, 12.6]
            return Pose(strokes: short + short + long + long + long, fill: 1, warm: 0)
        case .failed:
            let stem: [CGFloat] = [9.5, 7, 9.5, 13.4], dot: [CGFloat] = [9.5, 2.8, 9.5, 2.8]
            return Pose(strokes: stem + stem + dot + stem + stem, fill: 1)
        }
    }

    /// Moves toward the target: strokes with a light spring, the rest smoothly.
    mutating func step(to target: Pose, dt: CGFloat) {
        for i in now.strokes.indices {
            speed[i] += ((target.strokes[i] - now.strokes[i]) * 320 - speed[i] * 27) * dt
            now.strokes[i] += speed[i] * dt
        }
        let k = 1 - exp(-dt * 12)
        now.fill += (target.fill - now.fill) * k
        now.track += (target.track - now.track) * k
        now.warm += (target.warm - now.warm) * k
    }

    func settled(at target: Pose) -> Bool {
        zip(now.strokes, target.strokes).allSatisfy { abs($0 - $1) < 0.03 } && speed.allSatisfy { abs($0) < 0.3 }
            && abs(now.fill - target.fill) < 0.01 && abs(now.track - target.track) < 0.01 && abs(now.warm - target.warm) < 0.01
    }

    /// `ink` is the menu bar's text color.
    func image(ink: NSColor) -> NSImage {
        let pose = now
        return NSImage(size: Self.size, flipped: false) { rect in
            let path = NSBezierPath()
            path.lineWidth = 2.3
            path.lineCapStyle = .round
            for i in stride(from: 0, to: 20, by: 4) {
                path.move(to: NSPoint(x: pose.strokes[i], y: pose.strokes[i + 1]))
                path.line(to: NSPoint(x: pose.strokes[i + 2] + 0.01, y: pose.strokes[i + 3]))
            }
            let edge = 1 + pose.fill * 17
            NSGraphicsContext.saveGraphicsState()
            NSRect(x: edge, y: 0, width: rect.width, height: rect.height).clip()
            ink.withAlphaComponent(ink.alphaComponent * pose.track).setStroke()
            path.stroke()
            NSGraphicsContext.restoreGraphicsState()
            if pose.fill > 0.005 {
                NSRect(x: 0, y: 0, width: edge, height: rect.height).clip()
                (ink.blended(withFraction: pose.warm, of: Brand.signal) ?? Brand.signal).setStroke()
                path.stroke()
            }
            return true
        }
    }
}

/// Keeps the menu bar icon in step with the app. The timer only runs while something moves.
@MainActor
final class StatusIcon {
    private let button: NSStatusBarButton
    private let model: AppModel
    private var art = IconArt(IconArt.pose(.idle))
    private var timer: Timer?
    private var last = CACurrentMediaTime()
    private var label = ""

    init(button: NSStatusBarButton, model: AppModel) {
        (self.button, self.model) = (button, model)
        button.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        button.imagePosition = .imageLeading
        draw(resting: true)
        refresh()
    }

    func refresh() {
        let title: String, text: String
        switch model.phase {
        case .idle: (title, text) = ("", "Dito")
        case .recording: (title, text) = (" " + clock(model.elapsed), "Dito, recording")
        case .processing: (title, text) = (" \(Int(model.progress * 100))%", "Dito, transcribing")
        case .done: (title, text) = ("", "Dito, done")
        case .failed: (title, text) = ("", "Dito, needs attention")
        }
        // Without the tab, the result is only shown here.
        let notice = model.options.inNotch || model.active != nil || model.dictating ? nil : model.message
        let shown = notice.map { " " + $0 } ?? (model.options.barText ? title : "")
        if button.title != shown { button.title = shown }
        if label != text { label = text; button.setAccessibilityLabel(text) }
        guard timer == nil, !(model.phase == .idle && art.settled(at: IconArt.pose(.idle))) else { return }
        last = CACurrentMediaTime()
        let t = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        let time = CACurrentMediaTime(), phase = model.phase
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let target = IconArt.pose(phase, level: CGFloat(model.levels.last ?? 0), progress: model.progress, time: time, still: still)
        if still {
            art = IconArt(target)
        } else {
            // Small steps keep the spring stable if a frame is late.
            let dt = min(0.1, time - last)
            for _ in 0..<4 { art.step(to: target, dt: dt / 4) }
        }
        last = time
        let resting = phase != .recording && phase != .processing && art.settled(at: target)
        draw(resting: resting && phase == .idle)
        if resting { timer?.invalidate(); timer = nil }
    }

    private func draw(resting: Bool) {
        let dark = button.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let image = art.image(ink: resting ? .black : dark ? .white : .black.withAlphaComponent(0.85))
        image.isTemplate = resting // at rest, macOS picks the color
        button.image = image
    }
}
