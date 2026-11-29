import XCTest
@testable import LogicullCore

final class HIDPPTests: XCTestCase {
    private func padded(_ bytes: [UInt8]) -> [UInt8] {
        bytes + [UInt8](repeating: 0, count: 20 - bytes.count)
    }

    func testGetFeatureBytes() {
        XCTAssertEqual(HIDPP.getFeature(deviceIndex: 0xFF, featureID: 0x1B04),
                       padded([0x11, 0xFF, 0x00, 0x0A, 0x1B, 0x04]))
    }

    func testSetCidReportingThumb() {
        let r = HIDPP.setCidReporting(deviceIndex: 0xFF, featureIndex: 0x09, cid: 0x00C3,
                                      flags: HIDPP.divertFlags(divert: true, rawXY: true))
        XCTAssertEqual(r.count, 20)
        XCTAssertEqual(Array(r.prefix(9)), [0x11, 0xFF, 0x09, 0x3A, 0x00, 0xC3, 0x33, 0x00, 0x00])
    }

    func testControlCountAndCidInfoRequests() {
        XCTAssertEqual(HIDPP.getControlCount(deviceIndex: 0x02, featureIndex: 0x09),
                       padded([0x11, 0x02, 0x09, 0x0A]))
        XCTAssertEqual(HIDPP.getCidInfo(deviceIndex: 0x02, featureIndex: 0x09, index: 5),
                       padded([0x11, 0x02, 0x09, 0x1A, 0x05]))
    }

    func testDivertFlags() {
        XCTAssertEqual(HIDPP.divertFlags(divert: true, rawXY: true), 0x33)
        XCTAssertEqual(HIDPP.divertFlags(divert: false, rawXY: true), 0x22)
        XCTAssertEqual(HIDPP.divertFlags(divert: true, rawXY: false), 0x03)
        XCTAssertEqual(HIDPP.divertFlags(divert: false, rawXY: false), 0x02)
    }

    func testParseDivertedButtons() {
        XCTAssertEqual(HIDPP.parseDivertedButtons([0x00, 0xC3, 0x00, 0x53, 0, 0, 0, 0]), [0xC3, 0x53])
        XCTAssertEqual(HIDPP.parseDivertedButtons([0, 0, 0, 0, 0, 0, 0, 0]), [])
        XCTAssertEqual(HIDPP.parseDivertedButtons([0x00]), [])  // truncated: no crash
    }

    func testParseRawXYNegative() {
        let (dx, dy) = HIDPP.parseRawXY([0xFF, 0xF6, 0x00, 0x05])
        XCTAssertEqual(dx, -10)
        XCTAssertEqual(dy, 5)
    }

    func testMessageParse() {
        let m = HIDPPMessage(bytes: padded([0x11, 0xFF, 0x09, 0x1A, 0x01, 0x02]))
        XCTAssertEqual(m?.reportID, 0x11)
        XCTAssertEqual(m?.deviceIndex, 0xFF)
        XCTAssertEqual(m?.featureIndex, 0x09)
        XCTAssertEqual(m?.function, 0x01)
        XCTAssertEqual(m?.softwareID, 0x0A)
        XCTAssertEqual(m?.params.prefix(2), [0x01, 0x02])
        XCTAssertNil(HIDPPMessage(bytes: [0x01, 0x02, 0x03, 0x04]))   // not a HID++ report ID
        XCTAssertNil(HIDPPMessage(bytes: [0x11, 0xFF, 0x00]))         // too short
    }

    func testReplyMatchesRequest() {
        let request = HIDPP.getFeature(deviceIndex: 0xFF, featureID: 0x1B04)
        let reply = HIDPPMessage(bytes: padded([0x11, 0xFF, 0x00, 0x0A, 0x09]))!
        XCTAssertTrue(reply.isReply(to: request))
        XCTAssertFalse(reply.isError)

        let otherDevice = HIDPPMessage(bytes: padded([0x11, 0x02, 0x00, 0x0A, 0x09]))!
        XCTAssertFalse(otherDevice.isReply(to: request))

        let event = HIDPPMessage(bytes: padded([0x11, 0xFF, 0x00, 0x00, 0x00, 0xC3]))!
        XCTAssertFalse(event.isReply(to: request))
    }

    func testErrorReplyMatchesRequest() {
        let err20 = HIDPPMessage(bytes: padded([0x11, 0xFF, 0xFF, 0x00, 0x0A, 0x05]))!
        XCTAssertTrue(err20.isError)
        XCTAssertTrue(err20.isReply(to: HIDPP.getFeature(deviceIndex: 0xFF, featureID: 0x1B04)))

        let err10 = HIDPPMessage(bytes: [0x10, 0x01, 0x8F, 0x00, 0x0A, 0x01, 0x00])!
        XCTAssertTrue(err10.isError)
        XCTAssertTrue(err10.isReply(to: HIDPP.getFeature(deviceIndex: 0x01, featureID: 0x1B04)))
        XCTAssertFalse(err10.isReply(to: HIDPP.getFeature(deviceIndex: 0x02, featureID: 0x1B04)))

        // An error about a different request must not complete this one.
        let errOther = HIDPPMessage(bytes: padded([0x11, 0xFF, 0xFF, 0x09, 0x3A, 0x05]))!
        XCTAssertFalse(errOther.isReply(to: HIDPP.getFeature(deviceIndex: 0xFF, featureID: 0x1B04)))
    }

