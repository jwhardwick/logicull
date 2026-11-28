import Foundation
import IOKit.hid
import LogicullCore

/// `HIDPPTransport` over an IOKit HID interface.
final class IOHIDTransport: HIDPPTransport {
    let name: String
    let transport: String
    var onReport: (([UInt8]) -> Void)?

    private let device: IOHIDDevice
    private static let bufferSize = 64
    private let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
    private var closed = false

    init(device: IOHIDDevice) {
        self.device = device
        name = (IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String) ?? "Logitech device"
        transport = (IOHIDDeviceGetProperty(device, kIOHIDTransportKey as CFString) as? String) ?? "Unknown"
        IOHIDDeviceRegisterInputReportCallback(device, buffer, Self.bufferSize, { ctx, _, _, _, _, report, length in
            guard let ctx else { return }
            let me = Unmanaged<IOHIDTransport>.fromOpaque(ctx).takeUnretainedValue()
            me.onReport?(Array(UnsafeBufferPointer(start: report, count: length)))
        }, Unmanaged.passUnretained(self).toOpaque())
    }

    deinit {
        close()
        buffer.deallocate()
    }

    /// IOKit holds our buffer and an unretained pointer to us, so unregister before either goes away.
    func close() {
        guard !closed else { return }
        closed = true
        onReport = nil
        IOHIDDeviceRegisterInputReportCallback(device, buffer, Self.bufferSize, nil,
                                               Unmanaged.passUnretained(self).toOpaque())
    }

    func write(_ bytes: [UInt8]) -> Bool {
        guard !closed else { return false }
        var result = IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(bytes[0]), bytes, bytes.count)
        if result == kIOReturnNotPermitted || result == kIOReturnNotOpen {
            // Seen when a mouse connects while the screen is locked. Reopening succeeds but the write is
            // still refused until unlock, which triggers reapply(). Kept in case the device was never opened.
            let opened = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
            Log.info("\(name): write refused (0x\(String(UInt32(bitPattern: result), radix: 16))), reopen returned 0x\(String(UInt32(bitPattern: opened), radix: 16))")
            if opened == kIOReturnSuccess {
                result = IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(bytes[0]), bytes, bytes.count)
            }
        }
        if result != kIOReturnSuccess {
            Log.info("\(name): write failed (0x\(String(UInt32(bitPattern: result), radix: 16)))")
            return false
        }
        return true
    }
}
