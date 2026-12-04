import XCTest
@testable import ZonepadCore

/// spec §20.1 ZP-56 left-hand key map: one test per key-table row for the left-hand default and one for its alias
/// (part of InputMachineTests; own file for readability). The editors' own rows are in EditorFlowTests (Task 8).
extension InputMachineTests {
    /// prefix @0 (alt released at once) → the monitor numbers.
    func openNumbers() {
        send(down(.tab, 0, .option)); send(up(.tab, 1)); send(.modifiers([], at: 2))
    }

    // MARK: - 전역

    func testLeftHandPrefix() {
        let r = send(down(.tab, 0, .option))
        XCTAssertTrue(r.swallow)
        XCTAssertEqual(r.effects, [.beginSession, .showObservation])
        XCTAssertEqual(m.stage, .observing)
    }

    func testLeftHandFocusControl() {
        let r = send(down(.grave, 0, .option))
        XCTAssertTrue(r.swallow)
        XCTAssertEqual(r.effects, [.beginSession, .showWindowPicker])
        XCTAssertEqual(m.stage, .choosingWindow)
    }

    /// §20.3 ZP-100: the global focus chords are `alt+h j k l` by default (the user's directive over §20.1).
    func testDefaultGlobalFocusChordIsHJKL() {
        for (i, (key, dir)) in [(PhysicalKey.h, Direction.west), (.j, .south), (.k, .north), (.l, .east)].enumerated() {
            let r = send(down(key, 10 * i, .option))
            XCTAssertTrue(r.swallow, key.name)
            XCTAssertEqual(r.effects, [.focus(dir)], key.name)
            XCTAssertTrue(send(up(key, 10 * i + 5)).swallow, key.name)
            XCTAssertEqual(m.stage, .idle)
        }
        // §20.3: no alias for the global chords (special characters are not blocked twice): alt+a s w d pass through
        for (i, key) in [PhysicalKey.a, .s, .w, .d].enumerated() {
            XCTAssertFalse(send(down(key, 100 + 10 * i, .option)).swallow, key.name)
        }
    }

    func testUserGlobalFocusChordsKeptAsWritten() {  // 사용자 설정: a user's own [focus] table keeps its chords
        var c = ZonepadConfiguration.defaults
        c.focus = [.west: KeyChord(modifiers: .option, key: .a), .east: KeyChord(modifiers: .option, key: .d)]
        m = InputMachine(configuration: c.keysHeld)
        XCTAssertEqual(fx(down(.a, 0, .option)), [.focus(.west)])
        XCTAssertEqual(fx(down(.d, 10, .option)), [.focus(.east)])
        XCTAssertFalse(send(down(.h, 20, .option)).swallow, "alt+h is not bound by that table")
    }

    // MARK: - 모니터 번호 화면

    func testLeftHandMonitorConfirm() {
        // digit
        openNumbers()
        XCTAssertEqual(fx(down(.digit2, 10)), [.showPresets(.index(2))])
        // alt release after a tab moved the cursor with alt held
        m = InputMachine(configuration: ZonepadConfiguration.defaults.keysHeld)
        send(down(.tab, 0, .option)); send(down(.tab, 10, .option))
        XCTAssertEqual(fx(.modifiers([], at: 20)), [.showPresets(.index(1))])
        // space confirms the cursor
        m = InputMachine(configuration: ZonepadConfiguration.defaults.keysHeld)
        openNumbers()
        XCTAssertEqual(fx(down(.tab, 10)), [.monitorCursor(1)])
        XCTAssertEqual(fx(down(.tab, 20)), [.monitorCursor(2)])
        let r = send(down(.space, 30))
        XCTAssertTrue(r.swallow)
        XCTAssertEqual(r.effects, [.showPresets(.index(2))])
        XCTAssertTrue(send(up(.space, 35)).swallow)
        // space without a cursor means nothing (like return)
        m = InputMachine(configuration: ZonepadConfiguration.defaults.keysHeld)
        openNumbers()
        XCTAssertEqual(fx(down(.space, 10)), [.reject(.unexpectedKey)])
        XCTAssertEqual(m.stage, .observing)
    }

