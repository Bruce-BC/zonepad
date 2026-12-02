import XCTest
@testable import ZonepadCore

/// spec §16.18 ZP-47 시험 (순서 편집기): the pure order editor.
final class MonitorOrderEditorTests: XCTestCase {
    let displays = ["A", "B", "C"].enumerated().map { i, id in
        DisplayInfo(id: id, frame: Rect(x: Double(i) * 100, y: 0, width: 100, height: 100),
                    visibleFrame: Rect(x: Double(i) * 100, y: 0, width: 100, height: 100))
    }

    func testOrderInput() {  // 순서 입력: 3 1 2 → C A B
        var e = MonitorOrderEditor(current: displays)
        XCTAssertEqual(e.ids, ["A", "B", "C"])
        XCTAssertTrue(e.press(3))
        XCTAssertEqual(e.newNumber(of: 3), 1, "the pressed monitor gets its new number at once")
        XCTAssertNil(e.newNumber(of: 1))
        XCTAssertTrue(e.press(1))
        XCTAssertFalse(e.isComplete)
        XCTAssertTrue(e.press(2))
        XCTAssertTrue(e.isComplete)
        XCTAssertEqual(e.pressed, [3, 1, 2])
        XCTAssertEqual(e.finish(), ["C", "A", "B"])
    }

    func testRefusesRepeatsAndUnknownNumbers() {
        var e = MonitorOrderEditor(ids: ["A", "B"])
        XCTAssertTrue(e.press(2))
        XCTAssertFalse(e.press(2), "a monitor gets one new number")
        XCTAssertFalse(e.press(3), "no monitor 3")
        XCTAssertFalse(e.press(0))
        XCTAssertEqual(e.pressed, [2])
    }

    func testDeleteUndoesTheLastOne() {  // delete 되돌리기
        var e = MonitorOrderEditor(current: displays)
        e.press(3); e.press(1)
        XCTAssertTrue(e.undo())
        XCTAssertEqual(e.pressed, [3])
        XCTAssertTrue(e.undo())
        XCTAssertFalse(e.undo(), "nothing left to undo")
        XCTAssertEqual(e.pressed, [])
    }

    func testPartialInputPutsTheRestInTheirPreviousOrder() {  // 부분 입력 + return
        var e = MonitorOrderEditor(current: displays)
        e.press(2)
        XCTAssertEqual(e.finish(), ["B", "A", "C"])
    }

    func testReset() {  // reset: the presses go (the effect side drops the saved order)
        var e = MonitorOrderEditor(current: displays)
        e.press(2); e.press(3)
        e.reset()
        XCTAssertEqual(e.pressed, [])
        XCTAssertEqual(e.finish(), ["A", "B", "C"])
    }
}
