import Foundation

/// The tests keep their settings apart, so they never change the person's own.
let prefs: UserDefaults = {
    guard let mode = ["--check", "--shots", "--get"].first(where: CommandLine.arguments.contains) else { return .standard }
    let name = "local.dito.tests" + mode, tests = UserDefaults(suiteName: name)!
    tests.removePersistentDomain(forName: name)
    return tests
}()

/// How Dito looks and where it shows up.
struct Options: Equatable {
    enum Place: String, CaseIterable { case both = "Both", menuBar = "Menu bar", notch = "Notch" }
    enum Size: String, CaseIterable { case full = "Full", compact = "Compact" }
    enum Detail: String, CaseIterable { case minimal = "Minimal", standard = "Standard", detailed = "Detailed" }

    var place = Place.both
    var panel = Size.full
    var tab = Detail.standard
    /// Time and percentage next to the menu bar icon.
    var barText = true
    /// Keeps a microphone button below the notch.
    var floating = false
    /// Pointing at the notch brings out the quick actions.
    var hover = false
    /// Control + Option + O opens the panel.
    var shortcut = false
    /// Recordings include what the Mac plays, such as the other people in a call.
    var calls = true

    var inBar: Bool { place != .notch }
    var inNotch: Bool { place != .menuBar }

    /// Without the menu bar icon, there must be another way to open the panel.
    mutating func keepReachable() { if place == .notch, !hover, !shortcut { hover = true } }

    static func load() -> Options {
        func choice<T: RawRepresentable>(_ key: String, _ normal: T) -> T where T.RawValue == String {
            prefs.string(forKey: key).flatMap(T.init) ?? normal
        }
        func flag(_ key: String, _ normal: Bool) -> Bool { prefs.object(forKey: key) as? Bool ?? normal }
        var o = Options()
        o.place = choice("place", o.place)
        o.panel = choice("panel", o.panel)
        o.tab = choice("tab", o.tab)
        o.barText = flag("barText", o.barText)
        o.floating = flag("floating", o.floating)
        o.hover = flag("hover", o.hover)
        o.shortcut = flag("shortcut", o.shortcut)
        o.calls = flag("calls", o.calls)
        o.keepReachable()
        return o
    }

    func save() {
        prefs.set(place.rawValue, forKey: "place")
        prefs.set(panel.rawValue, forKey: "panel")
        prefs.set(tab.rawValue, forKey: "tab")
        prefs.set(barText, forKey: "barText")
        prefs.set(floating, forKey: "floating")
        prefs.set(hover, forKey: "hover")
        prefs.set(shortcut, forKey: "shortcut")
        prefs.set(calls, forKey: "calls")
    }
}
