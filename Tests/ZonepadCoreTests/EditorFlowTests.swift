import XCTest
@testable import ZonepadCore

/// spec §16.17 ZP-46 / §16.18 ZP-47 in the key machine, and the §20.1 editor rows (left-hand key + alias each)
/// (part of InputMachineTests; own file for readability).
extension InputMachineTests {
    /// prefix → monitor 2 → `t` → slot `key`: the split editor in its size stage.
    func openSplitEditor(_ key: PhysicalKey = .z) {
        openNumbers()
        send(down(.digit2, 10))
        send(down(.t, 20))
        send(down(key, 30))
    }

    /// The editor the last `.showSplitEditor` carried.
    func shownEditor(_ effects: [InputEffect]) -> SplitEditor? {
        for e in effects.reversed() { if case .showSplitEditor(_, _, let ed) = e { return ed } }
        return nil
    }

    func openOrderEditor() {
        ctx.monitorIDs = ["A", "B", "C"]
        openNumbers()
        send(down(.r, 10))
    }

    // MARK: - split editor (§16.17)

    func testSlotKeyOpensTheEditor() {
        openNumbers()
        send(down(.digit2, 10))
        XCTAssertEqual(fx(down(.t, 20)), [.showSplitSlots(.index(2))])
        let effects = fx(down(.z, 30))
        XCTAssertEqual(effects, [.showSplitEditor(.index(2), .z, SplitEditor(existing: nil, name: "custom-z"))])
        XCTAssertEqual(m.stage, .editingSplit(.index(2), .z))
        XCTAssertEqual(fx(down(.tab, 40)), [.reject(.unexpectedKey)], "tab means nothing in the editor")
    }

    func testAnExistingSlotOpensWithItsGrid() {
        openSplitEditor(.w)
        XCTAssertEqual(m.stage, .editingSplit(.index(2), .w))
        let ed = shownEditor(fx(down(.d, 40)))
        XCTAssertEqual(ed?.grid, [[1, 1, 2, 4], [1, 1, 3, 5]])
    }

    func testSlotStageRefusesOtherKeysAndEscGoesBack() {
        openNumbers()
        send(down(.digit2, 10))
        send(down(.t, 20))
        XCTAssertEqual(fx(down(.f, 30)), [.reject(.unexpectedKey)])
        XCTAssertEqual(fx(down(.escape, 40)), [.showPresets(.index(2))])
        XCTAssertEqual(m.stage, .choosingPreset(.index(2)))
    }

    func testEditorKeysLeftHandAndAliases() {
        openSplitEditor()
        // size: d / right / l widen, a / left / h narrow, s / down / j add a row, w / up / k drop one
        for (key, cols, rows) in [(PhysicalKey.d, 2, 1), (.right, 3, 1), (.l, 4, 1), (.a, 3, 1), (.left, 2, 1), (.h, 1, 1),
                                  (.s, 1, 2), (.down, 1, 3), (.j, 1, 4), (.w, 1, 3), (.up, 1, 2), (.k, 1, 1)] {
            let ed = shownEditor(fx(down(key, 40)))
            XCTAssertEqual(ed?.columnCount, cols, key.name); XCTAssertEqual(ed?.rowCount, rows, key.name)
        }
        send(down(.d, 50)); send(down(.s, 51))  // 2 × 2
        // paint: space (alias return) → cursor w a s d (shift extends), alias arrows and h j k l
        XCTAssertEqual(shownEditor(fx(down(.space, 60)))?.stage, .paint)
        XCTAssertEqual(shownEditor(fx(down(.d, 61, .shift)))?.selection.count, 2)
        XCTAssertEqual(shownEditor(fx(down(.down, 62, .shift)))?.selection.count, 4, "shift + arrow alias")
        XCTAssertEqual(shownEditor(fx(down(.digit1, 63)))?.grid, [[1, 1], [1, 1]])
        XCTAssertEqual(shownEditor(fx(down(.x, 64)))?.emptyCells.count, 4, "x clears the selection")
        XCTAssertEqual(shownEditor(fx(down(.digit2, 65)))?.grid, [[2, 2], [2, 2]])
        XCTAssertEqual(shownEditor(fx(down(.k, 66)))?.cursor, GridCell(col: 1, row: 0), "k alias")
        XCTAssertEqual(shownEditor(fx(down(.delete, 67)))?.grid, [[2, nil], [2, 2]], "delete = clear cell here, not back")
        XCTAssertEqual(m.stage, .editingSplit(.index(2), .z))
        send(down(.digit3, 68)); send(down(.s, 69)); send(down(.digit4, 69))  // 2 3 / 2 4
        // weights: return (alias of space) → q e narrow / widen, shift = row, [ ] aliases
        XCTAssertEqual(shownEditor(fx(down(.returnKey, 70)))?.stage, .weights)
        XCTAssertEqual(shownEditor(fx(down(.e, 71)))?.cols, [1, 1.25])
        XCTAssertEqual(shownEditor(fx(down(.leftBracket, 72)))?.cols, [1, 1])
        XCTAssertEqual(shownEditor(fx(down(.rightBracket, 73, .shift)))?.rows, [1, 1.25], "the cursor's row (row 2)")
        XCTAssertEqual(shownEditor(fx(down(.q, 74, .shift)))?.rows, [1, 1])
        XCTAssertEqual(shownEditor(fx(down(.q, 75)))?.cols, [1, 0.75])
        XCTAssertEqual(shownEditor(fx(down(.rightBracket, 76)))?.cols, [1, 1])
        guard case .saveSplit(.z, let grid)? = fx(down(.space, 77)).first else { return XCTFail("space saves") }
        XCTAssertEqual(grid.rowSpecs, ["2 3", "2 4"])
    }