    func testAliasMonitorConfirm() {
        openNumbers()
        send(down(.tab, 10))
        XCTAssertEqual(fx(down(.returnKey, 20)), [.showPresets(.index(1))])
    }

    func testLeftHandMonitorCursor() {
        openNumbers()
        XCTAssertEqual(fx(down(.tab, 10)), [.monitorCursor(1)])
        XCTAssertEqual(fx(down(.tab, 20)), [.monitorCursor(2)])
        XCTAssertEqual(fx(down(.tab, 30, .shift)), [.monitorCursor(1)])
        XCTAssertEqual(fx(down(.tab, 40, .shift)), [.monitorCursor(3)])
    }

    func testAliasMonitorCursor() {
        ctx.monitorFrames = sideBySide()
        ctx.currentMonitor = 2
        openNumbers()
        XCTAssertEqual(fx(down(.left, 10)), [.monitorCursor(1)])
        XCTAssertEqual(fx(down(.right, 20)), [.monitorCursor(2)])
    }

    /// §20.3 ZP-100: `[keys] session_focus` = `h j k l` by default.
    func testDefaultSessionFocusIsHJKL() {
        openNumbers()
        for (i, (key, dir)) in [(PhysicalKey.h, Direction.west), (.j, .south), (.k, .north), (.l, .east)].enumerated() {
            let t = 100 * (i + 1)
            let r = send(down(key, t))
            XCTAssertTrue(r.swallow, key.name)
            XCTAssertEqual(r.effects, [.focus(dir)], key.name)
            XCTAssertEqual(m.stage, .observing, key.name)
            XCTAssertEqual(m.deadline, t + 3000, key.name)
            send(up(key, t + 5))
        }
    }

    /// §20.3 (Task 11d review M1): with `prefix = "alt+a"` the `a` on the monitor numbers repeats the prefix (nothing),
    /// never focus west; `h` still focuses west.
    func testPrefixLetterOnAnAliasStaysThePrefix() throws {
        let c = try ConfigurationLoader.parse("prefix = \"alt+a\"\n").0
        m = InputMachine(configuration: c.keysHeld)
        send(down(.a, 0, .option)); send(up(.a, 1)); send(.modifiers([], at: 2))
        XCTAssertEqual(m.stage, .observing)
        XCTAssertEqual(fx(down(.a, 10)), [], "the prefix key again: no focus")
        send(up(.a, 11))
        XCTAssertEqual(fx(down(.a, 20, .option)), [], "with alt too")
        send(up(.a, 21))
        XCTAssertEqual(fx(down(.h, 30)), [.focus(.west)])
    }

    /// §20.3: `a s w d` stay as in-session aliases (left-hand path).
    func testAliasSessionFocusASWD() {
        openNumbers()
        for (key, dir) in [(PhysicalKey.a, Direction.west), (.s, .south), (.w, .north), (.d, .east)] {
            XCTAssertEqual(fx(down(key, 10)), [.focus(dir)], key.name)
            XCTAssertEqual(m.stage, .observing, key.name)
        }
    }

    func testLeftHandFavorites() {
        let fav = ZoneAddress(monitor: .index(1), preset: .three, zones: [1])
        ctx.favorites = [fav]
        openNumbers()
        XCTAssertEqual(fx(down(.grave, 10)), [.previewFavorite(index: 0, fav)])
        // §20.1: space commits like return (the cycle started after alt was released has no release commit)
        XCTAssertEqual(fx(down(.space, 20)), [.place(fav), .endSession(.placed)])
    }

    func testLeftHandHints() {
        openNumbers()
        XCTAssertEqual(fx(down(.f, 10)), [.showHints])
        XCTAssertEqual(fx(down(.q, 20)), [.focusHint(index: 5), .endSession(.focusedWindow)])
    }