    func testDeviceConnectionNotification() {
        let m = HIDPPMessage(bytes: [0x10, 0x01, 0x41, 0x04, 0xB0, 0x23, 0x40])!
        XCTAssertTrue(m.isDeviceConnection)
        XCTAssertFalse(m.isError)
        let notIt = HIDPPMessage(bytes: padded([0x11, 0x01, 0x41, 0x04]))!
        XCTAssertFalse(notIt.isDeviceConnection)  // long report with feature index 0x41 is an ordinary feature
    }

    func testReceiverRegisterRequests() {
        XCTAssertEqual(HIDPP.readRegister(deviceIndex: 0xFF, register: 0x00), [0x10, 0xFF, 0x81, 0x00, 0, 0, 0])
        XCTAssertEqual(HIDPP.writeRegister(deviceIndex: 0xFF, register: 0x02, value: [0x02, 0, 0]),
                       [0x10, 0xFF, 0x80, 0x02, 0x02, 0, 0])
    }

    func testEnableWirelessNotificationsKeepsOtherFlags() {
        XCTAssertEqual(HIDPP.withWirelessNotifications([0x00, 0x00, 0x00]), [0x00, 0x01, 0x00])
        XCTAssertEqual(HIDPP.withWirelessNotifications([0x10, 0x08, 0x02]), [0x10, 0x09, 0x02])
        XCTAssertNil(HIDPP.withWirelessNotifications([0x00]))
    }

    func testRegisterReplyMatches() {
        let read = HIDPP.readRegister(deviceIndex: 0xFF, register: 0x00)
        XCTAssertTrue(HIDPPMessage(bytes: [0x10, 0xFF, 0x81, 0x00, 0x00, 0x00, 0x00])!.isReply(to: read))
        XCTAssertFalse(HIDPPMessage(bytes: [0x10, 0xFF, 0x81, 0x02, 0x00, 0x01, 0x00])!.isReply(to: read))
        // Error for "read register 0x00": 8F, original sub-ID 81, original address 00
        XCTAssertTrue(HIDPPMessage(bytes: [0x10, 0xFF, 0x8F, 0x81, 0x00, 0x02, 0x00])!.isReply(to: read))
    }

    func testPairingLockRequests() {
        XCTAssertEqual(HIDPP.openPairingLock(seconds: 60), [0x10, 0xFF, 0x80, 0xB2, 0x01, 0x00, 0x3C])
        XCTAssertEqual(HIDPP.closePairingLock(), [0x10, 0xFF, 0x80, 0xB2, 0x02, 0x00, 0x00])
    }

    func testPairingLockStatus() {
        let opened = HIDPPMessage(bytes: [0x10, 0xFF, 0x4A, 0x01, 0x00, 0x00, 0x00])!
        XCTAssertEqual(opened.pairingLockStatus?.open, true)
        let timedOut = HIDPPMessage(bytes: [0x10, 0xFF, 0x4A, 0x00, 0x01, 0x00, 0x00])!
        XCTAssertEqual(timedOut.pairingLockStatus?.open, false)
        XCTAssertEqual(timedOut.pairingLockStatus?.error, 0x01)
        XCTAssertNil(HIDPPMessage(bytes: [0x10, 0xFF, 0x41, 0x04, 0x00, 0x82, 0x40])!.pairingLockStatus)
    }

    func testPairedDeviceName() {
        XCTAssertEqual(HIDPP.readPairedName(deviceIndex: 1), [0x10, 0xFF, 0x83, 0xB5, 0x40, 0x00, 0x00])
        XCTAssertEqual(HIDPP.readPairedName(deviceIndex: 3)[4], 0x42)
        let params: [UInt8] = [0x40, 0x0B] + Array("MX Master 3".utf8) + [0, 0, 0]
        XCTAssertEqual(HIDPP.parsePairedName(params), "MX Master 3")
        XCTAssertNil(HIDPP.parsePairedName([0x40, 0x00]))
        XCTAssertNil(HIDPP.parsePairedName([0x40, 0x20, 0x41]))   // length longer than data
    }

    func testBoltPairedDeviceName() {
        XCTAssertEqual(HIDPP.readBoltPairedName(deviceIndex: 2), [0x10, 0xFF, 0x83, 0xB5, 0x62, 0x01, 0x00])
        XCTAssertEqual(HIDPP.parseBoltPairedName([0x62, 0x01, 0x0B] + Array("MX Master 4".utf8) + [0, 0]), "MX Master 4")
        // Longer than fits in one reply: keep the part that arrived.
        XCTAssertEqual(HIDPP.parseBoltPairedName([0x62, 0x01, 0x14] + Array("MX Master 4 f".utf8)), "MX Master 4 f")
        XCTAssertNil(HIDPP.parseBoltPairedName([0x62, 0x01, 0x00]))
        XCTAssertNil(HIDPP.parseBoltPairedName([0x62, 0x01]))
    }

    func testCidInfo() {
        let info = CidInfo(params: [0x00, 0xC3, 0x00, 0xC3, 0x30, 0, 0, 0, 0x01])!
        XCTAssertEqual(info.cid, 0x00C3)
        XCTAssertTrue(info.isDivertable)
        XCTAssertTrue(info.supportsRawXY)

        let notDivertable = CidInfo(params: [0x00, 0x50, 0x00, 0x38, 0x10, 0, 0, 0, 0x00])!
        XCTAssertFalse(notDivertable.isDivertable)
        XCTAssertFalse(notDivertable.supportsRawXY)

        XCTAssertNil(CidInfo(params: [0x00, 0xC3]))
    }
}
