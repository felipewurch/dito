import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Global shortcuts via Carbon: no extra permission needed.
final class HotKeys {
    private var actions: [UInt32: () -> Void] = [:]
    private var refs: [UInt32: EventHotKeyRef] = [:]

    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, ctx in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            let me = Unmanaged<HotKeys>.fromOpaque(ctx!).takeUnretainedValue()
            DispatchQueue.main.async { me.actions[id.id]?() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
    }

    /// Control + Option + key. False if another app already uses the shortcut.
    func add(_ key: Int, _ action: @escaping () -> Void) -> Bool {
        let id = UInt32(key)
        var ref: EventHotKeyRef?
        let ok = RegisterEventHotKey(UInt32(key), UInt32(controlKey | optionKey),
                                     EventHotKeyID(signature: 0x54524E53, id: id),
                                     GetApplicationEventTarget(), 0, &ref) == noErr
        refs[id] = ref
        actions[id] = action
        return ok
    }

    func remove(_ key: Int) {
        if let ref = refs.removeValue(forKey: UInt32(key)) { UnregisterEventHotKey(ref) }
        actions[UInt32(key)] = nil
    }
}

enum Paster {
    static var allowed: Bool { AXIsProcessTrusted() }

    static func askPermission() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Pastes into the focused app and restores the previous clipboard contents.
    /// Without the Accessibility permission, only copies and returns false.
    @MainActor static func paste(_ text: String, fallback app: NSRunningApplication?) async -> Bool {
        let pb = NSPasteboard.general
        let old: [[NSPasteboard.PasteboardType: Data]] = (pb.pasteboardItems ?? []).map { item in
            Dictionary(uniqueKeysWithValues: item.types.compactMap { t in item.data(forType: t).map { (t, $0) } })
        }
        copy(text)
        guard allowed else { return false }
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier {
            guard let app, !app.isTerminated else { return false }
            app.activate()
            try? await Task.sleep(for: .milliseconds(250))
        }
        let mine = pb.changeCount
        let src = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: down)
            e?.flags = .maskCommand
            e?.post(tap: .cghidEventTap)
        }
        try? await Task.sleep(for: .milliseconds(900))
        if pb.changeCount == mine, !old.isEmpty {
            pb.clearContents()
            pb.writeObjects(old.map { types in
                let item = NSPasteboardItem()
                types.forEach { item.setData($1, forType: $0) }
                return item
            })
        }
        return true
    }
}
