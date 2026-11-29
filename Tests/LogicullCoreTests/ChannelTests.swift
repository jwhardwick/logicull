import XCTest
@testable import LogicullCore

final class ChannelTests: XCTestCase {
    private let clock = VirtualClock()
    private let master3Buttons: Set<MouseButton> = [.thumb, .back, .forward, .middle, .wheelMode]
    private var events: [PairingEvent] = []

    private func channel(_ wire: FakeHIDPP) -> HIDPPChannel {
        let c = HIDPPChannel(wire: wire, mapping: .defaults, schedule: clock.schedule, log: { _ in })
        c.onPairing = { [weak self] in self?.events.append($0) }
        return c
    }

    private let lockOpen: [UInt8] = [0x10, 0xFF, 0x4A, 0x01, 0, 0, 0]
    private func lockClosed(_ code: UInt8) -> [UInt8] { [0x10, 0xFF, 0x4A, 0x00, code, 0, 0] }
    private func linkUp(_ slot: UInt8) -> [UInt8] { [0x10, slot, 0x41, 0x04, 0xA2, 0x82, 0x40] }
    private func isOpenLock(_ b: [UInt8]) -> Bool { b == HIDPP.openPairingLock(seconds: 60) }

    // MARK: Setup

    func testHappyPathFindsAllButtonsAndDivertsThumb() {
        let wire = FakeHIDPP(bluetooth: clock), c = channel(wire)
        c.probeAll(); clock.advance(1)
        XCTAssertEqual(c.readyButtons, master3Buttons)
        XCTAssertTrue(wire.written.contains { wire.isReporting($0, cid: 0xC3) && $0[6] == 0x33 })
    }

    func testTimeoutReadingOneControlRetriesInsteadOfLosingIt() {
        let wire = FakeHIDPP(bluetooth: clock), c = channel(wire)
        wire.loseReply = once { wire.isCidInfo($0, 0) }   // the thumb
        c.probeAll(); clock.advance(10)
        XCTAssertEqual(c.readyButtons, master3Buttons)
    }

    func testWritesFailingMidProbeDoNotLeaveAPartialMouse() {
        let wire = FakeHIDPP(bluetooth: clock), c = channel(wire)
        wire.refuse = { wire.isCidInfo($0, 0) || wire.isCidInfo($0, 1) }
        c.probeAll(); clock.advance(0.9)
        XCTAssertEqual(c.readyButtons, [])
    }

    func testTimeoutFindingWirelessStatusStillGetsReconnectEvents() {
        let wire = FakeHIDPP(bluetooth: clock), c = channel(wire)
        wire.loseReply = once { wire.isFeature($0, 0x1D, 0x4B) }
        c.probeAll(); clock.advance(10)
        wire.written = []
        wire.onReport?([0x11, 0xFF, 4, 0x00, 1, 1, 1] + [UInt8](repeating: 0, count: 13))
        clock.advance(1)
        XCTAssertTrue(wire.written.contains { wire.isReporting($0, cid: 0xC3) && $0[6] == 0x33 })
    }

    func testReapplyProbesAgainAndKeepsButtonsMeanwhile() {
        let wire = FakeHIDPP(bluetooth: clock), c = channel(wire)
        c.probeAll(); clock.advance(1)
        wire.written = []
        c.reapply()
        XCTAssertEqual(c.readyButtons, master3Buttons)
        clock.advance(1)
        XCTAssertTrue(wire.written.contains { wire.isFeature($0, 0x1B, 0x04) })
        XCTAssertTrue(wire.written.contains { wire.isReporting($0, cid: 0xC3) && $0[6] == 0x33 })
    }

    func testLockedScreenThenUnlock() {
        let wire = FakeHIDPP(bluetooth: clock), c = channel(wire)
        wire.refuse = { _ in true }
        c.probeAll(); clock.advance(600)
        XCTAssertEqual(c.readyButtons, [])
        wire.refuse = { _ in false }
        c.reapply(); clock.advance(1)
        XCTAssertEqual(c.readyButtons, master3Buttons)
    }

    // MARK: Other models

    private func event(_ function: UInt8, _ params: [UInt8]) -> [UInt8] {
        let e = [0x11, 0xFF, 8, function << 4] + params
        return e + [UInt8](repeating: 0, count: 20 - e.count)
    }

