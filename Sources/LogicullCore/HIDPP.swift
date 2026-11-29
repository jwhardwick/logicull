// HID++ 2.0 packet encoding and decoding.
//
// Every request we send is a "long" report: 20 bytes, report ID 0x11.
//   byte 0  report ID (0x10 short / 0x11 long)
//   byte 1  device index (0xFF for a directly connected device, 1–6 behind a receiver)
//   byte 2  feature index (0 = root feature)
//   byte 3  function << 4 | software ID
//   byte 4… parameters
// Replies echo bytes 1–3. Events from the device use software ID 0.

public enum HIDPP {
    public static let reportShort: UInt8 = 0x10
    public static let reportLong: UInt8 = 0x11
    public static let longLength = 20
    public static let softwareID: UInt8 = 0x0A

    public static let featureReprogV4: UInt16 = 0x1B04
    public static let featureWirelessStatus: UInt16 = 0x1D4B

    /// Builds a 20-byte long request.
    public static func request(deviceIndex: UInt8, featureIndex: UInt8, function: UInt8,
                               params: [UInt8] = []) -> [UInt8] {
        var r = [UInt8](repeating: 0, count: longLength)
        r[0] = reportLong
        r[1] = deviceIndex
        r[2] = featureIndex
        r[3] = (function & 0x0F) << 4 | softwareID
        for (i, b) in params.prefix(longLength - 4).enumerated() { r[4 + i] = b }
        return r
    }

    /// Root feature, function 0: getFeature(featureID) → feature index in params[0].
    public static func getFeature(deviceIndex: UInt8, featureID: UInt16) -> [UInt8] {
        request(deviceIndex: deviceIndex, featureIndex: 0x00, function: 0,
                params: [UInt8(featureID >> 8), UInt8(featureID & 0xFF)])
    }

    /// REPROG_CONTROLS_V4 function 0: getCount → number of controls in params[0].
    public static func getControlCount(deviceIndex: UInt8, featureIndex: UInt8) -> [UInt8] {
        request(deviceIndex: deviceIndex, featureIndex: featureIndex, function: 0)
    }

    /// REPROG_CONTROLS_V4 function 1: getCidInfo(index).
    public static func getCidInfo(deviceIndex: UInt8, featureIndex: UInt8, index: UInt8) -> [UInt8] {
        request(deviceIndex: deviceIndex, featureIndex: featureIndex, function: 1, params: [index])
    }

    /// REPROG_CONTROLS_V4 function 3: setCidReporting(cid, flags, remap = 0).
    public static func setCidReporting(deviceIndex: UInt8, featureIndex: UInt8, cid: UInt16,
                                       flags: UInt8) -> [UInt8] {
        request(deviceIndex: deviceIndex, featureIndex: featureIndex, function: 3,
                params: [UInt8(cid >> 8), UInt8(cid & 0xFF), flags, 0x00, 0x00])
    }

    // MARK: Receiver registers (HID++ 1.0, short reports)

    /// Register 0x00: notification flags. Register 0x02: connection state (writing 0x02 makes the
    /// receiver announce every connected device with a 0x41 notification).
    public static let registerNotifications: UInt8 = 0x00
    public static let registerConnectionState: UInt8 = 0x02

    public static func readRegister(deviceIndex: UInt8, register: UInt8) -> [UInt8] {
        [reportShort, deviceIndex, 0x81, register, 0, 0, 0]
    }

    public static func writeRegister(deviceIndex: UInt8, register: UInt8, value: [UInt8]) -> [UInt8] {
        let v = Array((value + [0, 0, 0]).prefix(3))
        return [reportShort, deviceIndex, 0x80, register] + v
    }

    /// The notification flags with "wireless notifications" (0x000100) turned on, others kept.
    /// Receivers ship with it off, and without it they never report a mouse connecting.
    public static func withWirelessNotifications(_ current: [UInt8]) -> [UInt8]? {
        guard current.count >= 3 else { return nil }
        return [current[0], current[1] | 0x01, current[2]]
    }

    /// Register 0xB2 (Unifying pairing): 0x01 opens the lock so a device in pairing mode can pair,
    /// 0x02 closes it. The receiver answers with 0x4A lock-status notifications, and a new device
    /// shows up as a 0x41 connection notification.
    public static let registerPairing: UInt8 = 0xB2

    public static func openPairingLock(seconds: UInt8) -> [UInt8] {
        writeRegister(deviceIndex: 0xFF, register: registerPairing, value: [0x01, 0x00, seconds])
    }

    public static func closePairingLock() -> [UInt8] {
        writeRegister(deviceIndex: 0xFF, register: registerPairing, value: [0x02, 0x00, 0x00])
    }

    /// Long register 0xB5, sub-register 0x40 + (slot − 1): the paired device's name.
    public static func readPairedName(deviceIndex: UInt8) -> [UInt8] {
        [reportShort, 0xFF, 0x83, 0xB5, 0x40 &+ (deviceIndex &- 1), 0, 0]
    }

