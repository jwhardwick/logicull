import Foundation
@testable import LogicullCore

/// Runs scheduled work in order without waiting for real time.
final class VirtualClock {
    private var now = 0.0
    private var sequence = 0
    private var items: [(at: Double, seq: Int, item: DispatchWorkItem)] = []

    func schedule(_ delay: TimeInterval, _ item: DispatchWorkItem) {
        sequence += 1
        items.append((now + delay, sequence, item))
    }

    func advance(_ seconds: Double) {
        let end = now + seconds
        while let next = items.filter({ $0.at <= end }).min(by: { ($0.at, $0.seq) < ($1.at, $1.seq) }) {
            items.removeAll { $0.seq == next.seq }
            now = next.at
            if !next.item.isCancelled { next.item.perform() }
        }
        now = end
    }
}

/// A Bluetooth MX Master 3, or a Unifying receiver with mice in `online` slots. Byte layouts are from
/// a real MX Master 3's log.
final class FakeHIDPP: HIDPPTransport {
    let name: String
    let transport: String
    var onReport: (([UInt8]) -> Void)?
    var online: Set<UInt8>
    var written: [[UInt8]] = []
    var closed = false
    /// Return true to lose the reply to a request (the write itself lands).
    var loseReply: ([UInt8]) -> Bool = { _ in false }
    /// Return true to make the write itself fail.
    var refuse: ([UInt8]) -> Bool = { _ in false }
    /// Control IDs and their flags bytes (params 4 and 8 of getCidInfo). Set before probing.
    var controls: [(cid: UInt16, flags: UInt8, extra: UInt8)] = FakeHIDPP.master3
    /// Bolt receivers keep device names in a different sub-register.
    var isBolt = false
    let clock: VirtualClock

    init(bluetooth clock: VirtualClock) {
        self.clock = clock; name = "MX Master 3"; transport = "Bluetooth Low Energy"; online = [0xFF]
    }

    init(receiver clock: VirtualClock, online: Set<UInt8> = []) {
        self.clock = clock; name = "USB Receiver"; transport = "USB"; self.online = online
    }

    func close() { closed = true; onReport = nil }

    func write(_ bytes: [UInt8]) -> Bool {
        if refuse(bytes) || closed { return false }
        written.append(bytes)
        guard !loseReply(bytes), let reply = reply(to: bytes) else { return true }
        clock.schedule(0.001, DispatchWorkItem { [weak self] in self?.onReport?(reply) })
        return true
    }

    static let master3: [(cid: UInt16, flags: UInt8, extra: UInt8)] =
        [0xC3, 0x53, 0x56, 0x52, 0xC4].map { ($0, 0x31, 5) }
    /// From Solaar's device dumps: the first MX Master (4041 / B012) reports no raw XY on any control.
    static let master1: [(cid: UInt16, flags: UInt8, extra: UInt8)] =
        [0xC3, 0x53, 0x56, 0x52, 0xC4].map { ($0, 0x31, 0) }
    /// The MX Master 4 adds the Haptic Sense Panel.
    static let master4 = master3 + [(cid: 0x01A0, flags: 0x31, extra: 5)]

    private func long(_ head: [UInt8]) -> [UInt8] { head + [UInt8](repeating: 0, count: max(0, 20 - head.count)) }

    private func reply(to b: [UInt8]) -> [UInt8]? {
        if b[0] == 0x10 {   // receiver register
            switch (b[2], b[3]) {
            case (0x81, _): return [0x10, 0xFF, 0x81, b[3], 0, 0, 0]
            case (0x80, _): return [0x10, 0xFF, 0x80, b[3], 0, 0, 0]
            case (0x83, _) where isBolt:
                guard b[4] >= 0x60, b[5] == 1 else { return [0x10, 0xFF, 0x8F, 0x83, 0xB5, 0x03, 0] }
                return long([0x11, 0xFF, 0x83, 0xB5, b[4], 1, 4, 0x4D, 0x58, 0x20, 0x34])
            case (0x83, _): return long([0x11, 0xFF, 0x83, 0xB5, b[4], 2, 0x4D, 0x58])
            default: return nil
            }
        }
        guard online.contains(b[1]) else { return [0x10, b[1], 0x8F, b[2], b[3], 0x09, 0] }
        let head = [0x11, b[1], b[2], b[3]]
        switch (b[2], b[3] >> 4) {
        case (0, 0): return long(head + [(b[4], b[5]) == (0x1B, 0x04) ? 8 : (b[4], b[5]) == (0x1D, 0x4B) ? 4 : 0])
        case (8, 0): return long(head + [UInt8(controls.count)])
        case (8, 1):
            let c = controls[Int(b[4])]
            return long(head + [UInt8(c.cid >> 8), UInt8(c.cid & 0xFF), 0, 0xA9, c.flags, 0, 3, 7, c.extra])
        case (8, 3): return long(head + [b[4], b[5], b[6]])
        default: return nil
        }
    }

    // Requests as the channel sends them.
    func isCidInfo(_ b: [UInt8], _ index: UInt8) -> Bool { b[0] == 0x11 && b[2] == 8 && b[3] >> 4 == 1 && b[4] == index }
    func isFeature(_ b: [UInt8], _ hi: UInt8, _ lo: UInt8) -> Bool { b[0] == 0x11 && b[2] == 0 && b[4] == hi && b[5] == lo }
    func isReporting(_ b: [UInt8], cid: UInt8) -> Bool { b[0] == 0x11 && b[2] == 8 && b[3] >> 4 == 3 && b[4] == 0 && b[5] == cid }
}

/// Makes a predicate true only the first time it matches.
func once(_ match: @escaping ([UInt8]) -> Bool) -> ([UInt8]) -> Bool {
    var used = false
    return { b in
        guard !used, match(b) else { return false }
        used = true
        return true
    }
}
