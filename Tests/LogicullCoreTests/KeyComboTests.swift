import XCTest
@testable import LogicullCore

final class KeyComboTests: XCTestCase {
    private let fn: UInt64 = 0x800000, pad: UInt64 = 0x200000, control: UInt64 = 0x40000

    func testArrowsCarryFnAndNumericPad() {
        for key: UInt16 in 123...126 {
            XCTAssertEqual(KeyCombo(keyCode: key, modifiers: control).eventFlags, control | fn | pad)
        }
    }

    func testFunctionAndNavigationKeysCarryFn() {
        for key: UInt16 in [103 /* F11 */, 122 /* F1 */, 111 /* F12 */, 105 /* F13 */, 90 /* F20 */,
                            115 /* Home */, 119 /* End */, 116 /* PgUp */, 121 /* PgDn */, 117 /* ⌦ */] {
            XCTAssertEqual(KeyCombo(keyCode: key, modifiers: 0).eventFlags, fn, "key \(key)")
        }
    }

    func testOrdinaryKeysAreUntouched() {
        for key: UInt16 in [0 /* A */, 36 /* Return */, 49 /* Space */, 51 /* Delete */, 53 /* Esc */] {
            XCTAssertEqual(KeyCombo(keyCode: key, modifiers: control).eventFlags, control, "key \(key)")
        }
    }
}
