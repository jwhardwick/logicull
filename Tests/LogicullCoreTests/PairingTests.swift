import XCTest
@testable import LogicullCore

final class PairingTests: XCTestCase {
    func testHappyPath() {
        var s = PairingState.waiting   // set when the user clicks Start Pairing
        s = s.next(.waiting)
        XCTAssertEqual(s, .waiting)
        s = s.next(.paired)
        XCTAssertEqual(s, .paired)
        s = s.next(.closed(error: 0))   // the receiver closes the lock after a successful pairing
        XCTAssertEqual(s, .paired)
    }

    func testTimeoutShowsMessage() {
        let s = PairingState.waiting.next(.closed(error: 1))
        guard case .failed(let message) = s else { return XCTFail("\(s)") }
        XCTAssertTrue(message.contains("Timed out"))
    }

    func testClosedWithoutErrorWhileWaitingGoesIdle() {
        XCTAssertEqual(PairingState.waiting.next(.closed(error: 0)), .idle)
    }

    func testCloseWhenNotWaitingIsIgnored() {
        XCTAssertEqual(PairingState.idle.next(.closed(error: 1)), .idle)
    }

    func testLateOpenAfterPairedStaysPaired() {
        XCTAssertEqual(PairingState.paired.next(.waiting), .paired)
    }

    func testRefusedOpen() {
        XCTAssertEqual(PairingState.waiting.next(.failed("nope")), .failed("nope"))
    }

    func testLateEventsAfterCancelAreIgnored() {
        XCTAssertEqual(PairingState.idle.next(.waiting), .idle)
        XCTAssertEqual(PairingState.idle.next(.paired), .idle)
        XCTAssertEqual(PairingState.idle.next(.failed("late")), .idle)
    }

    func testLateOpenAfterFailureStaysFailed() {
        XCTAssertEqual(PairingState.failed("x").next(.waiting), .failed("x"))
    }
}
