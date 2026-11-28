import XCTest
@testable import LogicullCore

final class GestureTests: XCTestCase {
    func testTrackerPressRelease() {
        var t = ButtonStateTracker()
        var r = t.update(held: [0xC3])
        XCTAssertEqual(r.pressed, [0xC3]); XCTAssertEqual(r.released, [])
        r = t.update(held: [0xC3, 0x53])
        XCTAssertEqual(r.pressed, [0x53]); XCTAssertEqual(r.released, [])
        r = t.update(held: [])
        XCTAssertEqual(r.pressed, []); XCTAssertEqual(r.released, [0xC3, 0x53])
    }

    func testClickWhenNoMovement() {
        var g = GestureRecognizer()
        g.press()
        XCTAssertEqual(g.release(), .click)
    }

    func testSmallJitterIsClick() {
        var g = GestureRecognizer(threshold: 60)
        g.press()
        XCTAssertNil(g.move(dx: 3, dy: -2))
        XCTAssertNil(g.move(dx: -4, dy: 5))
        XCTAssertNil(g.move(dx: 10, dy: 0))
        XCTAssertEqual(g.release(), .click)
    }

    func testSwipeEachDirection() {
        let cases: [(Int, Int, ThumbGesture)] = [(70, 0, .right), (-70, 0, .left), (0, -70, .up), (0, 70, .down)]
        for (dx, dy, expected) in cases {
            var g = GestureRecognizer()
            g.press()
            XCTAssertEqual(g.move(dx: dx, dy: dy), expected, "\(dx),\(dy)")
            XCTAssertNil(g.release(), "no click after a swipe")
        }
    }

    func testFiresOnceAcrossManyMoves() {
        var g = GestureRecognizer()
        g.press()
        XCTAssertNil(g.move(dx: 40, dy: 0))
        XCTAssertEqual(g.move(dx: 40, dy: 0), .right)
        XCTAssertNil(g.move(dx: 200, dy: 0))
        XCTAssertNil(g.release())
    }

    func testDiagonalPicksDominantAxisOnce() {
        var g = GestureRecognizer()
        g.press()
        XCTAssertEqual(g.move(dx: 50, dy: 45), .right)
        XCTAssertNil(g.move(dx: 0, dy: 100))
    }

    func testThresholdEdge() {
        var g = GestureRecognizer(threshold: 60)
        g.press()
        XCTAssertNil(g.move(dx: 59, dy: 0))
        g.press()
        XCTAssertEqual(g.move(dx: 60, dy: 0), .right)
    }

    func testMoveWithoutPressIsIgnored() {
        var g = GestureRecognizer()
        XCTAssertNil(g.move(dx: 100, dy: 0))
        XCTAssertNil(g.release())
    }

    func testNewPressResetsState() {
        var g = GestureRecognizer()
        g.press()
        _ = g.move(dx: 100, dy: 0)
        _ = g.release()
        g.press()
        XCTAssertEqual(g.release(), .click)
    }

    func testMouseButtonCIDRoundTrip() {
        for b in MouseButton.allCases { XCTAssertEqual(MouseButton(cid: b.cid), b) }
        XCTAssertNil(MouseButton(cid: 0x1234))
        XCTAssertEqual(MouseButton.thumb.cid, 0x00C3)
        XCTAssertEqual(MouseButton.back.cid, 0x0053)
        XCTAssertEqual(MouseButton.forward.cid, 0x0056)
        XCTAssertEqual(MouseButton.middle.cid, 0x0052)
        XCTAssertEqual(MouseButton.wheelMode.cid, 0x00C4)
    }
}
