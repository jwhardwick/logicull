import AppKit
import IOKit.hid
import LogicullCore

enum Log {
    private static let formatter = ISO8601DateFormatter()

    static func info(_ s: String) {
        FileHandle.standardError.write(Data("[\(formatter.string(from: Date()))] \(s)\n".utf8))
    }
}

struct DeviceStatus: Equatable {
    var name: String?
    var transport: String?
    var readyButtons: Set<MouseButton> = []
    var inputMonitoringGranted = false
}

/// Finds Logitech HID++ interfaces, keeps one `HIDPPChannel` per interface, and forwards button
/// and movement events.
final class DeviceManager {
    var onButton: ((MouseButton, _ pressed: Bool, _ reportsMovement: Bool) -> Void)?
    var onRawXY: ((Int, Int) -> Void)?
    var onStatusChange: (() -> Void)?
    var onPairing: ((PairingEvent) -> Void)?

    var hasReceiver: Bool { channels.values.contains { $0.isReceiver } }

    private(set) var status = DeviceStatus()

    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    private var channels: [ObjectIdentifier: HIDPPChannel] = [:]
    private var mapping = Mapping.defaults
    private var lastPress: [MouseButton: Date] = [:]
    private static let debounce: TimeInterval = 0.15

    func start() {
        if IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) != kIOHIDAccessTypeGranted {
            IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        }

        // Match on any usage pair, not just the primary one: over Bluetooth the MX Master 3 is a
        // single device whose primary usage is "mouse", with the HID++ collection (0xFF43) secondary.
        let matches: [[String: Any]] = [
            [kIOHIDVendorIDKey: 0x046D, kIOHIDDeviceUsagePageKey: 0xFF00],   // Bolt / Unifying receivers
            [kIOHIDVendorIDKey: 0x046D, kIOHIDDeviceUsagePageKey: 0xFF43],   // Bluetooth devices
        ]
        IOHIDManagerSetDeviceMatchingMultiple(manager, matches as CFArray)

        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { ctx, _, _, device in
            Unmanaged<DeviceManager>.fromOpaque(ctx!).takeUnretainedValue().added(device)
        }, ctx)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { ctx, _, _, device in
            Unmanaged<DeviceManager>.fromOpaque(ctx!).takeUnretainedValue().removed(device)
        }, ctx)
        // Common modes, so buttons keep working while a menu, slider or open panel is tracking.
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)

        let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        if result != kIOReturnSuccess {
            Log.info("IOHIDManagerOpen failed: 0x\(String(UInt32(bitPattern: result), radix: 16)). Input Monitoring not granted?")
        }

        // Diversion is dropped while the Mac sleeps.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Log.info("Woke from sleep, re-applying")
            self?.reapply()
        }
        // A mouse that connects while the screen is locked can't be set up until it's unlocked.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main
        ) { [weak self] _ in
            Log.info("Screen unlocked, re-applying")
            self?.reapply()
        }
        refreshStatus()
    }

    func apply(_ mapping: Mapping) {
        self.mapping = mapping
        channels.values.forEach { $0.apply(mapping) }
    }

    func reapply() {
        channels.values.forEach { $0.reapply() }
    }

    func undivertAll() {
        channels.values.forEach { $0.undivertAll() }
    }

    /// Opens the first receiver for pairing. Returns false when no receiver is plugged in.
    @discardableResult
    func startPairing() -> Bool {
        guard let receiver = channels.values.first(where: { $0.isReceiver }) else { return false }
        receiver.startPairing()
        return true
    }

    func cancelPairing() {
        channels.values.filter(\.isReceiver).forEach { $0.cancelPairing() }
    }

    func refreshStatus() {
        var s = DeviceStatus()
        s.inputMonitoringGranted = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
        if let active = channels.values.first(where: { !$0.readyButtons.isEmpty }) {
            s.name = active.displayName
            s.transport = active.transport
            s.readyButtons = active.readyButtons
        }
        guard s != status else { return }
        status = s
        onStatusChange?()
    }

    // MARK: Device callbacks

    private func added(_ device: IOHIDDevice) {
        let channel = HIDPPChannel(
            wire: IOHIDTransport(device: device), mapping: mapping,
            schedule: { delay, item in DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item) },
            log: Log.info)
        channel.onButton = { [weak self] button, pressed, reportsMovement in
            self?.button(button, pressed, reportsMovement)
        }
        channel.onRawXY = { [weak self] dx, dy in self?.onRawXY?(dx, dy) }
        channel.onChange = { [weak self] in self?.refreshStatus() }
        channel.onPairing = { [weak self] event in self?.onPairing?(event) }
        channels[ObjectIdentifier(device)] = channel
        Log.info("Found \(channel.name) (\(channel.transport))")
        channel.probeAll()
    }

    private func removed(_ device: IOHIDDevice) {
        if let ch = channels.removeValue(forKey: ObjectIdentifier(device)) {
            ch.close()
            Log.info("Lost \(ch.name) (\(ch.transport))")
        }
        refreshStatus()
    }

    /// Drops a press that arrives within 150 ms of the previous one for the same button, which
    /// happens when one mouse is reachable through two interfaces.
    private func button(_ button: MouseButton, _ pressed: Bool, _ reportsMovement: Bool) {
        if pressed {
            let now = Date()
            if let last = lastPress[button], now.timeIntervalSince(last) < Self.debounce { return }
            lastPress[button] = now
        }
        onButton?(button, pressed, reportsMovement)
    }
}
