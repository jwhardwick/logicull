import Combine
import Foundation
import LogicullCore

/// The user's mapping, persisted in UserDefaults. Every change is saved and reported.
final class MappingStore: ObservableObject {
    private static let key = "mapping.v1"
    private let defaults: UserDefaults

    var onChange: ((Mapping) -> Void)?

    @Published var mapping: Mapping {
        didSet {
            guard mapping != oldValue else { return }
            defaults.set(mapping.encoded(), forKey: Self.key)
            onChange?(mapping)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        mapping = Mapping.load(defaults.data(forKey: Self.key))
    }

    /// True when some configured action needs the Accessibility permission.
    var usesAccessibility: Bool {
        ThumbGesture.allCases.contains { mapping.action(for: $0).needsAccessibility }
            || MouseButton.allCases.contains { $0 != .thumb && mapping.action(for: $0).needsAccessibility }
    }
}

/// Live device and permission state shown in the settings window.
final class StatusModel: ObservableObject {
    @Published var device = DeviceStatus()
    @Published var accessibilityGranted = false
}