    func testMaster3ThumbReportsMovement() {
        let wire = FakeHIDPP(bluetooth: clock), c = channel(wire)
        var presses: [Bool] = []
        c.onButton = { _, _, reportsMovement in presses.append(reportsMovement) }
        c.probeAll(); clock.advance(1)
        wire.onReport?(event(0, [0x00, 0xC3]))
        XCTAssertEqual(presses, [true])
    }

    func testFirstMasterDivertsThumbWithoutRawXYAndSaysSo() {
        let wire = FakeHIDPP(bluetooth: clock), c = channel(wire)
        wire.controls = FakeHIDPP.master1
        var presses: [Bool] = []
        c.onButton = { _, _, reportsMovement in presses.append(reportsMovement) }
        c.probeAll(); clock.advance(1)
        XCTAssertEqual(c.readyButtons, master3Buttons)
        XCTAssertTrue(wire.written.contains { wire.isReporting($0, cid: 0xC3) && $0[6] == 0x03 })
        wire.onReport?(event(0, [0x00, 0xC3]))
        XCTAssertEqual(presses, [false])
    }

    func testMaster4HapticPanelIsFoundAndRemappable() {
        let wire = FakeHIDPP(bluetooth: clock), c = channel(wire)
        wire.controls = FakeHIDPP.master4
        var pressed: [MouseButton] = []
        c.onButton = { button, down, _ in if down { pressed.append(button) } }
        c.probeAll(); clock.advance(1)
        XCTAssertEqual(c.readyButtons, master3Buttons.union([.hapticPanel]))
        XCTAssertTrue(wire.written.contains { $0[2] == 8 && $0[3] >> 4 == 3 && $0[4] == 0x01 && $0[5] == 0xA0 && $0[6] == 0x02 })

        var m = Mapping.defaults
        m.buttons[.hapticPanel] = .showDesktop
        wire.written = []
        c.apply(m); clock.advance(1)
        XCTAssertTrue(wire.written.contains { $0[2] == 8 && $0[3] >> 4 == 3 && $0[4] == 0x01 && $0[5] == 0xA0 && $0[6] == 0x03 })
        wire.onReport?(event(0, [0x01, 0xA0]))
        XCTAssertEqual(pressed, [.hapticPanel])
    }

    func testBoltReceiverMouseName() {
        let wire = FakeHIDPP(receiver: clock, online: [2]), c = channel(wire)
        wire.isBolt = true
        c.probeAll(); clock.advance(2)
        XCTAssertEqual(c.displayName, "MX 4")
    }

    // MARK: Diversion

    func testLostDivertReplyIsRetried() {
        let wire = FakeHIDPP(bluetooth: clock), c = channel(wire)
        wire.loseReply = once { wire.isReporting($0, cid: 0xC3) }
        c.probeAll(); clock.advance(10)
        XCTAssertEqual(wire.written.filter { wire.isReporting($0, cid: 0xC3) && $0[6] == 0x33 }.count, 2)
    }

    func testRetriesStopEventually() {
        let wire = FakeHIDPP(bluetooth: clock), c = channel(wire)
        wire.loseReply = { wire.isReporting($0, cid: 0xC3) }
        c.probeAll(); clock.advance(600)
        XCTAssertEqual(wire.written.filter { wire.isReporting($0, cid: 0xC3) }.count, 4)
    }

    func testQuitRestoresAButtonWhoseDivertReplyWasLost() {
        let wire = FakeHIDPP(bluetooth: clock), c = channel(wire)
        wire.loseReply = { wire.isReporting($0, cid: 0xC3) }
        c.probeAll(); clock.advance(600)
        wire.written = []
        c.undivertAll()
        XCTAssertTrue(wire.written.contains { wire.isReporting($0, cid: 0xC3) && $0[6] == 0x22 })
    }

    // MARK: Receiver

    func testEmptySlotsAreNotRetried() {
        let wire = FakeHIDPP(receiver: clock), c = channel(wire)
        c.probeAll(); clock.advance(600)
        XCTAssertEqual(wire.written.filter { wire.isFeature($0, 0x1B, 0x04) }.count, 6)
    }

    func testReceiverSlotWithNoReplyIsRetried() {
        let wire = FakeHIDPP(receiver: clock, online: [1]), c = channel(wire)
        wire.loseReply = once { wire.isFeature($0, 0x1B, 0x04) && $0[1] == 1 }
        c.probeAll(); clock.advance(10)
        XCTAssertEqual(c.readyButtons, master3Buttons)
    }

