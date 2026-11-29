import Foundation

/// One HID++ interface: either a receiver (devices at index 1–6) or a mouse connected directly
/// over Bluetooth (index 0xFF). Owns a one-at-a-time request queue and, per device index, the
/// discovered feature indices, which buttons can be diverted, and what we last applied.
public final class HIDPPChannel {
    private let wire: HIDPPTransport
    private let schedule: HIDPPSchedule
    private let log: (String) -> Void
    public let name: String
    public let transport: String

    /// `reportsMovement` is false when the mouse can't report movement while the thumb button is held
    /// (the first MX Master). The cursor then moves as usual.
    public var onButton: ((MouseButton, _ pressed: Bool, _ reportsMovement: Bool) -> Void)?
    public var onRawXY: ((Int, Int) -> Void)?
    public var onChange: (() -> Void)?
    public var onPairing: ((PairingEvent) -> Void)?

    public private(set) var mapping: Mapping

    private struct IndexState {
        var reprogIndex: UInt8 = 0
        var wirelessIndex: UInt8?
        var available: Set<MouseButton> = []
        var rawXY = false
        var applied: [MouseButton: Bool] = [:]
        var tracker = ButtonStateTracker()
        var applyRetry = ProbeRetry()
        var applyPending = false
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

    /// Buttons ready to use, across all device indices on this channel.
    public var readyButtons: Set<MouseButton> { ready.values.reduce(into: []) { $0.formUnion($1.available) } }

    /// The mouse's name when it's behind a receiver, otherwise the interface's own name.
    public var displayName: String {
        ready.values.first(where: { !$0.available.isEmpty })?.name ?? name
    }

    private var retries: [UInt8: ProbeRetry] = [:]
    private var retryPending: Set<UInt8> = []
    private var linkUp: Set<UInt8> = []          // receiver slots whose mouse says it's connected
    private var closed = false

    private var pairingActive = false
    private var pairingAttempt = 0
    private var pairedCandidate = false          // something connected while the lock was open

    public init(wire: HIDPPTransport, mapping: Mapping, schedule: @escaping HIDPPSchedule,
                log: @escaping (String) -> Void) {
        self.wire = wire
        self.mapping = mapping
        self.schedule = schedule
        self.log = log
        name = wire.name
        transport = wire.transport
        indices = transport.localizedCaseInsensitiveContains("Bluetooth") ? [0xFF] : Array(1...6)
        wire.onReport = { [weak self] bytes in self?.handle(bytes) }
    }

    deinit { timeoutItem?.cancel() }

    /// The device is gone: stop listening and writing, and drop everything queued.
    public func close() {
        guard !closed else { return }
        closed = true
        wire.close()
        timeoutItem?.cancel()
        timeoutItem = nil
        inFlight = nil
        queue = []
        if pairingActive {
            pairingActive = false
            onPairing?(.failed("The USB receiver was unplugged."))
        }
    }

    // MARK: Public operations

    public var isReceiver: Bool { indices != [0xFF] }

