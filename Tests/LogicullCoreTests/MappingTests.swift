import XCTest
@testable import LogicullCore

final class MappingTests: XCTestCase {
    func testDefaults() {
        let m = Mapping.defaults
        XCTAssertEqual(m.action(for: .click), .missionControl)
        XCTAssertEqual(m.action(for: .up), .missionControl)
        XCTAssertEqual(m.action(for: .down), .appExpose)
        XCTAssertEqual(m.action(for: .left), .previousSpace)
        XCTAssertEqual(m.action(for: .right), .nextSpace)
        for b in [MouseButton.back, .forward, .middle, .wheelMode] {
            XCTAssertEqual(m.action(for: b), .native, b.rawValue)
        }
        XCTAssertEqual(m.gestureThreshold, 60)
    }

    func testRoundTrip() {
        var m = Mapping.defaults
        m.thumb[.up] = .openApp(path: "/Applications/Safari.app")
        m.buttons[.forward] = .shortcut(KeyCombo(keyCode: 17, modifiers: 0x100000))
        m.gestureThreshold = 120
        XCTAssertEqual(Mapping.load(m.encoded()), m)
    }

    func testLoadNilOrGarbageGivesDefaults() {
        XCTAssertEqual(Mapping.load(nil), .defaults)
        XCTAssertEqual(Mapping.load(Data("{oops".utf8)), .defaults)
        XCTAssertEqual(Mapping.load(Data("[]".utf8)), .defaults)
    }

    func testDecodingPartialJSONKeepsKnownFields() {
        let json = """
        {"buttons": {"back": {"nextSpace": {}}, "forward": {"bogusCase": {}}, "notAButton": {"nothing": {}}},
         "gestureThreshold": 90}
        """
        let m = Mapping.load(Data(json.utf8))
        XCTAssertEqual(m.action(for: .back), .nextSpace)
        XCTAssertEqual(m.action(for: .forward), .native)
        XCTAssertEqual(m.action(for: .click), .missionControl)
        XCTAssertEqual(m.action(for: .left), .previousSpace)
        XCTAssertEqual(m.gestureThreshold, 90)
    }

    func testBadThresholdFallsBack() {
        let m = Mapping.load(Data(#"{"gestureThreshold": "lots"}"#.utf8))
        XCTAssertEqual(m.gestureThreshold, 60)
    }

    func testThresholdClamped() {
        XCTAssertEqual(Mapping.load(Data(#"{"gestureThreshold": 5}"#.utf8)).gestureThreshold, 20)
        XCTAssertEqual(Mapping.load(Data(#"{"gestureThreshold": 999}"#.utf8)).gestureThreshold, 200)
    }

    func testMissingEntriesFallBackToDefaults() {
        var m = Mapping.defaults
        m.thumb[.down] = nil
        m.buttons[.back] = nil
        XCTAssertEqual(m.action(for: .down), .appExpose)
        XCTAssertEqual(m.action(for: .back), .native)
    }

    func testNeedsDivert() {
        var m = Mapping.defaults
        XCTAssertTrue(m.needsDivert(.thumb))
        XCTAssertFalse(m.needsDivert(.back))

        m.buttons[.back] = .nothing
        XCTAssertTrue(m.needsDivert(.back))

        for g in ThumbGesture.allCases { m.thumb[g] = (g == .click) ? .native : .nothing }
        XCTAssertFalse(m.needsDivert(.thumb))

        m.thumb[.up] = .missionControl
        XCTAssertTrue(m.needsDivert(.thumb), "native click + a swipe still needs the button diverted")
    }

    func testChoices() {
        XCTAssertEqual(Action.choices(allowNative: true).first, .native)
        XCTAssertFalse(Action.choices(allowNative: false).contains(.native))
        XCTAssertTrue(Action.choices(allowNative: false).contains(.nothing))
    }

    func testNeedsAccessibility() {
        XCTAssertFalse(Action.missionControl.needsAccessibility)
        XCTAssertFalse(Action.openApp(path: "/Applications/Safari.app").needsAccessibility)
        XCTAssertTrue(Action.nextSpace.needsAccessibility)
        XCTAssertTrue(Action.shortcut(KeyCombo(keyCode: 0, modifiers: 0)).needsAccessibility)
    }

    func testOpenAppTitleUsesAppName() {
        XCTAssertEqual(Action.openApp(path: "/Applications/Safari.app").title, "Open Safari")
    }
}
