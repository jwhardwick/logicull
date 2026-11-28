import Foundation
import IOKit.hid
import LogicullCore

/// One HID++ interface: either a receiver (devices at index 1–6) or a mouse connected directly
/// over Bluetooth (index 0xFF). Owns a one-at-a-time request queue and, per device index, the
/// discovered feature indices, which buttons can be diverted, and what we last applied.
final class HIDPPChannel {
    let device: IOHIDDevice
    let name: String
    let transport: String

    var onButton: ((MouseButton, _ pressed: Bool) -> Void)?
    var onRawXY: ((Int, Int) -> Void)?
    var onChange: (() -> Void)?
    var onPairing: ((PairingEvent) -> Void)?

    private(set) var mapping: Mapping

    private struct IndexState {
        var reprogIndex: UInt8 = 0
        var wirelessIndex: UInt8?
        var available: Set<MouseButton> = []
        var rawXY = false
        var applied: [MouseButton: Bool] = [:]
        var tracker = ButtonStateTracker()
        var name: String?
    }

    private let indices: [UInt8]
    private var ready: [UInt8: IndexState] = [:]
    private var probing: Set<UInt8> = []
    private var generation: [UInt8: Int] = [:]   // bumps on reset so stale probe callbacks are dropped

    private struct Pending {
        let bytes: [UInt8]
        let completion: (HIDPPMessage?) -> Void
    }
    private var queue: [Pending] = []
    private var inFlight: Pending?
    private var timeoutItem: DispatchWorkItem?
    private static let timeout: TimeInterval = 0.5

