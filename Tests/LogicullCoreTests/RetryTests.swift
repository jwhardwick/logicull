import XCTest
@testable import LogicullCore

final class RetryTests: XCTestCase {
    func testBacksOffThenGivesUp() {
        var r = ProbeRetry()
        XCTAssertEqual([r.nextDelay(), r.nextDelay(), r.nextDelay(), r.nextDelay()], [1, 3, 10, nil])
    }

    func testResetStartsOver() {
        var r = ProbeRetry()
        for _ in 0..<4 { _ = r.nextDelay() }
        r.reset()   // e.g. the screen was unlocked
        XCTAssertEqual(r.nextDelay(), 1)
    }
}
