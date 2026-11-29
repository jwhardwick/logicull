import Foundation

/// A key plus modifiers. `modifiers` holds raw CGEventFlags bits (Core doesn't import CoreGraphics).
public struct KeyCombo: Codable, Equatable, Hashable {
    public var keyCode: UInt16
    public var modifiers: UInt64

    public init(keyCode: UInt16, modifiers: UInt64) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    private static let fn: UInt64 = 0x800000, numericPad: UInt64 = 0x200000
    private static let arrows: Set<UInt16> = [123, 124, 125, 126]
    /// F1–F20, Help, Home, End, Page Up, Page Down, Forward Delete (Carbon kVK_* codes).
    private static let fnKeys: Set<UInt16> = [
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90,
        114, 115, 119, 116, 121, 117,
    ]

    /// The flags a real key press carries. Arrows also set fn and numeric-pad, and function and
    /// navigation keys set fn; macOS's own hotkeys ignore synthetic keys without them.
    public var eventFlags: UInt64 {
        if Self.arrows.contains(keyCode) { return modifiers | Self.fn | Self.numericPad }
        return Self.fnKeys.contains(keyCode) ? modifiers | Self.fn : modifiers
    }
}

/// What a button or gesture does.
public enum Action: Codable, Equatable, Hashable {
    /// Leave the button alone: it is not diverted and keeps its built-in behaviour.
    case native
    case nothing
    case missionControl
    case appExpose
    case showDesktop
    case previousSpace
    case nextSpace
    case back
    case forward
    case middleClick
    case shortcut(KeyCombo)
    case openApp(path: String)

    /// The simple choices for a dropdown. Shortcut and Open app are added separately by the UI.
    public static func choices(allowNative: Bool) -> [Action] {
        (allowNative ? [.native] : []) + [
            .nothing, .missionControl, .appExpose, .showDesktop,
            .previousSpace, .nextSpace, .back, .forward, .middleClick,
        ]
    }

    public var title: String {
        switch self {
        case .native: return "Default"
        case .nothing: return "Do nothing"
        case .missionControl: return "Mission Control"
        case .appExpose: return "App Exposé"
        case .showDesktop: return "Show Desktop"
        case .previousSpace: return "Previous Space"
        case .nextSpace: return "Next Space"
        case .back: return "Back"
        case .forward: return "Forward"
        case .middleClick: return "Middle click"
        case .shortcut: return "Keyboard shortcut"
        case .openApp(let path):
            let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
            return "Open \(name)"
        }
    }

    /// Whether running this action posts synthetic events (which macOS gates behind Accessibility).
    public var needsAccessibility: Bool {
        switch self {
        case .previousSpace, .nextSpace, .back, .forward, .middleClick, .shortcut: return true
        default: return false
        }
    }
}

/// The user's full button configuration.
public struct Mapping: Equatable {
    public var thumb: [ThumbGesture: Action]
    /// Non-thumb buttons. A `.thumb` entry here is ignored.
    public var buttons: [MouseButton: Action]
    public var gestureThreshold: Int

    public static let thresholdRange = 20...200

    public static let defaults = Mapping(
        thumb: [.click: .missionControl, .up: .missionControl, .down: .appExpose,
                .left: .previousSpace, .right: .nextSpace],
        buttons: [.back: .native, .forward: .native, .middle: .native, .wheelMode: .native, .hapticPanel: .native],
        gestureThreshold: 60)

    public init(thumb: [ThumbGesture: Action], buttons: [MouseButton: Action], gestureThreshold: Int) {
        self.thumb = thumb
        self.buttons = buttons
        self.gestureThreshold = gestureThreshold
    }

    public func action(for gesture: ThumbGesture) -> Action {
        thumb[gesture] ?? Mapping.defaults.thumb[gesture] ?? .nothing
    }

    public func action(for button: MouseButton) -> Action {
        buttons[button] ?? Mapping.defaults.buttons[button] ?? .native
    }

    /// Whether the button must be diverted to us. The thumb is diverted if any of its five actions
    /// does something; a native click while diverted then does nothing.
    public func needsDivert(_ button: MouseButton) -> Bool {
        if button == .thumb {
            return action(for: .click) != .native
                || ThumbGesture.allCases.contains { $0 != .click && action(for: $0) != .nothing }
        }
        return action(for: button) != .native
    }

    /// Decodes saved settings. Anything unreadable falls back to the default for that entry only.
    public static func load(_ data: Data?) -> Mapping {
        guard let data, let m = try? JSONDecoder().decode(Mapping.self, from: data) else { return .defaults }
        return m
    }

    public func encoded() -> Data {
        (try? JSONEncoder().encode(self)) ?? Data()
    }
}

extension Mapping: Codable {
    private enum CodingKeys: String, CodingKey { case thumb, buttons, gestureThreshold }

    /// Decodes a value, turning failure into nil instead of failing the whole document.
    private struct Lenient<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var m = Mapping.defaults

        let thumb = (try? c.decodeIfPresent([String: Lenient<Action>].self, forKey: .thumb)) ?? nil
        for (key, entry) in thumb ?? [:] {
            if let g = ThumbGesture(rawValue: key), let a = entry.value { m.thumb[g] = a }
        }

        let buttons = (try? c.decodeIfPresent([String: Lenient<Action>].self, forKey: .buttons)) ?? nil
        for (key, entry) in buttons ?? [:] {
            if let b = MouseButton(rawValue: key), b != .thumb, let a = entry.value { m.buttons[b] = a }
        }

        if let t = (try? c.decodeIfPresent(Int.self, forKey: .gestureThreshold)) ?? nil {
            m.gestureThreshold = min(max(t, Mapping.thresholdRange.lowerBound), Mapping.thresholdRange.upperBound)
        }
        self = m
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(Dictionary(uniqueKeysWithValues: thumb.map { ($0.key.rawValue, $0.value) }), forKey: .thumb)
        try c.encode(Dictionary(uniqueKeysWithValues: buttons.map { ($0.key.rawValue, $0.value) }), forKey: .buttons)
        try c.encode(gestureThreshold, forKey: .gestureThreshold)
    }
}