    public func probeAll() {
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
                self?.log("\(self?.name ?? "Receiver"): couldn't read notification flags")
                return
            }
            if flags != Array(reply.params.prefix(3)) {
                self.send(HIDPP.writeRegister(deviceIndex: 0xFF, register: HIDPP.registerNotifications, value: flags)) { reply in
                    let ok = reply.map { !$0.isError } ?? false
                    self.log("\(self.name): connection notifications \(ok ? "enabled" : "could not be enabled")")
                }
            }
            self.send(HIDPP.writeRegister(deviceIndex: 0xFF, register: HIDPP.registerConnectionState,
                                          value: [0x02, 0, 0])) { _ in }
        }
    }

    public func apply(_ mapping: Mapping) {
        self.mapping = mapping
        for idx in ready.keys {
            ready[idx]!.applyRetry.reset()
            applyDiversion(idx)
        }
    }

    /// Set everything up again from scratch (after wake or unlock, or on user request). Buttons that
    /// are already working keep working until the new setup replaces them.
    public func reapply() {
        if isReceiver { enableConnectionNotifications() }
        for idx in indices {
            invalidate(idx)
            probe(idx)
        }
    }

    /// Hand every diverted button back to the mouse. Writes directly, bypassing the queue, because
    /// this runs during quit.
    public func undivertAll() {
        for (idx, st) in ready {
            for b in st.available where st.applied[b] != false {
                write(HIDPP.setCidReporting(deviceIndex: idx, featureIndex: st.reprogIndex, cid: b.cid,
                                            flags: HIDPP.divertFlags(divert: false, rawXY: b == .thumb && st.rawXY)))
            }
        }
    }

    // MARK: Probe

    private func reset(_ idx: UInt8) {
        ready[idx] = nil
        invalidate(idx)
        onChange?()
    }

    /// Drop any setup in progress for this index, so it can start again with fresh retries.
    private func invalidate(_ idx: UInt8) {
        probing.remove(idx)
        generation[idx, default: 0] += 1
        retries[idx] = nil
        retryPending.remove(idx)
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
                // An empty receiver slot answers with an error, which is final. Anything else is worth another go.
                let emptySlot = self.isReceiver && reply != nil && !self.linkUp.contains(idx)
                if !emptySlot { self.retryProbe(idx) }
                if self.isReceiver {
                    let why = reply.map { $0.isError ? "offline or empty (error \($0.params.dropFirst().first ?? 0))" : "no reprogrammable buttons" } ?? "no reply"
                    self.log("\(self.name): slot \(idx): \(why)")
                }
                return
            }
            var st = IndexState()
            st.reprogIndex = fi
            self.send(HIDPP.getControlCount(deviceIndex: idx, featureIndex: fi)) { reply in
                guard !stale() else { return }
                guard let reply, !reply.isError, let count = reply.params.first else {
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
            guard let reply else { return self.retryProbe(idx) }   // no answer: don't guess, start again
            var st = state
            if !reply.isError, let info = CidInfo(params: reply.params),
               let button = MouseButton(cid: info.cid) {
                if info.isDivertable {
                    st.available.insert(button)
                    if button == .thumb { st.rawXY = info.supportsRawXY }
                } else {
                    self.log("\(self.name): \(button.title) (CID \(String(info.cid, radix: 16))) is not divertable")
                }
            }
            self.readCidInfo(idx, state: st, index: index + 1, count: count, stale: stale)
        }
    }

    private func finishProbe(_ idx: UInt8, state: IndexState, stale: @escaping () -> Bool) {
        send(HIDPP.getFeature(deviceIndex: idx, featureID: HIDPP.featureWirelessStatus)) { [weak self] reply in
            guard let self, !stale() else { return }
            guard let reply else { return self.retryProbe(idx) }
            var st = state
            if !reply.isError, let fi = reply.params.first, fi != 0 { st.wirelessIndex = fi }
            guard self.isReceiver else { return self.markReady(idx, st) }
            self.send(HIDPP.readPairedName(deviceIndex: idx)) { reply in
                guard !stale() else { return }
                if let reply, !reply.isError { st.name = HIDPP.parsePairedName(reply.params) }
                guard st.name == nil else { return self.markReady(idx, st) }
                self.send(HIDPP.readBoltPairedName(deviceIndex: idx)) { reply in
                    guard !stale() else { return }
                    if let reply, !reply.isError { st.name = HIDPP.parseBoltPairedName(reply.params) }
                    self.markReady(idx, st)
                }
            }
        }
    }

    private func retryProbe(_ idx: UInt8) {
        probing.remove(idx)
        guard !retryPending.contains(idx) else { return }
        guard let delay = retries[idx, default: ProbeRetry()].nextDelay() else {
            self.log("\(name) [\(String(idx, radix: 16))]: giving up until the next unlock, wake or reconnect")
            return
        }
        self.log("\(name) [\(String(idx, radix: 16))]: setup failed, retrying in \(Int(delay)) s")
        retryPending.insert(idx)
        let gen = generation[idx, default: 0]
        after(delay) { [weak self] in
            guard let self, self.generation[idx, default: 0] == gen else { return }
            self.retryPending.remove(idx)
            self.probe(idx)
        }
    }

    private func markReady(_ idx: UInt8, _ st: IndexState) {
        probing.remove(idx)
        retries[idx] = nil
        ready[idx] = st
        let names = st.available.map(\.rawValue).sorted().joined(separator: ", ")
        self.log("\(st.name ?? name) [\(transport), index \(String(idx, radix: 16))]: reprog feature at \(st.reprogIndex), buttons: \(names)\(st.rawXY ? ", thumb rawXY" : "")")
        applyDiversion(idx)
        onChange?()
    }

    // MARK: Pairing (Unifying receivers)

    public func startPairing(seconds: UInt8 = 60) {
        self.log("\(name): pairing requested (\(seconds) s)")
        pairingActive = true
        pairedCandidate = false
        pairingAttempt += 1
        let attempt = pairingAttempt
        let current = { [weak self] in self.map { $0.pairingActive && $0.pairingAttempt == attempt } ?? false }

        send(HIDPP.openPairingLock(seconds: seconds)) { [weak self] reply in
            guard let self, current(), reply?.isError ?? true else { return }
            self.log("\(self.name): receiver refused to open for pairing")
            self.failPairing("This receiver can't be paired from Logicull (Logi Bolt receivers aren't supported yet).")
        }
        // The receiver normally says when the lock closes. Don't wait forever if it doesn't.
        after(TimeInterval(seconds) + 5) { [weak self] in
            guard let self, current() else { return }
            self.log("\(self.name): pairing got no answer from the receiver")
            self.failPairing("The receiver stopped responding. Unplug it, plug it back in and try again.")
        }
    }

    public func cancelPairing() {
        guard pairingActive else { return }
        self.log("\(name): pairing cancelled by user")
        endPairing()
    }

    private func failPairing(_ message: String) {
        endPairing()
        onPairing?(.failed(message))
    }

    /// Stops an attempt, whether or not the lock has opened yet.
    private func endPairing() {
        pairingActive = false
        queue.removeAll { $0.bytes.starts(with: [HIDPP.reportShort, 0xFF, 0x80, HIDPP.registerPairing, 0x01]) }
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
            let gen = generation[idx, default: 0]
            ready[idx]?.applied[b] = want   // optimistic, so a second apply() doesn't queue duplicates
            send(request) { [weak self] reply in
                guard let self, self.generation[idx, default: 0] == gen else { return }
                if let reply, !reply.isError {
                    self.log("\(self.name): \(b.rawValue) \(want ? "diverted" : "restored")")
                } else {
                    self.log("\(self.name): failed to \(want ? "divert" : "restore") \(b.rawValue)")
                    self.ready[idx]?.applied[b] = nil
                    self.retryDiversion(idx)
                }
            }
        }
    }

    private func retryDiversion(_ idx: UInt8) {
        guard ready[idx]?.applyPending == false, let delay = ready[idx]?.applyRetry.nextDelay() else { return }
        ready[idx]?.applyPending = true
        let gen = generation[idx, default: 0]
        after(delay) { [weak self] in
            guard let self, self.generation[idx, default: 0] == gen else { return }
            self.ready[idx]?.applyPending = false
            self.applyDiversion(idx)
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
            self.log("\(name): pairing \(lock.open ? "open" : "closed (code \(lock.error))")")
            guard pairingActive else { return }   // cancelled, or another program is pairing
            if lock.open {
                onPairing?(.waiting)
            } else {
                // The receiver closes the lock without an error only once it has paired something. A
                // device that was already paired can also connect meanwhile, so wait for this.
                pairingActive = false
                onPairing?(pairedCandidate && lock.error == 0 ? .paired : .closed(error: lock.error))
            }
            return
        }

        if msg.isDeviceConnection {
            let up = (msg.params.first ?? 0) & 0x40 == 0
            self.log("\(name): device \(msg.deviceIndex) \(up ? "connected" : "disconnected")")
            if up {
                pairedCandidate = true
                linkUp.insert(msg.deviceIndex)
                invalidate(msg.deviceIndex)   // keep the buttons we have; it may just be the receiver announcing
                reprobeSoon(msg.deviceIndex)
            } else {
                linkUp.remove(msg.deviceIndex)
                reset(msg.deviceIndex)
            }
            return
        }

        guard msg.softwareID == 0, let st = ready[msg.deviceIndex] else { return }

        if msg.featureIndex == st.reprogIndex {
            switch msg.function {
            case 0:
                let held = HIDPP.parseDivertedButtons(msg.params)
                guard let edges = ready[msg.deviceIndex]?.tracker.update(held: held) else { return }
                for cid in edges.released { if let b = MouseButton(cid: cid) { onButton?(b, false, st.rawXY) } }
                for cid in edges.pressed { if let b = MouseButton(cid: cid) { onButton?(b, true, st.rawXY) } }
            case 1:
                let (dx, dy) = HIDPP.parseRawXY(msg.params)
                onRawXY?(dx, dy)
            default:
                break
            }
        } else if let wi = st.wirelessIndex, msg.featureIndex == wi {
            // Wireless status broadcast: the mouse reconnected and has forgotten our diversion.
            self.log("\(name): wireless status event on index \(String(msg.deviceIndex, radix: 16))")
            reset(msg.deviceIndex)
            reprobeSoon(msg.deviceIndex)
        }
    }

    private func reprobeSoon(_ idx: UInt8) {
        after(0.3) { [weak self] in self?.probe(idx) }
    }

    // MARK: Request queue

    private func send(_ bytes: [UInt8], completion: @escaping (HIDPPMessage?) -> Void) {
        guard !closed else { return }
        queue.append(Pending(bytes: bytes, completion: completion))
        pump()
    }

    private func pump() {
        guard inFlight == nil, !queue.isEmpty else { return }
        let next = queue.removeFirst()
        inFlight = next
        guard write(next.bytes) else {
            // Defer so completions never run re-entrantly inside send().
            after(0) { [weak self] in self?.complete(nil) }
            return
        }
        let item = DispatchWorkItem { [weak self] in self?.complete(nil) }
        timeoutItem = item
        schedule(Self.timeout, item)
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
    private func write(_ bytes: [UInt8]) -> Bool { !closed && wire.write(bytes) }

    private func after(_ delay: TimeInterval, _ body: @escaping () -> Void) {
        schedule(delay, DispatchWorkItem(block: body))
    }
}