    func testEditorEdgeBeeps() {
        openSplitEditor()
        XCTAssertEqual(fx(down(.a, 40)), [.reject(.cursorAtEdge)])
        send(down(.returnKey, 41))
        send(down(.x, 42)); send(down(.returnKey, 43))
        XCTAssertEqual(fx(down(.returnKey, 44)), [.reject(.invalidSplit)], "an empty cell keeps the grid from the weights")
    }

    func testSaveShowsTheZoneScreenOfTheNewSplit() {  // 저장 후 구역 화면
        openSplitEditor()
        send(down(.d, 40)); send(down(.d, 41))  // 1 2 3
        send(down(.returnKey, 50))
        send(down(.d, 51, .shift)); send(down(.digit1, 52))  // 1 1 3
        send(down(.returnKey, 60))
        let effects = fx(down(.space, 70))
        let grid = try! PresetGrid(name: "custom-z", rows: ["1 1 3"])
        XCTAssertEqual(effects, [.saveSplit(.z, grid), .showZones(.index(2), .z)])
        XCTAssertEqual(m.stage, .choosingZones(.index(2), .z))
        XCTAssertEqual(m.configuration.presets[.z], grid, "the session uses the new split at once")
        send(up(.space, 71))
        // place in the new split: zone 3
        XCTAssertEqual(fx(down(.digit3, 80)), [.preview(.index(2), .z, zones: [3], pending: [])])
        XCTAssertEqual(fx(up(.digit3, 81)), [.place(ZoneAddress(monitor: .index(2), preset: .z, zones: [3])), .endSession(.placed)])
        XCTAssertEqual(m.configuration.presets[.z], grid, "and keeps it after the session")
    }

    func testEscStepsBackThroughTheEditorAndDiscards() {  // esc 단계 뒤로
        openSplitEditor()
        send(down(.d, 40))
        send(down(.returnKey, 50))
        XCTAssertEqual(shownEditor(fx(down(.escape, 60)))?.stage, .size)
        XCTAssertEqual(m.stage, .editingSplit(.index(2), .z))
        XCTAssertEqual(fx(down(.escape, 70)), [.showPresets(.index(2))], "the first stage's esc leaves the editor")
        XCTAssertEqual(m.stage, .choosingPreset(.index(2)))
        XCTAssertNil(m.configuration.presets[.z], "nothing saved")
        XCTAssertEqual(fx(down(.escape, 80)), [.showObservation])
    }

    func testXClearsTheSlot() {  // x 지우기
        var c = ZonepadConfiguration.defaults
        c.presets[.z] = try! PresetGrid(name: "custom-z", rows: ["1 2"])
        c.presets[.w] = try! PresetGrid(name: "mine", rows: ["1"])
        m = InputMachine(configuration: c)
        openSplitEditor(.z)
        XCTAssertEqual(fx(down(.x, 40)), [.clearSplit(.z), .showPresets(.index(2))])
        XCTAssertNil(m.configuration.presets[.z], "a custom slot becomes empty")
        XCTAssertEqual(fx(down(.z, 50)), [.reject(.presetUnavailable)])
        send(down(.t, 60)); send(down(.w, 61))
        XCTAssertEqual(fx(down(.x, 70)), [.clearSplit(.w), .showPresets(.index(2))])
        XCTAssertEqual(m.configuration.presets[.w], DefaultPresets.all[.w], "one of the nine goes back to its default")
    }

