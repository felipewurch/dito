import Foundation

/// Turns Whisper's sparse progress reports into a steady 0 to 1.
/// Whisper reports once per 30 seconds of audio, so short recordings only get "100%" at the end:
/// between reports, the value follows the time this Mac usually takes.
struct Estimate {
    private var base = 0.0
    private var baseTime: Double
    private var remaining: Double
    private var shown = 0.0
    private let started: Double

    init(now: Double, expected: Double) {
        (started, baseTime, remaining) = (now, now, max(0.3, expected))
    }

    mutating func report(_ p: Double, now: Double) {
        guard p > base, p < 1 else { return }
        remaining = max(0.3, (now - started) * (1 - p) / p)
        (base, baseTime) = (p, now)
    }

    /// Never goes back, and only the end of the transcription reaches 1.
    mutating func value(now: Double) -> Double {
        let x = max(0, (now - baseTime) / remaining)
        let part = x < 0.8 ? x : 0.8 + 0.18 * (1 - exp(-(x - 0.8) / 0.18))
        shown = max(shown, base + (1 - base) * part)
        return min(shown, 0.99)
    }

    // MARK: Speed of this Mac, per model

    private static func chunks(_ duration: Double) -> Double { max(1, (duration / 30).rounded(.up)) }
    private static func key(_ model: String) -> String { "secondsPerChunk." + model }

    static func expected(_ duration: Double, model: String) -> Double {
        let known = UserDefaults.standard.double(forKey: key(model))
        return chunks(duration) * (known > 0 ? known : 1.7)
    }

    static func learn(_ duration: Double, took: Double, model: String) {
        let known = UserDefaults.standard.double(forKey: key(model)), new = took / chunks(duration)
        UserDefaults.standard.set(known > 0 ? (known + new) / 2 : new, forKey: key(model))
    }
}
