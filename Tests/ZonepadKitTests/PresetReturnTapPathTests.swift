import CoreGraphics
import XCTest
import ZonepadCore
@testable import ZonepadKit

/// spec §16.25 ZP-104 「시험 · Kit」: arrow → return on the preset screen through the app's own input path — keycodes
/// and flags as the event tap converts them (`EventTapController.route`), the prefix probe first and the session next
/// (as `AppRuntime`'s tap closure), effects run later on "main", and the deadline tick between keys (H1 · H3 regression).
final class PresetReturnTapPathTests: XCTestCase {
    final class Path {
        let r = Rig()
        let o = FakeOverlay()
        var now: Millis = 1_000
        let s: SessionController
        let probe = PrefixProbe()
        var main: [() -> Void] = []
        init() {
            s = SessionController(service: r.service, overlay: o, feedback: r.fb, clock: { 0 }, configuration: .defaults)
            s.schedule = { [unowned self] in self.main.append($0) }
            r.ax.focused = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300))
        }
        /// One tap event; `drain` false = main is busy (the effects wait).
        func key(_ type: CGEventType, _ code: Int64, _ flags: CGEventFlags = [], drain: Bool = true) {
            now += 40
            let handler: (InputEvent) -> Bool = { [unowned self] e in self.probe.intercept(e) || self.s.handle(e) }
            _ = EventTapController.route(type: type, keyCode: code, flags: flags, autorepeat: 0, at: now, handler: handler)
            _ = s.handle(.tick(at: now))  // AppRuntime's deadline timer may fire between keys
            if drain { runMain() }
        }
        func press(_ code: Int64, _ flags: CGEventFlags = [], drain: Bool = true) {
            key(.keyDown, code, flags, drain: drain); key(.keyUp, code, flags, drain: drain)
        }
        func runMain() { while !main.isEmpty { main.removeFirst()() } }
        /// prefix (alt+tab) → monitor 2 → right twice (the cursor moves off where it first showed).
        func toCursor(drain: Bool = true) {
            let alt = CGEventFlags(rawValue: 0x80000 | 0x20)
            key(.flagsChanged, 58, alt, drain: drain)
            press(48, alt, drain: drain)
            key(.flagsChanged, 58, [], drain: drain)
            press(19, drain: drain)  // 2
            let arrow = CGEventFlags(rawValue: 0x800000 | 0x200000)  // fn + numeric pad, as macOS sets on arrow keys
            press(124, arrow, drain: drain)
            firstShown = cursor  // where the first arrow shows it: the recent (or §16.12 orientation) split
            press(124, arrow, drain: drain)
        }
        var firstShown: PresetKey?
        /// The preset the shown cursor is on.
        var cursor: PresetKey? {
            if case .presets(_, _, _, let c) = o.lastScene { return c }
            return nil
        }
        var zonesGrid: PresetGrid? {
            if case .zones(_, let grid, _, _, _, _, _, _, _, _) = o.lastScene { return grid }
            return nil
        }
    }

    func testArrowThenReturnShowsTheCursorsSplit() {
        for code: Int64 in [36, 76] {  // return, keypad Enter
            let p = Path()
            p.toCursor()
            guard let cursor = p.cursor else { XCTFail("the preset screen with a cursor, keycode \(code)"); continue }
            XCTAssertNotEqual(cursor, p.firstShown, "keycode \(code): the cursor moved off the split tab used to take")
            p.press(code, code == 76 ? CGEventFlags(rawValue: 0x200000) : [])
            XCTAssertFalse(p.s.isIdle, "keycode \(code): the session goes on")
            XCTAssertEqual(p.zonesGrid, DefaultPresets.all[cursor], "keycode \(code): the cursor's split")
            XCTAssertEqual(p.r.fb.beeps, 0, "keycode \(code)")
        }
    }

    func testEffectsLateOnMainChangeNothing() {
        // main busy the whole time: the context the machine reads is still empty, so the cursor starts elsewhere —
        // return still takes the cursor the preset screen last drew
        let p = Path()
        p.toCursor(drain: false)
        p.press(36, drain: false)
        p.runMain()
        XCTAssertFalse(p.s.isIdle)
        let drawn = p.o.scenes.compactMap { scene -> PresetKey? in
            if case .presets(_, _, _, let c) = scene { return c }
            return nil
        }.last
        XCTAssertNotNil(drawn)
        XCTAssertEqual(p.zonesGrid, drawn.flatMap { DefaultPresets.all[$0] })
    }

    func testTabFollowsTheCursorToo() {
        let p = Path()
        p.toCursor()
        let cursor = p.cursor
        XCTAssertNotNil(cursor)
        p.press(48)
        XCTAssertEqual(p.zonesGrid, cursor.flatMap { DefaultPresets.all[$0] }, "tab takes the cursor, not the recent split")
    }
}