    func testASlotConfigTomlFixesIsRefused() {
        var c = ZonepadConfiguration.defaults
        c.presetsInConfigFile = [.z]
        m = InputMachine(configuration: c)
        openNumbers()
        send(down(.digit2, 10)); send(down(.t, 20))
        XCTAssertEqual(fx(down(.z, 30)), [.reject(.fixedByConfigFile)])
        XCTAssertEqual(m.stage, .choosingSplitSlot(.index(2)))
    }

    func testCustomSlotsOnThePresetScreen() {  // 카드 4번째 줄: z x c are preset keys
        openNumbers()
        send(down(.digit2, 10))
        XCTAssertEqual(fx(down(.z, 20)), [.reject(.presetUnavailable)], "an empty slot")
        var c = ZonepadConfiguration.defaults
        c.hotswap.enabled = false  // keyUp-less sends, like the rest of this suite (keysHeld, spec §30)
        c.presets[.x] = try! PresetGrid(name: "custom-x", rows: ["1 2 2"])
        m = InputMachine(configuration: c)
        openNumbers()
        send(down(.digit2, 10))
        XCTAssertEqual(fx(down(.x, 20)), [.showZones(.index(2), .x)])
        // the preset cursor reaches the fourth row
        m = InputMachine(configuration: c)
        openNumbers()
        send(down(.digit2, 10))
        XCTAssertEqual(fx(down(.down, 20)), [.presetCursor(.index(2), .one)], "first arrow: the cursor on `1`")
        send(down(.right, 21)); send(down(.down, 22)); send(down(.down, 23))  // 2 → w → s
        XCTAssertEqual(fx(down(.down, 24)), [.presetCursor(.index(2), .x)], "the fourth row (z x c) under a s d")
        XCTAssertEqual(fx(down(.left, 26)), [.reject(.cursorAtEdge)], "z is empty: nothing to the left of x")
    }

    func testEditorsWaitLongerThanTheModalTimeout() {
        openSplitEditor()
        XCTAssertEqual(fx(.tick(at: 30 + 3_001)), [], "the 3 s timeout does not close an editor")
        XCTAssertEqual(fx(.tick(at: 30 + InputMachine.editorTimeoutMs)), [.endSession(.timedOut)])
    }

    func testEditorsAreRefusedDuringABatch() {
        openNumbers()
        send(down(.g, 10)); send(down(.digit1, 11)); send(down(.digit2, 12)); send(down(.space, 13))
        XCTAssertFalse(m.batch.isEmpty)
        ctx.monitorIDs = ["A", "B", "C"]
        XCTAssertEqual(fx(down(.r, 20)), [.reject(.unexpectedKey)])
        send(down(.digit2, 30))
        XCTAssertEqual(fx(down(.t, 40)), [.reject(.unexpectedKey)])
    }

    // MARK: - opened from the menu / CLI (idle)

    func testOpenSplitEditorFromIdle() {
        let effects = m.openSplitEditor(.z, monitor: .index(1), at: 0)
        XCTAssertEqual(effects, [.beginSession, .showSplitEditor(.index(1), .z, SplitEditor(existing: nil, name: "custom-z"))])
        XCTAssertEqual(m.stage, .editingSplit(.index(1), .z))
        XCTAssertEqual(fx(down(.escape, 10)), [.endSession(.cancelled)], "back from an editor opened outside a session ends it")
        XCTAssertEqual(m.openSplitEditor(nil, monitor: .index(1), at: 20), [.beginSession, .showSplitSlots(.index(1))])
        XCTAssertEqual(m.openSplitEditor(.z, monitor: .index(1), at: 30), [], "not while a session runs")
        XCTAssertEqual(fx(down(.escape, 40)), [.endSession(.cancelled)])
    }