    func testLeftHandMulti() {
        openNumbers()
        XCTAssertEqual(fx(down(.g, 10)), [.showMultiPicker])
        XCTAssertEqual(m.stage, .choosingWindows(selected: []))
    }

    func testLeftHandOrderEditor() {  // §16.18
        ctx.monitorIDs = ["A", "B", "C"]
        openNumbers()
        let r = send(down(.r, 10))
        XCTAssertTrue(r.swallow)
        XCTAssertEqual(r.effects, [.showMonitorOrder(MonitorOrderEditor(ids: ["A", "B", "C"]))])
        XCTAssertEqual(m.stage, .orderingMonitors)
    }

    func testAliasOrderEditor() {
        ctx.monitorIDs = ["A", "B", "C"]
        openNumbers()
        XCTAssertEqual(fx(down(.o, 10)), [.showMonitorOrder(MonitorOrderEditor(ids: ["A", "B", "C"]))])
        XCTAssertEqual(m.stage, .orderingMonitors)
    }

    // MARK: - 프리셋 화면

    func testLeftHandPresetKeys() {
        // a s w d are presets here (session focus lives on the monitor numbers only)
        for (key, preset) in [(PhysicalKey.w, PresetKey.w), (.a, .a), (.s, .s), (.d, .d), (.digit1, .one), (.q, .q)] {
            m = InputMachine(configuration: ZonepadConfiguration.defaults.keysHeld)
            openNumbers()
            send(down(.digit2, 10))
            XCTAssertEqual(fx(down(key, 20)), [.showZones(.index(2), preset)], key.name)
        }
    }

    func testLeftHandRecentSplit() {
        ctx.lastPreset = .q
        openNumbers()
        send(down(.digit2, 10))
        XCTAssertEqual(fx(down(.tab, 20)), [.showZones(.index(2), .q)])
    }

    func testLeftHandPresetConfirm() {
        // a shown cursor: space picks its preset
        ctx.lastPreset = .q
        openNumbers()
        send(down(.digit2, 10))
        XCTAssertEqual(fx(down(.down, 20)), [.presetCursor(.index(2), .q)])
        XCTAssertEqual(fx(down(.space, 30)), [.showZones(.index(2), .q)])
        // no cursor: space is return, which is tab here (§16.25 ZP-104) — the recent split
        m = InputMachine(configuration: ZonepadConfiguration.defaults.keysHeld)
        openNumbers()
        send(down(.digit2, 10))
        XCTAssertEqual(fx(down(.space, 20)), [.showZones(.index(2), .q)])
    }

    func testAliasPresetConfirm() {
        ctx.lastPreset = .q
        openNumbers()
        send(down(.digit2, 10))
        send(down(.down, 20))
        XCTAssertEqual(fx(down(.returnKey, 30)), [.showZones(.index(2), .q)])
    }

    func testLeftHandSplitEditor() {  // §16.17
        openNumbers()
        send(down(.digit2, 10))
        XCTAssertEqual(fx(down(.t, 20)), [.showSplitSlots(.index(2))])
        XCTAssertEqual(m.stage, .choosingSplitSlot(.index(2)))
    }

    func testAliasSplitEditor() {
        openNumbers()
        send(down(.digit2, 10))
        XCTAssertEqual(fx(down(.equal, 20)), [.showSplitSlots(.index(2))])
        XCTAssertEqual(m.stage, .choosingSplitSlot(.index(2)))
    }

    // MARK: - 구역 화면

    func testLeftHandZoneKeys() {
        openNumbers()
        send(down(.digit2, 10)); send(down(.digit3, 20)); send(up(.digit3, 21))
        XCTAssertEqual(fx(down(.digit1, 30)), pv([1]))
        XCTAssertEqual(fx(down(.digit2, 31)), pv([1, 2]))
        send(up(.digit2, 40))
        XCTAssertEqual(fx(up(.digit1, 200)), placed([1]), "2 was let go long before the anchor: no merge")
    }

