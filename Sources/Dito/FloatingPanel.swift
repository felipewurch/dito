import AppKit
import Combine
import SwiftUI

/// Accepts the first click without taking focus from the app the user is typing in.
final class ClickHost<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Appears during recording, transcription and the final notice; then disappears,
/// unless "Keep floating button on screen" is on.
@MainActor
final class FloatingPanel {
    let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private let model: AppModel
    private let host: ClickHost<FloatingView>
    private var bag = Set<AnyCancellable>()
    private var placing = false
    private var hiding = false

    init(model: AppModel) {
        self.model = model
        host = ClickHost(rootView: FloatingView(model: model))
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.contentView = host
        NotificationCenter.default.publisher(for: NSWindow.didMoveNotification, object: panel)
            .sink { [weak self] _ in
                guard let self, !self.placing else { return }
                UserDefaults.standard.set([self.panel.frame.midX, self.panel.frame.minY], forKey: "floatingSpot")
            }.store(in: &bag)
        // objectWillChange fires before the change; receive(on:) reads the updated state.
        model.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] in self?.refresh() }.store(in: &bag)
        refresh()
    }

    private func refresh() {
        guard model.floating || model.active != nil || model.dictating || model.message != nil else {
            guard panel.isVisible, !hiding else { return }
            hiding = true
            NSAnimationContext.runAnimationGroup { $0.duration = 0.18; panel.animator().alphaValue = 0 } completionHandler: {
                MainActor.assumeIsolated {
                    if self.hiding { self.panel.orderOut(nil) }
                    self.hiding = false
                }
            }
            return
        }
        if hiding { hiding = false }
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        if size != panel.frame.size || !panel.isVisible { place(size) }
        if !panel.isVisible { panel.alphaValue = 0; panel.orderFrontRegardless() }
        if panel.alphaValue < 1 {
            NSAnimationContext.runAnimationGroup { $0.duration = 0.15; panel.animator().alphaValue = 1 }
        }
    }

    private func place(_ size: NSSize) {
        let saved = (UserDefaults.standard.array(forKey: "floatingSpot") as? [Double]).map { NSPoint(x: $0[0], y: $0[1]) }
        let savedScreen = saved.flatMap { p in NSScreen.screens.first { $0.frame.contains(p) } }
        guard let area = (savedScreen ?? NSScreen.main)?.visibleFrame else { return }
        let spot = savedScreen != nil ? saved! : NSPoint(x: area.midX, y: area.minY + 16)
        let x = min(max(spot.x - size.width / 2, area.minX), area.maxX - size.width)
        let y = min(max(spot.y, area.minY), area.maxY - size.height)
        placing = true
        panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
        DispatchQueue.main.async { self.placing = false }
    }
}
