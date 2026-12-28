import AppKit
import Combine
import SwiftUI

/// Accepts the first click without taking focus from the app the user is typing in.
final class ClickHost<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// macOS keeps windows below the menu bar; this one starts behind the notch.
final class NotchPanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// The notch of the current screen and whether the tab is out.
@MainActor
final class NotchState: ObservableObject {
    @Published var open = false
    @Published var notch = CGSize(width: 220, height: 0)
}

/// A tab that slides out of the notch during recording, transcription and the final notice, then goes back in,
/// unless "Keep button below the notch" is on. Pointing at the notch can also bring it out. Without a notch, it comes from below the menu bar.
@MainActor
final class FloatingPanel {
    let panel = NotchPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    let state = NotchState()
    private let model: AppModel
    private var bag = Set<AnyCancellable>()
    private var mouse: Any?
    private var watch: Timer?
    private var away = 0

    init(model: AppModel) {
        self.model = model
        let host = ClickHost(rootView: NotchView(model: model, state: state))
        host.sizingOptions = []
        host.safeAreaRegions = []
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.animationBehavior = .none
        panel.hidesOnDeactivate = false
        panel.contentView = host
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in MainActor.assumeIsolated { if self?.panel.isVisible == true { self?.place() } } }.store(in: &bag)
        // objectWillChange fires before the change; receive(on:) reads the updated state.
        model.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] in self?.refresh() }.store(in: &bag)
        model.pointerOnTab = { [weak self] in self?.pointerOn(depth: 110) ?? false }
        refresh()
    }

    private func refresh() {
        followMouse(model.options.hover && model.options.inNotch)
        let wanted = model.tab != nil
        guard wanted != state.open else { return }
        if wanted {
            if panel.isVisible { state.open = true; return }
            place()
            panel.orderFrontRegardless()
            panel.contentView?.layoutSubtreeIfNeeded()
            // The closed tab is drawn first, so only the slide is animated.
            DispatchQueue.main.async { [self] in
                state.open = model.tab != nil
                if !state.open { panel.orderOut(nil) }
            }
        } else {
            state.open = false
            Task {
                try? await Task.sleep(for: .seconds(0.5))
                if !state.open { panel.orderOut(nil) }
            }
        }
    }

    private func place() {
        guard let screen = (model.pointing ? Self.screenPointedAt() : nil) ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let (notch, center, top) = Self.geometry(screen)
        if state.notch != notch { state.notch = notch }
        let size = NotchView.size(notch)
        panel.setFrame(NSRect(x: center - size.width / 2, y: top - size.height, width: size.width, height: size.height), display: true)
    }

    private static func geometry(_ screen: NSScreen) -> (notch: CGSize, center: CGFloat, top: CGFloat) {
        if screen.safeAreaInsets.top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            return (CGSize(width: right.minX - left.maxX, height: screen.safeAreaInsets.top), (left.maxX + right.minX) / 2, screen.frame.maxY)
        }
        return (CGSize(width: 220, height: 0), screen.frame.midX, screen.visibleFrame.maxY)
    }

    /// The visible tab, in the view's coordinates: the open panel's arrow points to it.
    var anchor: NSRect { NSRect(x: 0, y: 0, width: state.notch.width, height: state.notch.height + NotchView.actionsDepth) }

    // MARK: Pointing at the notch

    private func followMouse(_ on: Bool) {
        if on, mouse == nil {
            mouse = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
                MainActor.assumeIsolated { self?.mouseMoved() }
            }
        } else if !on, let m = mouse {
            NSEvent.removeMonitor(m)
            mouse = nil
        }
    }

    private func mouseMoved() {
        guard watch == nil, Self.screenPointedAt() != nil else { return }
        away = 0
        // Waits a moment, so passing by doesn't bring the tab out; then watches until the pointer leaves.
        let t = Timer(timeInterval: 0.12, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.checkPointer() } }
        RunLoop.main.add(t, forMode: .common)
        watch = t
    }

    private func checkPointer() {
        let onTab = model.pointing && pointerOn(depth: NotchView.actionsDepth + 24)
        let near = onTab || Self.screenPointedAt() != nil
        away = near ? 0 : away + 1
        if near, !model.pointing { model.pointing = true }
        if away >= (model.pointing ? 3 : 1) {
            if model.pointing { model.pointing = false }
            watch?.invalidate()
            watch = nil
        }
    }

    private func pointerOn(depth: CGFloat) -> Bool {
        let height = state.notch.height + depth
        return panel.isVisible && NSRect(x: panel.frame.minX - 10, y: panel.frame.maxY - height, width: panel.frame.width + 20, height: height + 1)
            .contains(NSEvent.mouseLocation)
    }

    /// Behind the notch or, on screens without one, at the very top edge.
    private static func screenPointedAt() -> NSScreen? {
        let p = NSEvent.mouseLocation
        return NSScreen.screens.first { s in
            let g = geometry(s), depth = g.notch.height > 0 ? g.notch.height : 2
            return abs(p.x - g.center) <= g.notch.width / 2 && p.y >= s.frame.maxY - depth && p.y <= s.frame.maxY + 1
        }
    }
}
