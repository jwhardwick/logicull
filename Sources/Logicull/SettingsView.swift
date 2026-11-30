import AppKit
import LogicullCore
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var store: MappingStore
    @ObservedObject var status: StatusModel

    private static let swipes: [ThumbGesture] = [.up, .down, .left, .right]
    /// The Haptic Sense Panel is only on the MX Master 4, so hide it unless it's there or already set up.
    private var others: [MouseButton] {
        let hasPanel = status.device.readyButtons.contains(.hapticPanel)
            || store.mapping.action(for: .hapticPanel) != .native
        return [.back, .forward, .middle, .wheelMode] + (hasPanel ? [.hapticPanel] : [])
    }

    var body: some View {
        Form {
            Section("Thumb button") {
                row(ThumbGesture.click.title, gesture: .click, allowNative: true)
                ForEach(Self.swipes, id: \.self) { g in
                    row(g.title, gesture: g, allowNative: false)
                }
                LabeledContent("Swipe distance") {
                    HStack {
                        Text("Short").font(.caption).foregroundStyle(.secondary)
                        Slider(value: thresholdBinding, in: Double(Mapping.thresholdRange.lowerBound)...Double(Mapping.thresholdRange.upperBound))
                        Text("Long").font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(width: 260)
                }
            }

            Section("Other buttons") {
                ForEach(others, id: \.self) { b in
                    LabeledContent(b.title) {
                        ActionPicker(action: buttonBinding(b), allowNative: true)
                    }
                }
            }

            Section("Status") {
                LabeledContent("Input Monitoring") {
                    permission(granted: status.device.inputMonitoringGranted, pane: .inputMonitoring,
                               note: "Grant, then quit and reopen Logicull. Already on? Turn it off and on.")
                }
                LabeledContent("Accessibility") {
                    permission(granted: status.accessibilityGranted, pane: .accessibility,
                               note: "Needed for shortcuts and Spaces. Already on? Turn it off and on.")
                }
                LabeledContent("Mouse") {
                    if let name = status.device.name {
                        let transport = (status.device.transport ?? "").contains("Bluetooth") ? "Bluetooth" : "Receiver"
                        Text("\(name) · \(transport) · \(status.device.readyButtons.count) buttons ready")
                    } else {
                        Text("Not found").foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 540)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ title: String, gesture: ThumbGesture, allowNative: Bool) -> some View {
        LabeledContent(title) {
            ActionPicker(action: gestureBinding(gesture), allowNative: allowNative)
        }
    }

    @ViewBuilder
    private func permission(granted: Bool, pane: PrivacyPane, note: String) -> some View {
        if granted {
            Label("Granted", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        } else {
            HStack {
                Text(note).font(.caption).foregroundStyle(.secondary)
                Button("Open Settings") { ActionRunner.openPrivacyPane(pane) }
            }
        }
    }

    private func gestureBinding(_ g: ThumbGesture) -> Binding<Action> {
        Binding(get: { store.mapping.action(for: g) }, set: { store.mapping.thumb[g] = $0 })
    }

    private func buttonBinding(_ b: MouseButton) -> Binding<Action> {
        Binding(get: { store.mapping.action(for: b) }, set: { store.mapping.buttons[b] = $0 })
    }

    private var thresholdBinding: Binding<Double> {
        Binding(get: { Double(store.mapping.gestureThreshold) },
                set: { store.mapping.gestureThreshold = Int($0.rounded()) })
    }
}

/// A dropdown of actions, plus "Keyboard shortcut…" (with an inline recorder) and "Open app…".
struct ActionPicker: View {
    @Binding var action: Action
    let allowNative: Bool

    @State private var pendingShortcut = false

    private enum Choice: Hashable {
        case simple(Action), shortcut, openApp
    }

    private var selection: Binding<Choice> {
        Binding(
            get: {
                if pendingShortcut { return .shortcut }
                switch action {
                case .shortcut: return .shortcut
                case .openApp: return .openApp
                default: return .simple(action)
                }
            },
            set: { choice in
                switch choice {
                case .simple(let a):
                    pendingShortcut = false
                    action = a
                case .shortcut:
                    if case .shortcut = action { return }
                    pendingShortcut = true
                case .openApp:
                    pendingShortcut = false
                    DispatchQueue.main.async { chooseApp() }
                }
            })
    }

    var body: some View {
        HStack(spacing: 8) {
            Picker("", selection: selection) {
                ForEach(Action.choices(allowNative: allowNative), id: \.self) { a in
                    Text(a.title).tag(Choice.simple(a))
                }
                Divider()
                Text("Keyboard shortcut…").tag(Choice.shortcut)
                Text("Open app…").tag(Choice.openApp)
            }
            .labelsHidden()
            .frame(width: 190, alignment: .trailing)

            if pendingShortcut || isShortcut {
                ShortcutRecorder(combo: comboBinding, startRecording: pendingShortcut,
                                 onCancel: { pendingShortcut = false })
            } else if case .openApp(let path) = action {
                appLabel(path)
            }
        }
    }

    private var isShortcut: Bool {
        if case .shortcut = action { return true }
        return false
    }

    private var comboBinding: Binding<KeyCombo?> {
        Binding(
            get: { if case .shortcut(let c) = action { return c } else { return nil } },
            set: { c in
                pendingShortcut = false
                if let c { action = .shortcut(c) }
            })
    }

    private func appLabel(_ path: String) -> some View {
        HStack(spacing: 4) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                .resizable().frame(width: 16, height: 16)
            Text(FileManager.default.displayName(atPath: path).replacingOccurrences(of: ".app", with: ""))
                .lineLimit(1)
            Button("Change…") { chooseApp() }.buttonStyle(.link)
        }
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            action = .openApp(path: url.path)
        }
    }
}