    private let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)

    /// Buttons ready to use, across all device indices on this channel.
    var readyButtons: Set<MouseButton> { ready.values.reduce(into: []) { $0.formUnion($1.available) } }

    /// The mouse's name when it's behind a receiver, otherwise the interface's own name.
    var displayName: String {
        ready.values.first(where: { !$0.available.isEmpty })?.name ?? name
    }

    private var pairingOpen = false
    private var retry = ProbeRetry()
    private var retryPending = false

    init(device: IOHIDDevice, mapping: Mapping) {
        self.device = device
        self.mapping = mapping
        name = (IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String) ?? "Logitech device"
        transport = (IOHIDDeviceGetProperty(device, kIOHIDTransportKey as CFString) as? String) ?? "Unknown"
        indices = transport.localizedCaseInsensitiveContains("Bluetooth") ? [0xFF] : Array(1...6)

        IOHIDDeviceRegisterInputReportCallback(device, buffer, 64, { ctx, _, _, _, _, report, length in
            guard let ctx else { return }
            let channel = Unmanaged<HIDPPChannel>.fromOpaque(ctx).takeUnretainedValue()
            channel.handle(Array(UnsafeBufferPointer(start: report, count: length)))
        }, Unmanaged.passUnretained(self).toOpaque())
    }

    deinit {
        timeoutItem?.cancel()
        buffer.deallocate()
    }

    // MARK: Public operations

    var isReceiver: Bool { indices != [0xFF] }

    func probeAll() {
        if isReceiver { enableConnectionNotifications() }
        for idx in indices { probe(idx) }
    }

    /// Receivers don't report a mouse connecting unless wireless notifications are on, and only
    /// Logitech's own software normally turns them on. Turn them on, then ask the receiver to
    /// announce whatever is connected right now.
    private func enableConnectionNotifications() {
        send(HIDPP.readRegister(deviceIndex: 0xFF, register: HIDPP.registerNotifications)) { [weak self] reply in
            guard let self, let reply, !reply.isError,
                  let flags = HIDPP.withWirelessNotifications(reply.params) else {
                Log.info("\(self?.name ?? "Receiver"): couldn't read notification flags")
                return
            }
            if flags != Array(reply.params.prefix(3)) {
                self.send(HIDPP.writeRegister(deviceIndex: 0xFF, register: HIDPP.registerNotifications, value: flags)) { reply in
                    let ok = reply.map { !$0.isError } ?? false
                    Log.info("\(self.name): connection notifications \(ok ? "enabled" : "could not be enabled")")
                }
            }
            self.send(HIDPP.writeRegister(deviceIndex: 0xFF, register: HIDPP.registerConnectionState,
                                          value: [0x02, 0, 0])) { _ in }
        }
    }

    func apply(_ mapping: Mapping) {
        self.mapping = mapping
        for idx in ready.keys { applyDiversion(idx) }
    }

    /// Forget what we think is applied and re-send everything (after wake or unlock, or on user request).
    func reapply() {
        retry.reset()
        for idx in indices {
            if ready[idx] != nil {
                ready[idx]!.applied = [:]
                applyDiversion(idx)
            } else {
                probe(idx)
            }
        }
    }

    /// Hand every diverted button back to the mouse. Writes directly, bypassing the queue, because
    /// this runs during quit.
    func undivertAll() {
        for (idx, st) in ready {
            for b in st.available where st.applied[b] == true {
                write(HIDPP.setCidReporting(deviceIndex: idx, featureIndex: st.reprogIndex, cid: b.cid,
                                            flags: HIDPP.divertFlags(divert: false, rawXY: b == .thumb && st.rawXY)))
            }
        }
    }

    // MARK: Probe

    private func reset(_ idx: UInt8) {
        ready[idx] = nil
        probing.remove(idx)
        generation[idx, default: 0] += 1
        onChange?()
    }

    private func probe(_ idx: UInt8) {
        guard !probing.contains(idx) else { return }
        probing.insert(idx)
        let gen = generation[idx, default: 0]
        let stale = { [weak self] in self?.generation[idx, default: 0] != gen }

        send(HIDPP.getFeature(deviceIndex: idx, featureID: HIDPP.featureReprogV4)) { [weak self] reply in
            guard let self, !stale() else { return }
            guard let reply, !reply.isError, let fi = reply.params.first, fi != 0 else {
                self.probing.remove(idx)
                // An empty receiver slot answers with an error; a Bluetooth mouse that fails needs another go.
                if !self.isReceiver { self.retryProbe(idx) }
                if self.isReceiver {
                    let why = reply.map { $0.isError ? "offline or empty (error \($0.params.dropFirst().first ?? 0))" : "no reprogrammable buttons" } ?? "no reply"
                    Log.info("\(self.name): slot \(idx): \(why)")
                }
                return
            }
            var st = IndexState()
            st.reprogIndex = fi
            self.send(HIDPP.getControlCount(deviceIndex: idx, featureIndex: fi)) { reply in
                guard !stale() else { return }
                guard let reply, !reply.isError, let count = reply.params.first else {
                    self.probing.remove(idx)
                    self.retryProbe(idx)
                    return
                }
                self.readCidInfo(idx, state: st, index: 0, count: count, stale: stale)
            }
        }
    }

    private func readCidInfo(_ idx: UInt8, state: IndexState, index: UInt8, count: UInt8, stale: @escaping () -> Bool) {
        guard index < count else {
            finishProbe(idx, state: state, stale: stale)
            return
        }
        send(HIDPP.getCidInfo(deviceIndex: idx, featureIndex: state.reprogIndex, index: index)) { [weak self] reply in
            guard let self, !stale() else { return }
            var st = state
            if let reply, !reply.isError, let info = CidInfo(params: reply.params),
               let button = MouseButton(cid: info.cid) {
                if info.isDivertable {
                    st.available.insert(button)
                    if button == .thumb { st.rawXY = info.supportsRawXY }
                } else {
                    Log.info("\(self.name): \(button.title) (CID \(String(info.cid, radix: 16))) is not divertable")
                }
            }
            self.readCidInfo(idx, state: st, index: index + 1, count: count, stale: stale)
        }
    }

    private func finishProbe(_ idx: UInt8, state: IndexState, stale: @escaping () -> Bool) {
        send(HIDPP.getFeature(deviceIndex: idx, featureID: HIDPP.featureWirelessStatus)) { [weak self] reply in
            guard let self, !stale() else { return }
            var st = state
            if let reply, !reply.isError, let fi = reply.params.first, fi != 0 { st.wirelessIndex = fi }
            guard self.isReceiver else { return self.markReady(idx, st) }
            self.send(HIDPP.readPairedName(deviceIndex: idx)) { reply in
                guard !stale() else { return }
                if let reply, !reply.isError { st.name = HIDPP.parsePairedName(reply.params) }
                self.markReady(idx, st)
            }
        }
    }

    private func retryProbe(_ idx: UInt8) {
        guard !retryPending else { return }
        guard let delay = retry.nextDelay() else {
            Log.info("\(name): giving up until the next unlock, wake or reconnect")
            return
        }
        Log.info("\(name): setup failed, retrying in \(Int(delay)) s")
        retryPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.retryPending = false
            if self.ready[idx] == nil { self.probe(idx) }
        }
    }

    private func markReady(_ idx: UInt8, _ st: IndexState) {
        probing.remove(idx)
        retry.reset()
        ready[idx] = st
        let names = st.available.map(\.rawValue).sorted().joined(separator: ", ")
        Log.info("\(st.name ?? name) [\(transport), index \(String(idx, radix: 16))]: reprog feature at \(st.reprogIndex), buttons: \(names)\(st.rawXY ? ", thumb rawXY" : "")")
        applyDiversion(idx)
        onChange?()
    }

    // MARK: Pairing (Unifying receivers)

    func startPairing(seconds: UInt8 = 60) {
        Log.info("\(name): pairing requested (\(seconds) s)")
        send(HIDPP.openPairingLock(seconds: seconds)) { [weak self] reply in
            guard let self else { return }
            if reply?.isError ?? true {
                Log.info("\(self.name): receiver refused to open for pairing")
                self.onPairing?(.failed("This receiver can't be paired from Logicull (Logi Bolt receivers aren't supported yet)."))
            }
        }
    }

    func cancelPairing() {
        Log.info("\(name): pairing cancelled by user")
        guard pairingOpen else { return }
        send(HIDPP.closePairingLock()) { _ in }
    }

    // MARK: Diversion

    private func applyDiversion(_ idx: UInt8) {
        guard let st = ready[idx] else { return }
        for b in MouseButton.allCases where st.available.contains(b) {
            let want = mapping.needsDivert(b)
            guard st.applied[b] != want else { continue }
            let rawXY = b == .thumb && st.rawXY
            let request = HIDPP.setCidReporting(deviceIndex: idx, featureIndex: st.reprogIndex, cid: b.cid,
                                                flags: HIDPP.divertFlags(divert: want, rawXY: rawXY))
            ready[idx]?.applied[b] = want   // optimistic, so a second apply() doesn't queue duplicates
            send(request) { [weak self] reply in
                guard let self else { return }
                if let reply, !reply.isError {
                    Log.info("\(self.name): \(b.rawValue) \(want ? "diverted" : "restored")")
                } else {
                    Log.info("\(self.name): failed to \(want ? "divert" : "restore") \(b.rawValue)")
                    self.ready[idx]?.applied[b] = nil
                }
            }
        }
    }

    // MARK: Input

    private func handle(_ bytes: [UInt8]) {
        guard let msg = HIDPPMessage(bytes: bytes) else { return }   // ordinary mouse reports land here too

        if let pending = inFlight, msg.isReply(to: pending.bytes) {
            complete(msg)
            return
        }

        if let lock = msg.pairingLockStatus {
            pairingOpen = lock.open
            Log.info("\(name): pairing \(lock.open ? "open" : "closed (code \(lock.error))")")
            onPairing?(lock.open ? .waiting : .closed(error: lock.error))
            return
        }

        if msg.isDeviceConnection {
            let linkUp = (msg.params.first ?? 0) & 0x40 == 0
            if linkUp && pairingOpen { onPairing?(.paired) }
            Log.info("\(name): device \(msg.deviceIndex) \(linkUp ? "connected" : "disconnected")")
            reset(msg.deviceIndex)
            if linkUp { reprobeSoon(msg.deviceIndex) }
            return
        }

        guard msg.softwareID == 0, let st = ready[msg.deviceIndex] else { return }

        if msg.featureIndex == st.reprogIndex {
            switch msg.function {
            case 0:
                let held = HIDPP.parseDivertedButtons(msg.params)
                guard let edges = ready[msg.deviceIndex]?.tracker.update(held: held) else { return }
                for cid in edges.released { if let b = MouseButton(cid: cid) { onButton?(b, false) } }
                for cid in edges.pressed { if let b = MouseButton(cid: cid) { onButton?(b, true) } }
            case 1:
                let (dx, dy) = HIDPP.parseRawXY(msg.params)
                onRawXY?(dx, dy)
            default:
                break
            }
        } else if let wi = st.wirelessIndex, msg.featureIndex == wi {
            // Wireless status broadcast: the mouse reconnected and has forgotten our diversion.
            Log.info("\(name): wireless status event on index \(String(msg.deviceIndex, radix: 16))")
            reset(msg.deviceIndex)
            reprobeSoon(msg.deviceIndex)
        }
    }

    private func reprobeSoon(_ idx: UInt8) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.probe(idx) }
    }

    // MARK: Request queue

    private func send(_ bytes: [UInt8], completion: @escaping (HIDPPMessage?) -> Void) {
        queue.append(Pending(bytes: bytes, completion: completion))
        pump()
    }

    private func pump() {
        guard inFlight == nil, !queue.isEmpty else { return }
        let next = queue.removeFirst()
        inFlight = next
        guard write(next.bytes) else {
            // Defer so completions never run re-entrantly inside send().
            DispatchQueue.main.async { [weak self] in self?.complete(nil) }
            return
        }
        let item = DispatchWorkItem { [weak self] in self?.complete(nil) }
        timeoutItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.timeout, execute: item)
    }

    private func complete(_ reply: HIDPPMessage?) {
        guard let pending = inFlight else { return }
        timeoutItem?.cancel()
        timeoutItem = nil
        inFlight = nil
        pending.completion(reply)
        pump()
    }

    @discardableResult
    private func write(_ bytes: [UInt8]) -> Bool {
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

