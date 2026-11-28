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
    private static let missionControlBinary =
        URL(fileURLWithPath: "/System/Applications/Mission Control.app/Contents/MacOS/Mission Control")

    // Virtual key codes (Carbon kVK_*).
    private enum Key {
        static let leftArrow: UInt16 = 123, rightArrow: UInt16 = 124, downArrow: UInt16 = 125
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
            NSWorkspace.shared.openApplication(at: missionControlApp, configuration: .init())
        case .appExpose:
            // Mission Control's binary takes "2" for App Exposé and "1" for Show Desktop.
            missionControl(argument: "2")
        case .showDesktop:
            missionControl(argument: "1")
        case .previousSpace:
            postKey(Key.leftArrow, flags: [.maskControl], arrow: true)
        case .nextSpace:
            postKey(Key.rightArrow, flags: [.maskControl], arrow: true)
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

    private static func missionControl(argument: String) {
        let p = Process()
        p.executableURL = missionControlBinary
        p.arguments = [argument]
        do { try p.run() } catch { Log.info("Mission Control \(argument) failed: \(error)") }
    }

    private static func postKey(_ key: UInt16, flags: CGEventFlags, arrow: Bool = false) {
        let source = CGEventSource(stateID: .hidSystemState)
        // Real arrow-key events carry the fn and numeric-pad flags; macOS's Space-switching hotkeys
        // ignore synthetic arrows without them.
        let f = arrow ? flags.union([.maskSecondaryFn, .maskNumericPad]) : flags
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
