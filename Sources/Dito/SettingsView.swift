import AVFoundation
import SwiftUI

struct LanguageMenu<L: View>: View {
    @ObservedObject var model: AppModel
    @ViewBuilder let label: L
    var body: some View {
        Menu {
            Picker("Spoken language", selection: $model.language) {
                let sorted = model.sortedLanguages
                Text(AppModel.languageName("auto")).tag("auto")
                ForEach(sorted.mine, id: \.self) { Text(AppModel.languageName($0)).tag($0) }
                Divider()
                ForEach(sorted.others, id: \.self) { Text(AppModel.languageName($0)).tag($0) }
            }
            .pickerStyle(.inline)
        } label: { label }
        .accessibilityLabel("Spoken language")
    }
}

/// Slides over the panel when the gear is clicked.
struct SettingsView: View {
    @ObservedObject var model: AppModel
    let back: () -> Void
    /// The setting under the pointer; stays on the last one.
    @State private var topic: Topic?

    init(model: AppModel, topic: Topic? = nil, back: @escaping () -> Void) {
        self.model = model
        self.back = back
        _topic = State(initialValue: topic)
    }

    private var options: Options { model.options }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
                IconButton(icon: "chevron.left", label: "Back", action: back)
                Text("Settings").font(.system(size: 14, weight: .semibold))
                Spacer()
                Button("Quit Dito") { NSApp.terminate(nil) }.buttonStyle(.plain).font(.callout).foregroundStyle(.secondary).padding(.trailing, 6)
            }
            VStack(spacing: 7) {
                SettingsPreview(options: options, topic: topic, playing: model.panelOpen)
                Text(explanation ?? "Point at a setting to see what it changes.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 32, maxHeight: 32)
            }
            group {
                choice("Show in", .place, $model.options.place)
                choice("Panel", .panel, $model.options.panel)
                if options.inNotch { choice("Notch tab", .tab, $model.options.tab) }
            }
            group {
                if options.inBar { toggle("Time and % in the menu bar", .barText, $model.options.barText) }
                if options.inNotch {
                    toggle("Keep button below the notch", .floating, $model.options.floating)
                    toggle("Quick actions when pointing at the notch", .hover, $model.options.hover)
                }
                toggle("Open this panel with ⌃⌥O", .shortcut, $model.options.shortcut)
                toggle("Open at login", .login, Binding(get: { model.openAtLogin }, set: { model.setOpenAtLogin($0) }))
            }
            group {
                toggle("Record both sides of calls", .calls, $model.options.calls)
                row("Language", .language) {
                    LanguageMenu(model: model) { Text(AppModel.languageName(model.language)) }.modifier(PlainMenu())
                }
                row("Model", .model) {
                    if let d = model.download {
                        ProgressView(value: d.fraction).frame(width: 90).tint(Brand.glow)
                        Text(d.fraction.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit().foregroundStyle(.secondary)
                            .frame(width: 38, alignment: .trailing)
                        IconButton(icon: "xmark", label: "Stop the download") { model.cancelDownload() }
                    } else {
                        IconButton(icon: "arrow.down.circle", label: "Get the best model for this Mac") { model.getModel("best") }
                        Menu(name(model.speechModel)) {
                            Picker("Model", selection: $model.speechModel) { ForEach(model.models, id: \.self) { Text(name($0)).tag($0) } }
                                .pickerStyle(.inline)
                            Menu("Download another") {
                                ForEach(Download.available().filter { !model.models.contains("ggml-\($0.name).bin") }, id: \.name) { m in
                                    Button("\(m.name)  (\(m.size))") { model.getModel(m.name) }
                                }
                            }
                        }
                        .modifier(PlainMenu())
                    }
                }
            }
            group {
                permission("Microphone", .microphone, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized, "Privacy_Microphone")
                permission("Paste automatically", .paste, model.canPaste, "Privacy_Accessibility")
                row("Privacy", .privacy) {
                    Label("Local only", systemImage: "lock.fill").font(.callout.weight(.semibold)).foregroundStyle(Brand.safe)
                        .padding(.horizontal, 10).frame(height: 22).background(Brand.safe.opacity(0.15), in: Capsule())
                }
            }
            HStack(spacing: 16) {
                Button("Recordings folder") { NSWorkspace.shared.open(model.store.dir) }
                Button("Models folder") { NSWorkspace.shared.open(Whisper.modelsDir) }
            }
            .buttonStyle(.plain).font(.callout).foregroundStyle(.secondary).padding(.horizontal, 6)
        }
        .padding(12)
        .animation(.easeOut(duration: 0.18), value: options.place)
    }

    private var explanation: String? {
        guard topic == .model else { return topic?.text(options) }
        if let d = model.download {
            return d.bytes == 0 ? "Looking for the model…" : "Downloading \(d.name) (\(Download.size(d.bytes))). You can keep using Dito."
        }
        return model.downloadNote ?? topic?.text(options)
    }

    private func name(_ model: String) -> String {
        model.isEmpty ? "None" : model.replacingOccurrences(of: "ggml-", with: "").replacingOccurrences(of: ".bin", with: "")
    }

    private func group<V: View>(@ViewBuilder _ content: () -> V) -> some View {
        VStack(spacing: 0, content: content).padding(.horizontal, 12).padding(.vertical, 4)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
    }

    private func row<V: View>(_ title: String, _ about: Topic, @ViewBuilder _ control: () -> V) -> some View {
        HStack(spacing: 8) { Text(title); Spacer(minLength: 0); control() }.frame(height: 30)
            .contentShape(Rectangle())
            .onHover { if $0 { topic = about } }
            .accessibilityElement(children: .contain).accessibilityHint(about.text(options))
    }

    private func toggle(_ title: String, _ about: Topic, _ value: Binding<Bool>) -> some View {
        row(title, about) { Toggle(title, isOn: value).labelsHidden().toggleStyle(.switch).controlSize(.mini).tint(Brand.glow) }
    }

    private func choice<T: RawRepresentable & CaseIterable & Hashable>(_ title: String, _ about: Topic, _ value: Binding<T>) -> some View where T.RawValue == String {
        row(title, about) {
            Picker(title, selection: value) { ForEach(Array(T.allCases), id: \.self) { Text($0.rawValue).tag($0) } }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
        }
    }

    private func permission(_ title: String, _ about: Topic, _ ok: Bool, _ pane: String) -> some View {
        row(title, about) {
            if ok { Label("Allowed", systemImage: "checkmark").foregroundStyle(.secondary) }
            else { Button("Allow") { model.openSettings(pane) }.controlSize(.small) }
        }
    }

    private struct PlainMenu: ViewModifier {
        func body(content: Content) -> some View { content.menuStyle(.borderlessButton).fixedSize().foregroundStyle(.secondary) }
    }
}
