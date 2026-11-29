import AppKit
import ApplicationServices
import LogicullCore

enum PrivacyPane {
    case accessibility, inputMonitoring

    var url: URL {
        switch self {
        case .accessibility:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        case .inputMonitoring:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!
        }
    }
}

/// Carries out an `Action`.
enum ActionRunner {
    private static let missionControlApp = URL(fileURLWithPath: "/System/Applications/Mission Control.app")

    // Virtual key codes (Carbon kVK_*).
    private enum Key {
        static let leftArrow: UInt16 = 123, rightArrow: UInt16 = 124, downArrow: UInt16 = 125, upArrow: UInt16 = 126
        static let leftBracket: UInt16 = 33, rightBracket: UInt16 = 30
        static let f11: UInt16 = 103
    }

    static var accessibilityGranted: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt, which also adds Logicull to the Accessibility list.
    static func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    static func openPrivacyPane(_ pane: PrivacyPane) {
        NSWorkspace.shared.open(pane.url)
    }

    static func run(_ action: Action) {
        if action.needsAccessibility && !accessibilityGranted {
            Log.info("Skipping \(action.title): Accessibility permission not granted")
            return
        }
        switch action {
        case .native, .nothing:
            break
        case .missionControl:
            openMissionControl(mode: "0", fallback: Key.upArrow, flags: [.maskControl])
        case .showDesktop:
            openMissionControl(mode: "1", fallback: Key.f11)
        case .appExpose:
            openMissionControl(mode: "2", fallback: Key.downArrow, flags: [.maskControl])
        case .previousSpace:
            postKey(Key.leftArrow, flags: [.maskControl])
        case .nextSpace:
            postKey(Key.rightArrow, flags: [.maskControl])
        case .back:
            postKey(Key.leftBracket, flags: [.maskCommand])
        case .forward:
            postKey(Key.rightBracket, flags: [.maskCommand])
        case .middleClick:
            middleClick()
        case .shortcut(let combo):
            postKey(combo.keyCode, flags: CGEventFlags(rawValue: combo.modifiers))
        case .openApp(let path):
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: .init()) { _, error in
                if let error { Log.info("Couldn't open \(path): \(error.localizedDescription)") }
            }
        }
    }

    /// Mission Control.app takes "0" for Mission Control, "1" for Show Desktop and "2" for App Exposé.
    /// It has to be opened through Launch Services: macOS kills it (launch constraint violation) when its
    /// binary is started as a child process.
    /// If a version of macOS won't open it, press the default keyboard shortcut instead.
    private static func openMissionControl(mode: String, fallback key: UInt16, flags: CGEventFlags = []) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = [mode]
        configuration.activates = false   // App Exposé shows the frontmost app's windows
        NSWorkspace.shared.openApplication(at: missionControlApp, configuration: configuration) { _, error in
            guard let error else { return }
            Log.info("Mission Control \(mode) failed (\(error.localizedDescription)), pressing its shortcut instead")
            DispatchQueue.main.async { postKey(key, flags: flags) }
        }
    }

    private static func postKey(_ key: UInt16, flags: CGEventFlags) {
        let source = CGEventSource(stateID: .hidSystemState)
        let f = CGEventFlags(rawValue: KeyCombo(keyCode: key, modifiers: flags.rawValue).eventFlags)
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down) else { continue }
            e.flags = f
            e.post(tap: .cghidEventTap)
        }
    }

    private static func middleClick() {
        let source = CGEventSource(stateID: .hidSystemState)
        let location = CGEvent(source: nil)?.location ?? .zero   // global, top-left origin
        for type in [CGEventType.otherMouseDown, .otherMouseUp] {
            let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: location,
                            mouseButton: .center)
            e?.post(tap: .cghidEventTap)
        }
    }
}