    /// Reply params: [sub-register, length, name bytes…].
    public static func parsePairedName(_ params: [UInt8]) -> String? {
        guard params.count >= 2 else { return nil }
        let length = Int(params[1])
        guard length > 0, params.count >= 2 + length else { return nil }
        return String(decoding: params[2..<(2 + length)], as: UTF8.self)
    }

    /// Bolt receivers keep the name in sub-register 0x60 + slot.
    public static func readBoltPairedName(deviceIndex: UInt8) -> [UInt8] {
        [reportShort, 0xFF, 0x83, 0xB5, 0x60 &+ deviceIndex, 0x01, 0]
    }

    /// Reply params: [sub-register, part number, length, name bytes…]. Only the first part is read.
    public static func parseBoltPairedName(_ params: [UInt8]) -> String? {
        guard params.count >= 3 else { return nil }
        let name = params[3...].prefix(Int(params[2]))
        return name.isEmpty ? nil : String(decoding: name, as: UTF8.self)
    }

    /// setCidReporting flags: bit0 divert, bit1 divert-valid, bit4 rawXY, bit5 rawXY-valid.
    /// Persist bits (2, 3) are never set, so the mouse reverts on its own after a power cycle.
    public static func divertFlags(divert: Bool, rawXY: Bool) -> UInt8 {
        var f: UInt8 = 0x02
        if divert { f |= 0x01 }
        if rawXY { f |= 0x20 | (divert ? 0x10 : 0) }
        return f
    }

    /// Event 0 (divertedButtonsEvent): up to four big-endian CIDs currently held.
    public static func parseDivertedButtons(_ params: [UInt8]) -> Set<UInt16> {
        var held = Set<UInt16>()
        var i = 0
        while i + 1 < min(params.count, 8) {
            let cid = UInt16(params[i]) << 8 | UInt16(params[i + 1])
            if cid != 0 { held.insert(cid) }
            i += 2
        }
        return held
    }

    /// Event 1 (divertedRawMouseXYEvent): signed big-endian int16 dx, dy.
    public static func parseRawXY(_ params: [UInt8]) -> (dx: Int, dy: Int) {
        guard params.count >= 4 else { return (0, 0) }
        let dx = Int16(bitPattern: UInt16(params[0]) << 8 | UInt16(params[1]))
        let dy = Int16(bitPattern: UInt16(params[2]) << 8 | UInt16(params[3]))
        return (Int(dx), Int(dy))
    }
}

public struct HIDPPMessage: Equatable {
    public let reportID: UInt8
    public let deviceIndex: UInt8
    public let featureIndex: UInt8
    public let function: UInt8
    public let softwareID: UInt8
    public let params: [UInt8]

    public init?(bytes: [UInt8]) {
        guard bytes.count >= 4, bytes[0] == HIDPP.reportShort || bytes[0] == HIDPP.reportLong else {
            return nil
        }
        reportID = bytes[0]
        deviceIndex = bytes[1]
        featureIndex = bytes[2]
        function = bytes[3] >> 4
        softwareID = bytes[3] & 0x0F
        params = Array(bytes[4...])
    }

    /// HID++ 2.0 error (feature index 0xFF) or HID++ 1.0 error (sub-ID 0x8F).
    /// Both carry the original feature index in byte 3 and the original fn|swid in byte 4.
    public var isError: Bool { featureIndex == 0xFF || featureIndex == 0x8F }

    /// Receiver notification (HID++ 1.0 sub-ID 0x41): a paired device connected or disconnected.
    public var isDeviceConnection: Bool { reportID == HIDPP.reportShort && featureIndex == 0x41 }

    /// Receiver notification 0x4A: pairing lock opened or closed. `error` is 0 for none,
    /// 1 timeout, 2 unsupported device, 3 too many devices, 6 connection sequence timeout.
    public var pairingLockStatus: (open: Bool, error: UInt8)? {
        guard reportID == HIDPP.reportShort, featureIndex == 0x4A else { return nil }
        let err = params.first ?? 0
        let byte3 = function << 4 | softwareID   // for HID++ 1.0 notifications byte 3 is a plain flags byte
        return (byte3 & 0x01 != 0, err)
    }

    /// True when this message answers `request` (successfully or with an error).
    public func isReply(to request: [UInt8]) -> Bool {
        guard request.count >= 4, deviceIndex == request[1] else { return false }
        if isError {
            guard params.count >= 1 else { return false }
            let originalFeature = function << 4 | softwareID   // byte 3
            return originalFeature == request[2] && params[0] == request[3]
        }
        return featureIndex == request[2] && (function << 4 | softwareID) == request[3]
    }
}

/// One entry from REPROG_CONTROLS_V4 getCidInfo.
public struct CidInfo: Equatable {
    public let cid: UInt16
    public let isDivertable: Bool
    public let supportsRawXY: Bool

    public init?(params: [UInt8]) {
        guard params.count >= 9 else { return nil }
        cid = UInt16(params[0]) << 8 | UInt16(params[1])
        isDivertable = params[4] & 0x20 != 0
        supportsRawXY = params[8] & 0x01 != 0
    }
}
