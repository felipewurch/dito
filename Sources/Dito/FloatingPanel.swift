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
/// unless "Keep button below the notch" is on. Without a notch, it comes from below the menu bar.
@MainActor
final class FloatingPanel {
    let panel = NotchPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    let state = NotchState()
    private let model: AppModel
    private var bag = Set<AnyCancellable>()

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
        refresh()
    }

    private func refresh() {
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
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        var notch = CGSize(width: 220, height: 0), center = screen.frame.midX, top = screen.visibleFrame.maxY
        if screen.safeAreaInsets.top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            notch = CGSize(width: right.minX - left.maxX, height: screen.safeAreaInsets.top)
            center = (left.maxX + right.minX) / 2
            top = screen.frame.maxY
        }
        if state.notch != notch { state.notch = notch }
        let size = NotchView.size(notch)
        panel.setFrame(NSRect(x: center - size.width / 2, y: top - size.height, width: size.width, height: size.height), display: true)
    }
}