    func testLeftHandZoneCursor() {
        openNumbers()
        send(down(.digit2, 10)); send(down(.digit3, 20)); send(up(.digit3, 21))
        XCTAssertEqual(fx(down(.tab, 30)), pv([1]))
        XCTAssertEqual(fx(down(.tab, 40)), pv([2]))
        XCTAssertEqual(fx(down(.tab, 50, .shift)), pv([1]))
    }

    func testAliasZoneCursor() {
        openNumbers()
        send(down(.digit2, 10)); send(down(.digit3, 20)); send(up(.digit3, 21))
        XCTAssertEqual(fx(down(.right, 30)), pv([1]))
        XCTAssertEqual(fx(down(.right, 40)), pv([2]))
        XCTAssertEqual(fx(down(.down, 50)), pv([5]))  // §16.24: below 2 is w (slot 5)
    }

    func testLeftHandZoneConfirm() {
        openNumbers()
        send(down(.digit2, 10)); send(down(.digit3, 20)); send(up(.digit3, 21))
        send(down(.tab, 30)); send(down(.tab, 40))
        let r = send(down(.space, 50))
        XCTAssertTrue(r.swallow)
        XCTAssertEqual(r.effects, placed([2]))
        XCTAssertTrue(send(up(.space, 55)).swallow, "the space keyUp after the session ended is swallowed too")
        // space is no zone key: without a cursor, or with a zone key held, it beeps and joins no gesture
        m = InputMachine(configuration: ZonepadConfiguration.defaults.keysHeld)
        openNumbers()
        send(down(.digit2, 10)); send(down(.digit3, 20)); send(up(.digit3, 21))
        XCTAssertEqual(fx(down(.space, 30)), [.reject(.unexpectedKey)])
        XCTAssertEqual(fx(up(.space, 31)), [])
        XCTAssertEqual(fx(down(.digit1, 40)), pv([1]))
        XCTAssertEqual(fx(down(.space, 41)), [.reject(.unexpectedKey)])
        XCTAssertEqual(fx(up(.space, 42)), [])
        XCTAssertEqual(fx(up(.digit1, 43)), placed([1]))
    }

    func testAliasZoneConfirm() {
        openNumbers()
        send(down(.digit2, 10)); send(down(.digit3, 20)); send(up(.digit3, 21))
        send(down(.tab, 30))
        XCTAssertEqual(fx(down(.returnKey, 40)), placed([1]))
    }

    func testLeftHandMultiSkip() {
        ctx.pickerWindowCount = 10
        openNumbers()
        send(down(.g, 10)); send(down(.digit1, 20)); send(down(.digit2, 21)); send(down(.space, 22))
        XCTAssertEqual(m.batch, [0, 1])
        send(down(.digit2, 30)); send(down(.digit3, 40))
        XCTAssertEqual(fx(down(.x, 50)), [.batchState(remaining: [1], filled: []), .showZones(.index(2), .three)])
    }

    // MARK: - 창 선택 화면

    func testLeftHandWindowPick() {
        send(down(.grave, 0, .option))
        XCTAssertEqual(fx(down(.q, 10)), [.pickWindow(index: 5), .showObservation])
    }

    func testLeftHandMultiPickerDone() {
        ctx.pickerWindowCount = 10
        openNumbers()
        send(down(.g, 10)); send(down(.digit1, 20)); send(down(.w, 21))
        let r = send(down(.space, 30))
        XCTAssertTrue(r.swallow)
        XCTAssertEqual(r.effects, [.beginBatch([0, 6]), .showObservation])
        // one window = the single flow; none = beep
        m = InputMachine(configuration: ZonepadConfiguration.defaults.keysHeld)
        openNumbers()
        send(down(.g, 10))
        XCTAssertEqual(fx(down(.space, 20)), [.reject(.nothingSelected)])
        send(down(.digit3, 30))
        XCTAssertEqual(fx(down(.space, 40)), [.pickWindow(index: 2), .showObservation])
    }

