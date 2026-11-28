import AppKit
import Carbon.HIToolbox
import LogicullCore
import SwiftUI

/// Click, then press a key combination. Esc cancels.
struct ShortcutRecorder: View {
    @Binding var combo: KeyCombo?
    /// Start listening as soon as the view appears (used right after choosing "Keyboard shortcut…").
    var startRecording = false
    var onCancel: () -> Void = {}

    @StateObject private var recorder = KeyRecorder()

    var body: some View {
        Button {
            recorder.recording ? recorder.stop() : record()
        } label: {
            Text(recorder.recording ? "Type shortcut…" : (combo?.displayString ?? "Click to record"))
                .frame(minWidth: 110)
                .foregroundStyle(recorder.recording ? Color.accentColor : Color.primary)
        }
        .onAppear { if startRecording { record() } }
        .onDisappear { recorder.stop() }
    }

    private func record() {
        recorder.start { result in
            if let result { combo = result } else { onCancel() }
        }
    }
}

final class KeyRecorder: ObservableObject {
    @Published private(set) var recording = false
    private var monitor: Any?

    func start(_ done: @escaping (KeyCombo?) -> Void) {
        stop()
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            self.stop()
            if event.keyCode == UInt16(kVK_Escape) && event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty {
                done(nil)
            } else {
                // NSEvent and CGEvent use the same bit values for these four modifiers.
                let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
                done(KeyCombo(keyCode: event.keyCode, modifiers: UInt64(mods.rawValue)))
            }
            return nil
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
    }

    deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
}

extension KeyCombo {
    var displayString: String {
        let flags = CGEventFlags(rawValue: modifiers)
        var s = ""
        if flags.contains(.maskControl) { s += "⌃" }
        if flags.contains(.maskAlternate) { s += "⌥" }
        if flags.contains(.maskShift) { s += "⇧" }
        if flags.contains(.maskCommand) { s += "⌘" }
        return s + Self.keyName(keyCode)
    }

    private static let named: [Int: String] = [
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Return: "↩", kVK_Tab: "⇥", kVK_Space: "Space", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_Escape: "⎋", kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17",
        kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
    ]

    private static func keyName(_ code: UInt16) -> String {
        if let n = named[Int(code)] { return n }
        return translate(code)?.uppercased() ?? "Key \(code)"
    }

    /// The character this key produces on the current keyboard layout, ignoring modifiers.
    private static func translate(_ code: UInt16) -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let ptr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data
        return data.withUnsafeBytes { raw -> String? in
            guard let layout = raw.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return nil }
            var deadKeys: UInt32 = 0
            var chars = [UniChar](repeating: 0, count: 4)
            var length = 0
            let status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                        OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeys, chars.count,
                                        &length, &chars)
            guard status == noErr, length > 0 else { return nil }
            let s = String(utf16CodeUnits: chars, count: length)
            return s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : s
        }
    }
}