    func testEverySlotGetsItsOwnRetry() {
        let wire = FakeHIDPP(receiver: clock, online: [2]), c = channel(wire)
        var lost = Set<UInt8>()
        wire.loseReply = { wire.isFeature($0, 0x1B, 0x04) && lost.insert($0[1]).inserted }
        c.probeAll(); clock.advance(30)
        XCTAssertEqual(c.readyButtons, master3Buttons)
    }

    func testMouseNotReadyRightAfterLinkUpIsRetried() {
        let wire = FakeHIDPP(receiver: clock), c = channel(wire)
        c.probeAll(); clock.advance(1)
        wire.onReport?(linkUp(1)); clock.advance(0.5)   // probed, but still answers "offline"
        wire.online = [1]
        clock.advance(10)
        XCTAssertEqual(c.readyButtons, master3Buttons)
    }

    func testReapplyTurnsNotificationsBackOn() {
        let wire = FakeHIDPP(receiver: clock), c = channel(wire)
        wire.refuse = { _ in true }   // attached while locked
        c.probeAll(); clock.advance(600)
        wire.refuse = { _ in false }
        c.reapply(); clock.advance(5)
        XCTAssertTrue(wire.written.contains(HIDPP.writeRegister(deviceIndex: 0xFF, register: 0x00, value: [0, 1, 0])))
    }

    // MARK: Pairing

    func testPairedOnlyWhenLockClosesWithoutError() {
        let wire = FakeHIDPP(receiver: clock), c = channel(wire)
        c.startPairing(); clock.advance(0.1)
        wire.onReport?(lockOpen)
        wire.onReport?(linkUp(1))
        XCTAssertFalse(events.contains(.paired))
        wire.onReport?(lockClosed(0))
        XCTAssertEqual(events.last, .paired)
    }

    func testAnotherDeviceWakingIsNotReportedAsPaired() {
        let wire = FakeHIDPP(receiver: clock), c = channel(wire)
        c.startPairing(); clock.advance(0.1)
        wire.onReport?(lockOpen)
        wire.onReport?(linkUp(2))
        wire.onReport?(lockClosed(1))
        XCTAssertFalse(events.contains(.paired))
        XCTAssertEqual(events.last, .closed(error: 1))
    }

    func testCancelBeforeTheLockOpensClosesIt() {
        let wire = FakeHIDPP(receiver: clock), c = channel(wire)
        c.startPairing()      // sent; "open" notification not seen yet
        c.cancelPairing(); clock.advance(1)
        XCTAssertEqual(wire.written.last, HIDPP.closePairingLock())
    }

    func testCancelDropsAQueuedOpen() {
        let wire = FakeHIDPP(receiver: clock), c = channel(wire)
        wire.loseReply = { _ in true }
        c.probeAll()          // keeps the queue busy
        c.startPairing()
        c.cancelPairing(); clock.advance(60)
        XCTAssertFalse(wire.written.contains(where: isOpenLock))
    }

    func testPairingFailsIfTheReceiverNeverReports() {
        let wire = FakeHIDPP(receiver: clock), c = channel(wire)
        c.startPairing(); clock.advance(70)
        guard case .failed? = events.last else { return XCTFail("\(events)") }
        XCTAssertEqual(wire.written.last, HIDPP.closePairingLock())
    }

    func testFinishedPairingDoesNotTimeOutLater() {
        let wire = FakeHIDPP(receiver: clock), c = channel(wire)
        c.startPairing(); clock.advance(0.1)
        wire.onReport?(lockOpen); wire.onReport?(linkUp(1)); wire.onReport?(lockClosed(0))
        clock.advance(120)
        XCTAssertEqual(events.last, .paired)
    }

    func testUnpluggingTheReceiverFailsPairing() {
        let wire = FakeHIDPP(receiver: clock), c = channel(wire)
        c.startPairing(); clock.advance(0.1)
        wire.onReport?(lockOpen)
        c.close()
        guard case .failed? = events.last else { return XCTFail("\(events)") }
    }

    // MARK: Removal

    func testNothingIsSentAfterClose() {
        let wire = FakeHIDPP(bluetooth: clock), c = channel(wire)
        var attempts = 0
        wire.refuse = { _ in attempts += 1; return true }
        c.probeAll()
        c.close()
        attempts = 0
        c.reapply(); c.undivertAll()
        clock.advance(600)
        XCTAssertEqual(attempts, 0)
    }
}