    func testAliasMultiPickerDone() {
        ctx.pickerWindowCount = 10
        openNumbers()
        send(down(.g, 10)); send(down(.digit1, 20)); send(down(.digit2, 21))
        XCTAssertEqual(fx(down(.returnKey, 30)), [.beginBatch([0, 1]), .showObservation])
    }

    // MARK: - 모든 화면

    func testLeftHandBack() {
        openNumbers()
        send(down(.digit2, 10)); send(down(.digit3, 20))
        XCTAssertEqual(fx(down(.escape, 30)), [.showPresets(.index(2))])
        XCTAssertEqual(fx(down(.escape, 40)), [.showObservation])
        XCTAssertEqual(fx(down(.escape, 50)), [.endSession(.cancelled)])
    }

    func testAliasBack() {
        openNumbers()
        send(down(.digit2, 10)); send(down(.digit3, 20))
        XCTAssertEqual(fx(down(.delete, 30)), [.showPresets(.index(2))])
        XCTAssertEqual(fx(down(.delete, 40)), [.showObservation])
        XCTAssertEqual(fx(down(.delete, 50)), [.endSession(.cancelled)])
    }

    // MARK: - space outside a session, configured keys

    func testSpaceOutsideSessionPassesThrough() {
        for mods: Modifiers in [[], .shift, .option, .control, .command] {
            let r = send(down(.space, 0, mods))
            XCTAssertFalse(r.swallow, "\(mods)")
            XCTAssertEqual(r.effects, [])
            XCTAssertFalse(send(up(.space, 1)).swallow)
        }
        // after a session ended (a placement made with space), space types again
        openNumbers()
        send(down(.digit2, 10)); send(down(.digit3, 20)); send(down(.tab, 30)); send(down(.space, 40)); send(up(.space, 41))
        XCTAssertEqual(m.stage, .idle)
        XCTAssertFalse(send(down(.space, 50)).swallow)
        XCTAssertFalse(send(up(.space, 51)).swallow)
    }

    func testConfiguredKeysDriveTheMachine() {
        var c = ZonepadConfiguration.defaults
        c.keys.confirm = .m
        c.keys.multi = .v
        c.keys.order = .n
        c.keys.splitEditor = .b
        c.keys.sessionFocus = [.y, .u, .i, .p]  // west, south, north, east
        m = InputMachine(configuration: c.keysHeld)
        openNumbers()
        XCTAssertEqual(fx(down(.y, 10)), [.focus(.west)])
        XCTAssertEqual(fx(down(.p, 11)), [.focus(.east)])
        XCTAssertEqual(fx(down(.h, 12)), [.reject(.unexpectedKey)], "h is no focus key any more")
        XCTAssertEqual(fx(down(.a, 13)), [.focus(.west)], "the a s w d alias stays (§20.3)")
        XCTAssertEqual(fx(down(.n, 14)), [.reject(.unexpectedKey)], "the order editor needs the monitor ids (none here)")
        XCTAssertEqual(fx(down(.r, 15)), [.reject(.unexpectedKey)])
        send(down(.tab, 20))
        XCTAssertEqual(fx(down(.space, 21)), [.reject(.unexpectedKey)], "space is not the confirm key here")
        XCTAssertEqual(fx(down(.m, 22)), [.showPresets(.index(1))])
        XCTAssertEqual(fx(down(.b, 30)), [.showSplitSlots(.index(1))])
        XCTAssertEqual(m.stage, .choosingSplitSlot(.index(1)))
        send(down(.escape, 35))  // back to the preset screen
        send(down(.escape, 40))
        XCTAssertEqual(fx(down(.v, 50)), [.showMultiPicker])
    }
}
