import XCTest
@testable import ZonepadCore

/// spec §16.25 ZP-104 (user decision 2026-12-03): on the preset screen return does what tab does — one branch for
/// tab, return, `[keys] confirm` and keypad Enter: the arrow cursor's split when shown, else the recent split, else
/// `noRecentPreset`; the session never ends there. Keypad Enter (keycode 76) is return in every stage.
final class PresetConfirmTests: XCTestCase {
    var m = InputMachine(configuration: .defaults)
    var ctx = InputContext(monitorCount: 3)

    func down(_ k: PhysicalKey, _ t: Millis, _ mods: Modifiers = []) -> InputEvent {
        .keyDown(KeyStroke(key: k, modifiers: mods), at: t)
    }
    @discardableResult func send(_ e: InputEvent) -> InputResult { m.handle(e, context: ctx) }

    struct Case {
        var name: String
        var recent: PresetKey?
        var arrows: [PhysicalKey]
        var expected: [InputEffect]
        var stage: InputStage
    }

    static let cases: [Case] = [
        Case(name: "cursor shown, no recent", recent: nil, arrows: [.right, .right],
             expected: [.showZones(.index(2), .two)], stage: .choosingZones(.index(2), .two)),
        Case(name: "cursor moved off the recent split", recent: .q, arrows: [.right, .right],
             expected: [.showZones(.index(2), .w)], stage: .choosingZones(.index(2), .w)),
        Case(name: "cursor on the recent split", recent: .q, arrows: [.down],
             expected: [.showZones(.index(2), .q)], stage: .choosingZones(.index(2), .q)),
        Case(name: "no cursor: the recent split", recent: .q, arrows: [],
             expected: [.showZones(.index(2), .q)], stage: .choosingZones(.index(2), .q)),
        Case(name: "no cursor, no recent: refused, the session goes on", recent: nil, arrows: [],
             expected: [.reject(.noRecentPreset)], stage: .choosingPreset(.index(2))),
    ]

    /// tab · return · `[keys] confirm` (space) · keypad Enter · shift+return: the same effects in every case.
    static let keys: [(String, KeyStroke)] = [
        ("tab", KeyStroke(key: .tab, modifiers: [])),
        ("return", KeyStroke(key: .returnKey, modifiers: [])),
        ("confirm", KeyStroke(key: .space, modifiers: [])),
        ("keypad enter", KeyStroke(key: .keypadEnter, modifiers: [])),
        ("shift+return", KeyStroke(key: .returnKey, modifiers: .shift)),
    ]

    func testReturnDoesWhatTabDoesInEveryCase() {
        for c in Self.cases {
            for (name, stroke) in Self.keys {
                m = InputMachine(configuration: .defaults)
                ctx = InputContext(monitorCount: 3)
                ctx.lastPreset = c.recent
                send(down(.tab, 0, .option))
                send(down(.digit2, 10))
                send(.keyUp(.digit2, at: 15))  // §30.10 ③: the held-back preset screen shows on the key's release
                for (i, a) in c.arrows.enumerated() { send(down(a, 20 + i)) }
                let r = send(.keyDown(stroke, at: 100))
                XCTAssertTrue(r.swallow, "\(c.name) · \(name)")
                XCTAssertEqual(r.effects, c.expected, "\(c.name) · \(name)")
                XCTAssertEqual(m.stage, c.stage, "\(c.name) · \(name)")
                XCTAssertFalse(r.effects.contains { if case .endSession = $0 { return true }; return false },
                               "\(c.name) · \(name): the preset screen never ends the session")
            }
        }
    }

    func testShiftTabStillRefused() {
        ctx.lastPreset = .q
        send(down(.tab, 0, .option))
        send(down(.digit2, 10))
        send(down(.right, 20))
        XCTAssertEqual(send(down(.tab, 30, .shift)).effects, [.reject(.unexpectedKey)])
        XCTAssertEqual(m.stage, .choosingPreset(.index(2)))
    }

    /// The cursor survives a tick before its timeout and a modifier change (H1 regression: only a stage change drops it).
    func testCursorSurvivesTicksAndModifierChanges() {
        send(down(.tab, 0, .option))
        send(down(.digit2, 10))
        send(down(.right, 20)); send(down(.right, 30))
        send(.tick(at: 1000))
        send(.modifiers([], at: 1010))
        send(.keyUp(.right, at: 1020))
        XCTAssertEqual(send(down(.returnKey, 1030)).effects, [.showZones(.index(2), .two)])
    }

    // MARK: - keypad Enter is return everywhere

    func testKeypadEnterConfirmsTheMonitorCursorAndTheZoneCursor() {
        ctx.currentMonitor = 2
        send(down(.tab, 0, .option))
        XCTAssertEqual(send(down(.tab, 10, .option)).effects, [.monitorCursor(3)])
        XCTAssertEqual(send(down(.keypadEnter, 20)).effects, [.showPresets(.index(3))])
        send(down(.digit3, 30))
        XCTAssertEqual(send(down(.tab, 40)).effects, [.preview(.index(3), .three, zones: [1], pending: [])])
        XCTAssertEqual(send(down(.keypadEnter, 50)).effects,
                       [.place(ZoneAddress(monitor: .index(3), preset: .three, zones: [1])), .endSession(.placed)])
        XCTAssertTrue(send(.keyUp(.keypadEnter, at: 60)).swallow, "its keyUp is swallowed like its keyDown")
    }

    func testKeypadEnterPassesThroughWhenIdle() {
        XCTAssertFalse(send(down(.keypadEnter, 0)).swallow)
        XCTAssertFalse(send(.keyUp(.keypadEnter, at: 10)).swallow)
    }

    func testKeypadEnterHasAName() {
        XCTAssertEqual(PhysicalKey.keypadEnter.code, 76)
        XCTAssertEqual(PhysicalKey(name: "keypadenter"), .keypadEnter)
    }
}