    func testOpenMonitorOrderFromIdle() {
        var c = InputContext(monitorCount: 2)
        c.monitorIDs = ["A", "B"]
        XCTAssertEqual(m.openMonitorOrder(at: 0, context: c), [.beginSession, .showMonitorOrder(MonitorOrderEditor(ids: ["A", "B"]))])
        ctx = c
        XCTAssertEqual(fx(down(.digit2, 10)), [.showMonitorOrder({ var e = MonitorOrderEditor(ids: ["A", "B"]); e.press(2); return e }())])
        XCTAssertEqual(fx(down(.digit1, 20)), [.saveMonitorOrder(["B", "A"]), .endSession(.edited)])
    }

    // MARK: - order editor (§16.18)

    func testOrderInputSavesWhenEveryMonitorIsPressed() {  // 순서 입력
        openOrderEditor()
        XCTAssertEqual(m.stage, .orderingMonitors)
        var e = MonitorOrderEditor(ids: ["A", "B", "C"])
        e.press(3)
        XCTAssertEqual(fx(down(.digit3, 20)), [.showMonitorOrder(e)])
        XCTAssertEqual(fx(down(.digit3, 21)), [.reject(.unexpectedKey)], "pressed already")
        XCTAssertEqual(fx(down(.digit4, 22)), [.reject(.monitorOutOfRange(4))])
        send(down(.digit1, 30))
        XCTAssertEqual(fx(down(.digit2, 40)), [.saveMonitorOrder(["C", "A", "B"]), .showObservation])
        XCTAssertEqual(m.stage, .observing, "back to the monitor numbers, now in the new order")
        XCTAssertEqual(m.configuration.monitorOrder, .uuids(["C", "A", "B"]))
    }

    func testOrderUndoWithZAndDelete() {  // delete 되돌리기 (z left hand)
        openOrderEditor()
        send(down(.digit3, 20)); send(down(.digit1, 21))
        var e = MonitorOrderEditor(ids: ["A", "B", "C"])
        e.press(3)
        XCTAssertEqual(fx(down(.z, 30)), [.showMonitorOrder(e)])
        XCTAssertEqual(fx(down(.delete, 31)), [.showMonitorOrder(MonitorOrderEditor(ids: ["A", "B", "C"]))], "delete alias")
        XCTAssertEqual(fx(down(.z, 32)), [.reject(.unexpectedKey)], "nothing to undo")
        XCTAssertEqual(m.stage, .orderingMonitors)
    }

    func testOrderPartialInputAndConfirm() {  // 부분 입력 + return (space left hand)
        openOrderEditor()
        XCTAssertEqual(fx(down(.space, 20)), [.reject(.nothingSelected)])
        send(down(.digit2, 30))
        XCTAssertEqual(fx(down(.space, 40)), [.saveMonitorOrder(["B", "A", "C"]), .showObservation])
        send(down(.r, 45))  // the editor again, from the monitor numbers it went back to
        send(down(.digit3, 50))
        XCTAssertEqual(fx(down(.returnKey, 60)), [.saveMonitorOrder(["C", "A", "B"]), .showObservation], "return alias")
        XCTAssertEqual(m.configuration.monitorOrder, .uuids(["C", "A", "B"]))
    }

    func testOrderResetWithC() {  // reset
        var c = ZonepadConfiguration.defaults
        c.monitorOrder = .uuids(["B", "A"])
        c.monitorBaseOrder = .topToBottom
        m = InputMachine(configuration: c)
        openOrderEditor()
        send(down(.digit2, 20))
        XCTAssertEqual(fx(down(.c, 30)), [.resetMonitorOrder, .showObservation])
        XCTAssertEqual(m.configuration.monitorOrder, .topToBottom, "back to the base order")
    }

    func testOrderEscDiscards() {
        openOrderEditor()
        send(down(.digit2, 20))
        XCTAssertEqual(fx(down(.escape, 30)), [.showObservation])
        XCTAssertEqual(m.configuration.monitorOrder, .leftToRight)
    }

    func testOrderEditorRefusedWhenConfigTomlFixesTheOrder() {
        var c = ZonepadConfiguration.defaults
        c.monitorOrder = .uuids(["A"])
        c.monitorOrderInConfigFile = true
        m = InputMachine(configuration: c)
        ctx.monitorIDs = ["A", "B", "C"]
        openNumbers()
        XCTAssertEqual(fx(down(.r, 10)), [.reject(.fixedByConfigFile)])
        XCTAssertEqual(m.stage, .observing)
    }
}
