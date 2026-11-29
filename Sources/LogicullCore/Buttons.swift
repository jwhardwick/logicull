/// The MX Master controls Logicull can remap, keyed by their HID++ control ID (CID).
public enum MouseButton: String, CaseIterable, Codable {
    case thumb, back, forward, middle, wheelMode, hapticPanel

    public var cid: UInt16 {
        switch self {
        case .thumb: return 0x00C3
        case .back: return 0x0053
        case .forward: return 0x0056
        case .middle: return 0x0052
        case .wheelMode: return 0x00C4
        case .hapticPanel: return 0x01A0   // MX Master 4
        }
    }

    public init?(cid: UInt16) {
        guard let b = MouseButton.allCases.first(where: { $0.cid == cid }) else { return nil }
        self = b
    }

    public var title: String {
        switch self {
        case .thumb: return "Thumb button"
        case .back: return "Back"
        case .forward: return "Forward"
        case .middle: return "Middle click"
        case .wheelMode: return "Wheel mode button"
        case .hapticPanel: return "Haptic Sense Panel"
        }
    }
}

/// What the thumb button did: a plain click, or a hold-and-swipe in one direction.
public enum ThumbGesture: String, CaseIterable, Codable {
    case click, up, down, left, right

    public var title: String {
        switch self {
        case .click: return "Click"
        case .up: return "Swipe up"
        case .down: return "Swipe down"
        case .left: return "Swipe left"
        case .right: return "Swipe right"
        }
    }
}

/// Turns the "currently held" snapshots of divertedButtonsEvent into press/release edges.
public struct ButtonStateTracker {
    private var held = Set<UInt16>()

    public init() {}

    public mutating func update(held now: Set<UInt16>) -> (pressed: Set<UInt16>, released: Set<UInt16>) {
        defer { held = now }
        return (now.subtracting(held), held.subtracting(now))
    }
}
