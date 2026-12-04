import XCTest
@testable import ZonepadCore

/// spec §17.8 ZP-55 multi-mapping: the machine side (part of InputMachineTests; own file for readability).
extension InputMachineTests {
    /// prefix @0 → `g` @10: the multi picker for `count` labelled windows.
    func openMulti(count: Int? = 10) {
        ctx.pickerWindowCount = count
        send(down(.tab, 0, .option))
        send(down(.g, 10))
    }

    /// Picks labels `keys` in order (starting at t = 20) and confirms with return.
    @discardableResult
    func pickBatch(_ keys: [PhysicalKey]) -> [InputEffect] {
        openMulti()
        for (i, k) in keys.enumerated() { send(down(k, 20 + i)); send(up(k, 20 + i)) }
        return fx(down(.returnKey, 40))
    }

    /// One zone key tapped at `t` on the shown zone screen.
    func zoneTap(_ k: PhysicalKey, _ t: Millis) -> [InputEffect] {
        send(down(k, t))
        return fx(up(k, t + 1))
    }

    func batchPlaced(_ zones: Set<Int>, monitor: MonitorChoice = .index(2), preset: PresetKey = .three) -> InputEffect {
        .assignBatchHead(ZoneAddress(monitor: monitor, preset: preset, zones: zones))
    }

    func testMultiKeyOpensPicker() {
        openMulti()
        XCTAssertEqual(m.stage, .choosingWindows(selected: []))
        // the effect side lists the windows; the session's capture is already done (the numbers were the first frame)
        send(down(.tab, 100, .option))
        XCTAssertEqual(m.stage, .choosingWindows(selected: []), "the prefix key is no label: the picker stays")
        m = InputMachine(configuration: ZonepadConfiguration.defaults.keysHeld)
        send(down(.tab, 200, .option))
        let r = send(down(.g, 210))
        XCTAssertTrue(r.swallow)
        XCTAssertEqual(r.effects, [.showMultiPicker])
        XCTAssertEqual(m.deadline, 210 + 3000)
        // configured key; `[multi] enabled = false` → no multi picker (the key is just an unexpected key)
        var c = ZonepadConfiguration.defaults
        c.keys.multi = .n
        m = InputMachine(configuration: c.keysHeld)
        send(down(.tab, 300, .option))
        XCTAssertEqual(fx(down(.g, 310)), [.reject(.unexpectedKey)])
        XCTAssertEqual(fx(down(.n, 320)), [.showMultiPicker])
        c.multi.enabled = false
        m = InputMachine(configuration: c.keysHeld)
        send(down(.tab, 400, .option))
        XCTAssertEqual(fx(down(.n, 410)), [.reject(.unexpectedKey)])
        // only on the monitor numbers: idle g passes through, g on the preset screen is no preset key
        m = InputMachine(configuration: ZonepadConfiguration.defaults.keysHeld)
        XCTAssertFalse(send(down(.g, 500)).swallow)
        send(down(.tab, 510, .option)); send(down(.digit2, 520))
        XCTAssertEqual(fx(down(.g, 530)), [.reject(.unexpectedKey)])
        // the old default m is no longer the multi key (2026-12-02: shortcuts sit under the left hand)
        send(down(.escape, 540))
        XCTAssertEqual(fx(down(.m, 550)), [.reject(.unexpectedKey)])
    }

    func testLabelTogglesAndRenumbers() {
        openMulti(count: 3)
        XCTAssertEqual(fx(down(.digit1, 20)), [.multiSelection([0])])
        XCTAssertEqual(fx(down(.digit3, 21)), [.multiSelection([0, 2])])
        XCTAssertEqual(fx(down(.digit2, 22)), [.multiSelection([0, 2, 1])])
        // pressing a picked label again drops it; later picks move up (order badges 1 2 …)
        XCTAssertEqual(fx(down(.digit1, 23)), [.multiSelection([2, 1])])
        XCTAssertEqual(m.stage, .choosingWindows(selected: [2, 1]))
        XCTAssertEqual(fx(down(.digit1, 24)), [.multiSelection([2, 1, 0])])
        // a label without a window and a key that is no label beep; the selection stays
        XCTAssertEqual(fx(down(.digit4, 25)), [.reject(.unexpectedKey)])
        XCTAssertEqual(fx(down(.y, 26)), [.reject(.unexpectedKey)])  // §20.1: space now confirms
        XCTAssertEqual(m.stage, .choosingWindows(selected: [2, 1, 0]))
        // key repeat never toggles
        XCTAssertEqual(fx(repeatDown(.digit1, 27)), [])
        XCTAssertEqual(m.stage, .choosingWindows(selected: [2, 1, 0]))
    }

    /// §20.2 stage A: a Mission Control thumbnail no listed window matched cannot join a batch.
    func testUnselectableLabelBeeps() {
        ctx.pickerUnselectable = [1]
        openMulti(count: 3)
        XCTAssertEqual(fx(down(.digit2, 20)), [.reject(.unexpectedKey)])
        XCTAssertEqual(fx(down(.digit1, 21)), [.multiSelection([0])])
        XCTAssertEqual(m.stage, .choosingWindows(selected: [0]))
    }

    func testReturnWithNoneBeeps() {
        openMulti()
        XCTAssertEqual(fx(down(.returnKey, 20)), [.reject(.nothingSelected)])
        XCTAssertEqual(m.stage, .choosingWindows(selected: []))
        // picking then dropping the only window leaves none again
        send(down(.digit1, 30)); send(down(.digit1, 31))
        XCTAssertEqual(fx(down(.returnKey, 40)), [.reject(.nothingSelected)])
        // esc = the session ends, the selection is dropped (§17.8, not one step back)
        send(down(.digit1, 50))
        XCTAssertEqual(fx(down(.escape, 60)), [.endSession(.cancelled)])
        XCTAssertTrue(m.batch.isEmpty)
        // no input: timeout like every stage
        openMulti()
        XCTAssertEqual(fx(.tick(at: 10 + 3000)), [.endSession(.timedOut)])
    }

    func testSingleSelectionIsNormalPlacement() {
        XCTAssertEqual(pickBatch([.digit2]), [.pickWindow(index: 1), .showObservation])
        XCTAssertEqual(m.stage, .observing)
        XCTAssertTrue(m.batch.isEmpty, "one window: no deck, the single flow")
        XCTAssertEqual(fx(down(.digit2, 50)), [.showPresets(.index(2))])
        XCTAssertEqual(fx(down(.digit3, 60)), [.showZones(.index(2), .three)])
        XCTAssertEqual(fx(down(.digit1, 70)), pv([1]))
        XCTAssertEqual(fx(up(.digit1, 80)), placed([1]))
    }

    func testFourWindowsPlacedInOrder() {
        // spec 실기: alt+tab m 1 2 q w return 2 3 1 2 q w (§16.24: the 4-way zones are 1 2 q w)
        XCTAssertEqual(pickBatch([.digit1, .digit2, .q, .w]), [.beginBatch([0, 1, 5, 6]), .showObservation])
        XCTAssertEqual(m.batch, [0, 1, 5, 6])
        XCTAssertEqual(m.stage, .observing)
        XCTAssertEqual(fx(down(.digit2, 50)), [.showPresets(.index(2))])
        XCTAssertEqual(fx(down(.digit3, 60)), [.batchState(remaining: [0, 1, 5, 6], filled: []), .showZones(.index(2), .three)])
        XCTAssertEqual(fx(down(.digit1, 70)), pv([1]))
        XCTAssertEqual(fx(up(.digit1, 71)),
                       [batchPlaced([1]), .batchState(remaining: [1, 5, 6], filled: [1]), .showZones(.index(2), .three)])
        XCTAssertEqual(m.stage, .choosingZones(.index(2), .three), "the same zone screen stays")
        XCTAssertEqual(m.deadline, 71 + 3000)
        // a merge places the next head over the enclosing rectangle (§16.11)
        XCTAssertEqual(zoneTap(.digit2, 80), [batchPlaced([2]), .batchState(remaining: [5, 6], filled: [1, 2]),
                                              .showZones(.index(2), .three)])
        XCTAssertEqual(zoneTap(.q, 90), [batchPlaced([4]), .batchState(remaining: [6], filled: [1, 2, 4]),
                                         .showZones(.index(2), .three)])
        // every key restarts the timeout while a batch runs, a rejected one too
        XCTAssertEqual(fx(down(.space, 100)), [.reject(.unexpectedKey)])
        XCTAssertEqual(m.deadline, 100 + 3000)
        XCTAssertEqual(zoneTap(.w, 110), [batchPlaced([5]), .commitBatch, .focusBatchFirst, .endSession(.placed)])
        XCTAssertEqual(m.stage, .idle)
        XCTAssertTrue(m.batch.isEmpty)
    }

    func testFilledZoneBeeps() {
        pickBatch([.digit1, .digit2, .digit3])
        send(down(.digit2, 50)); send(down(.digit3, 60))
        _ = zoneTap(.digit1, 70)
        XCTAssertEqual(m.filled, [1])
        // the filled zone never joins a gesture (like a locked one)
        XCTAssertEqual(fx(down(.digit1, 80)), [.reject(.zoneFilled(1))])
        XCTAssertEqual(fx(up(.digit1, 81)), [])
        XCTAssertEqual(m.batch, [1, 2])
        // a merge whose enclosing rectangle covers it is refused at the release; the zone screen is shown again
        send(down(.digit2, 90)); send(down(.q, 91))  // 2+q encloses the whole screen
        send(up(.q, 92))
        XCTAssertEqual(fx(up(.digit2, 93)), [.reject(.zoneFilled(1)), .showZones(.index(2), .three)])
        XCTAssertEqual(m.batch, [1, 2])
        // the tab / arrow cursor skips it; return on the cursor places the head
        XCTAssertEqual(fx(down(.tab, 100)), pv([2]))
        XCTAssertEqual(fx(down(.tab, 101, .shift)), pv([5]), "back from 2 wraps: 1 is filled")
        XCTAssertEqual(fx(down(.up, 102)), pv([2]))
        XCTAssertEqual(fx(down(.left, 103)), pv([4]), "1 (nearer) is filled: the diagonal q")
        XCTAssertEqual(fx(down(.returnKey, 104)),
                       [batchPlaced([4]), .batchState(remaining: [2], filled: [1, 4]), .showZones(.index(2), .three)])
    }

    func testAllowSameZone() {
        var c = ZonepadConfiguration.defaults
        c.multi.allowSameZone = true
        m = InputMachine(configuration: c.keysHeld)
        pickBatch([.digit1, .digit2, .digit3])
        send(down(.digit2, 50)); send(down(.digit2, 60))  // 2 = left / right halves
        XCTAssertEqual(zoneTap(.digit1, 70), [batchPlaced([1], preset: .two), .batchState(remaining: [1, 2], filled: [1]),
                                              .showZones(.index(2), .two)])
        XCTAssertEqual(zoneTap(.digit1, 80), [batchPlaced([1], preset: .two), .batchState(remaining: [2], filled: [1]),
                                              .showZones(.index(2), .two)], "stacked on the same zone")
        XCTAssertEqual(fx(down(.tab, 90)), [.preview(.index(2), .two, zones: [1], pending: [])], "the cursor does not skip it")
        XCTAssertEqual(zoneTap(.digit2, 100), [batchPlaced([2], preset: .two), .commitBatch, .focusBatchFirst, .endSession(.placed)])
    }

    func testSkipKeyDropsHead() {
        pickBatch([.digit1, .digit2, .digit3])
        send(down(.digit2, 50)); send(down(.digit3, 60))
        XCTAssertEqual(fx(down(.x, 70)), [.batchState(remaining: [1, 2], filled: []), .showZones(.index(2), .three)])
        XCTAssertEqual(zoneTap(.digit1, 80), [batchPlaced([1]), .batchState(remaining: [2], filled: [1]),
                                              .showZones(.index(2), .three)])
        // skipping the last window ends the batch; something was placed → focus the first selected window
        XCTAssertEqual(fx(down(.x, 90)), [.commitBatch, .focusBatchFirst, .endSession(.placed)])
        // nothing placed at all → cancelled, no focus change
        pickBatch([.digit1, .digit2])
        send(down(.digit2, 150)); send(down(.digit3, 160))
        send(down(.x, 170))
        XCTAssertEqual(fx(down(.x, 180)), [.endSession(.cancelled)])
        // outside a batch the skip key is no zone key
        enterZones()
        XCTAssertEqual(fx(down(.x, 200)), [.reject(.unexpectedKey)])
        // configured skip key; never while a zone key is held
        var c = ZonepadConfiguration.defaults
        c.multi.skipKey = .z
        m = InputMachine(configuration: c.keysHeld)
        pickBatch([.digit1, .digit2])
        send(down(.digit2, 250)); send(down(.digit3, 260))
        XCTAssertEqual(fx(down(.x, 270)), [.reject(.unexpectedKey)])
        send(down(.digit1, 280))
        XCTAssertEqual(fx(down(.z, 281)), [.reject(.unexpectedKey)], "a gesture is running")
        send(up(.digit1, 282))
        XCTAssertEqual(m.batch, [1])
    }

    func testOutOfZonesReturnsToPresets() {
        pickBatch([.digit1, .digit2, .q])
        send(down(.digit2, 50)); send(down(.digit2, 60))  // 2 = left / right halves
        _ = zoneTap(.digit1, 70)
        XCTAssertEqual(zoneTap(.digit2, 80), [batchPlaced([2], preset: .two), .batchState(remaining: [5], filled: [1, 2]),
                                              .reject(.noFreeZone), .showPresets(.index(2))])
        XCTAssertEqual(m.stage, .choosingPreset(.index(2)))
        // the same split again has no free zone: refused on the preset screen
        XCTAssertEqual(fx(down(.digit2, 90)), [.reject(.noFreeZone)])
        XCTAssertEqual(m.stage, .choosingPreset(.index(2)))
        // another split on that monitor has no zones filled *by key* on that screen; the zones the windows placed
        // earlier now cover arrive from the effect side as `batchCovered` (testBatchCoveredZonesCountAsFilled)
        XCTAssertEqual(fx(down(.digit3, 100)), [.batchState(remaining: [5], filled: []), .showZones(.index(2), .three)])
        // locked zones (pinned windows, §16.6) count too
        m = InputMachine(configuration: ZonepadConfiguration.defaults.keysHeld)
        pickBatch([.digit1, .digit2, .digit3])
        send(down(.digit2, 150)); send(down(.digit3, 160))
        ctx.locked = [2, 4, 5]
        XCTAssertEqual(zoneTap(.digit1, 170), [batchPlaced([1]), .batchState(remaining: [1, 2], filled: [1]),
                                               .reject(.noFreeZone), .showPresets(.index(2))])
    }

    func testEscKeepsRemainingBatch() {
        pickBatch([.digit1, .digit2, .q])
        send(down(.digit2, 50)); send(down(.digit3, 60))
        _ = zoneTap(.digit1, 70)
        XCTAssertEqual(fx(down(.escape, 80)), [.showPresets(.index(2))])
        XCTAssertEqual(m.batch, [1, 5], "already placed windows stay; the rest waits")
        XCTAssertEqual(fx(down(.escape, 90)), [.showObservation])
        XCTAssertEqual(m.batch, [1, 5])
        XCTAssertEqual(m.stage, .observing)
        // back on the same zone screen: the zone placed earlier is still filled
        send(down(.digit2, 100))
        XCTAssertEqual(fx(down(.digit3, 110)), [.batchState(remaining: [1, 5], filled: [1]), .showZones(.index(2), .three)])
        // esc on the numbers ends the session (first stage); the rest of the batch is dropped
        send(down(.escape, 120)); send(down(.escape, 130))
        XCTAssertEqual(fx(down(.escape, 140)), [.endSession(.cancelled)])
        XCTAssertTrue(m.batch.isEmpty)
    }

    func testContinueOnAnotherMonitor() {
        pickBatch([.digit1, .digit2, .q])
        send(down(.digit2, 50)); send(down(.digit3, 60))
        _ = zoneTap(.digit1, 70)
        send(down(.escape, 80)); send(down(.escape, 90))
        // `0` = the head's monitor, fixed as its number so the zone screen does not follow the next head
        ctx.currentMonitor = 3
        XCTAssertEqual(fx(down(.digit0, 100)), [.showPresets(.index(3))])
        send(down(.escape, 105))
        XCTAssertEqual(fx(down(.digit1, 110)), [.showPresets(.index(1))])
        XCTAssertEqual(fx(down(.digit2, 120)), [.batchState(remaining: [1, 5], filled: []), .showZones(.index(1), .two)])
        XCTAssertEqual(zoneTap(.digit1, 130), [batchPlaced([1], monitor: .index(1), preset: .two),
                                               .batchState(remaining: [5], filled: [1]), .showZones(.index(1), .two)])
        XCTAssertEqual(zoneTap(.digit2, 140), [batchPlaced([2], monitor: .index(1), preset: .two),
                                               .commitBatch, .focusBatchFirst, .endSession(.placed)])
        // the preset tab (recent split) and the wildcard tab work as in a single placement
        pickBatch([.digit1, .digit2])
        ctx.lastPreset = .w
        send(down(.digit2, 200))
        XCTAssertEqual(fx(down(.tab, 210)), [.batchState(remaining: [0, 1], filled: []), .showZones(.index(2), .w)])
    }

    func testLastPlacementEndsAndFocusesFirst() {
        // selection order = placement order: q was picked first, so it is the head and the one focused at the end
        XCTAssertEqual(pickBatch([.q, .digit1]), [.beginBatch([5, 0]), .showObservation])
        send(down(.digit1, 50)); send(down(.digit3, 60))
        XCTAssertEqual(zoneTap(.w, 70), [batchPlaced([5], monitor: .index(1)), .batchState(remaining: [0], filled: [5]),
                                         .showZones(.index(1), .three)])
        // the last one through the cursor + return
        send(down(.tab, 80))
        XCTAssertEqual(fx(down(.returnKey, 90)), [batchPlaced([1], monitor: .index(1)), .commitBatch, .focusBatchFirst, .endSession(.placed)])
        XCTAssertEqual(m.stage, .idle)
        XCTAssertNil(m.deadline)
        // the effect side found every remaining window closed: the batch ends at once
        pickBatch([.digit1, .digit2, .digit3])
        send(down(.digit2, 150)); send(down(.digit3, 160))
        _ = zoneTap(.digit1, 170)
        XCTAssertEqual(m.dropFromBatch([2]), [.batchState(remaining: [1], filled: [1]), .showZones(.index(2), .three)])
        XCTAssertEqual(m.dropFromBatch([7]), [], "not in the batch: nothing changes")
        XCTAssertEqual(m.dropFromBatch([1]), [.commitBatch, .focusBatchFirst, .endSession(.placed)])
        XCTAssertEqual(m.stage, .idle)
    }

    /// Review fix round 1: zones of the shown screen that windows placed earlier in this batch cover (their pins,
    /// on another split or monitor screen) behave like filled zones: refused, skipped by the cursor, not free.
    func testBatchCoveredZonesCountAsFilled() {
        pickBatch([.digit1, .digit2, .digit3])
        send(down(.digit2, 50)); send(down(.digit3, 60))
        ctx.batchCovered = [1, 4]  // e.g. the left half placed on split 2 before (1 and q)
        XCTAssertEqual(fx(down(.digit1, 70)), [.reject(.zoneFilled(1))])
        send(up(.digit1, 71))
        XCTAssertEqual(fx(down(.tab, 80)), pv([2]), "the cursor skips the covered zones")
        // 2+w (the right column) is free: placed; then 1 q covered and 2 w filled leave no zone → preset screen
        send(down(.digit2, 90)); send(down(.w, 91)); send(up(.w, 92))
        XCTAssertEqual(fx(up(.digit2, 93)), [batchPlaced([2, 5]), .batchState(remaining: [1, 2], filled: [2, 5]),
                                             .reject(.noFreeZone), .showPresets(.index(2))])
        // a merge of two free keys whose rectangle takes a covered zone is refused at the release
        m = InputMachine(configuration: ZonepadConfiguration.defaults.keysHeld)
        pickBatch([.digit1, .digit2, .digit3])
        send(down(.digit2, 150)); send(down(.digit3, 160))
        ctx.batchCovered = [1]
        send(down(.digit2, 170)); send(down(.q, 171)); send(up(.q, 172))
        XCTAssertEqual(fx(up(.digit2, 173)), [.reject(.zoneFilled(1)), .showZones(.index(2), .three)],
                       "2+q encloses the covered 1")
        XCTAssertEqual(m.batch, [0, 1, 2])
        // allow_same_zone lifts it
        var c = ZonepadConfiguration.defaults
        c.multi.allowSameZone = true
        m = InputMachine(configuration: c.keysHeld)
        pickBatch([.digit1, .digit2])
        send(down(.digit2, 250)); send(down(.digit3, 260))
        XCTAssertEqual(ctx.batchCovered, [1])
        XCTAssertEqual(zoneTap(.digit1, 270), [batchPlaced([1]), .batchState(remaining: [1], filled: [1]),
                                               .showZones(.index(2), .three)])
    }

    /// §16.22 ZP-59 해석 B: with `target_fullscreen = "refuse"` a head aimed at a monitor the effect side reads as
    /// showing a full-screen app is refused and stays the head of the deck; another monitor still takes it. With
    /// `exit` (default) the machine places as before (the service pops the full-screen app out).
    func testRefusedFullScreenMonitorKeepsHeadInDeck() {
        var c = ZonepadConfiguration.defaults
        c.targetFullScreen = .refuse
        m = InputMachine(configuration: c.keysHeld)
        ctx.fullScreenMonitors = [2]
        pickBatch([.digit1, .digit2])
        send(down(.digit2, 50)); send(down(.digit3, 60))
        XCTAssertEqual(zoneTap(.digit1, 70), [.reject(.targetFullScreen(2)), .showZones(.index(2), .three)])
        XCTAssertEqual(m.batch, [0, 1], "the head stays in the deck")
        XCTAssertEqual(m.filled, [], "nothing filled")
        XCTAssertEqual(m.stage, .choosingZones(.index(2), .three))
        // `0` resolves to the head's monitor
        send(down(.escape, 80)); send(down(.escape, 90))
        ctx.currentMonitor = 2
        send(down(.digit0, 100))
        XCTAssertEqual(m.stage, .choosingPreset(.index(2)), "in a batch `0` is the head's monitor number")
        send(down(.escape, 105)); send(down(.digit3, 110)); send(down(.digit3, 120))
        XCTAssertEqual(zoneTap(.digit1, 130), [batchPlaced([1], monitor: .index(3)), .batchState(remaining: [1], filled: [1]),
                                               .showZones(.index(3), .three)])
        // exit (default): the same context places
        m = InputMachine(configuration: ZonepadConfiguration.defaults.keysHeld)
        pickBatch([.digit1, .digit2])
        send(down(.digit2, 250)); send(down(.digit3, 260))
        XCTAssertEqual(zoneTap(.digit1, 270), [batchPlaced([1]), .batchState(remaining: [1], filled: [1]),
                                               .showZones(.index(2), .three)])
    }

    /// §17.8 (2026-12-03 사용자 지시): a zone key only sets the head's place — the windows move together at the end.
    /// Nothing is placed while places are set; the last place gives one `.commitBatch` (all windows at once).
    func testPlacesAreSetThenCommittedTogether() {
        pickBatch([.digit1, .digit2, .q])
        send(down(.digit2, 50)); send(down(.digit3, 60))
        let first = zoneTap(.digit1, 70)
        XCTAssertFalse(first.contains(.commitBatch), "the first place moves nothing")
        XCTAssertFalse(first.contains { if case .place = $0 { return true }; return false })
        let second = zoneTap(.digit2, 80)
        XCTAssertFalse(second.contains(.commitBatch))
        let last = zoneTap(.q, 90)
        XCTAssertEqual(last, [batchPlaced([4]), .commitBatch, .focusBatchFirst, .endSession(.placed)])
        XCTAssertEqual(last.filter { $0 == .commitBatch }.count, 1, "one commit for every window")
    }

    /// §17.8 (2026-12-03): the finish key (`[multi] finish_key`, default `f`) moves the windows placed so far and ends,
    /// on the zone screen and on the preset screen; with nothing placed it beeps; never while a zone key is held.
    func testFinishKeyCommitsWhatWasPlaced() {
        XCTAssertEqual(ZonepadConfiguration.defaults.multi.finishKey, .f)
        pickBatch([.digit1, .digit2, .q])
        send(down(.digit2, 50)); send(down(.digit3, 60))
        XCTAssertEqual(fx(down(.f, 70)), [.reject(.nothingSelected)], "nothing placed yet")
        XCTAssertEqual(m.stage, .choosingZones(.index(2), .three))
        _ = zoneTap(.digit1, 80)
        send(down(.digit2, 90))
        XCTAssertEqual(fx(down(.f, 91)), [.reject(.unexpectedKey)], "a zone key is held")
        send(up(.digit2, 92))  // window 2 → zone 2
        XCTAssertEqual(fx(down(.f, 100)), [.commitBatch, .focusBatchFirst, .endSession(.placed)])
        XCTAssertEqual(m.stage, .idle)
        XCTAssertTrue(m.batch.isEmpty)
        // on the preset screen too (after esc, or a full screen sent back there)
        pickBatch([.digit1, .digit2, .q])
        send(down(.digit2, 150)); send(down(.digit3, 160))
        _ = zoneTap(.digit1, 170)
        XCTAssertEqual(fx(down(.escape, 180)), [.showPresets(.index(2))])
        XCTAssertEqual(fx(down(.f, 190)), [.commitBatch, .focusBatchFirst, .endSession(.placed)])
        // outside a batch `f` is no key of the zone screen
        enterZones()
        XCTAssertEqual(fx(down(.f, 200)), [.reject(.unexpectedKey)])
        // configured
        var c = ZonepadConfiguration.defaults
        c.multi.finishKey = .v
        m = InputMachine(configuration: c.keysHeld)
        pickBatch([.digit1, .digit2])
        send(down(.digit2, 250)); send(down(.digit3, 260))
        _ = zoneTap(.digit1, 270)
        XCTAssertEqual(fx(down(.f, 280)), [.reject(.unexpectedKey)])
        XCTAssertEqual(fx(down(.v, 290)), [.commitBatch, .focusBatchFirst, .endSession(.placed)])
    }

    /// §17.8 (2026-12-03): cancelling the session (the last esc, the timeout) drops every place set — no commit.
    func testCancelDropsPlaces() {
        pickBatch([.digit1, .digit2, .q])
        send(down(.digit2, 50)); send(down(.digit3, 60))
        _ = zoneTap(.digit1, 70)
        send(down(.escape, 80)); send(down(.escape, 90))
        XCTAssertEqual(fx(down(.escape, 100)), [.endSession(.cancelled)])
        // the timeout
        pickBatch([.digit1, .digit2, .q])
        send(down(.digit2, 150)); send(down(.digit3, 160))
        _ = zoneTap(.digit1, 170)
        XCTAssertEqual(fx(.tick(at: 171 + 3000)), [.endSession(.timedOut)])
        XCTAssertTrue(m.batch.isEmpty)
    }

    /// §17.8 (2026-12-03): places set on two monitors stay set and move in the same single commit.
    func testPlacesOnTwoMonitorsCommitOnce() {
        pickBatch([.digit1, .digit2, .q])
        send(down(.digit2, 50)); send(down(.digit3, 60))
        let a = zoneTap(.digit1, 70)
        XCTAssertEqual(a.first, batchPlaced([1]))
        send(down(.escape, 80)); send(down(.escape, 90))
        send(down(.digit1, 100)); send(down(.digit2, 110))
        XCTAssertEqual(zoneTap(.digit1, 120), [batchPlaced([1], monitor: .index(1), preset: .two),
                                               .batchState(remaining: [5], filled: [1]), .showZones(.index(1), .two)])
        XCTAssertEqual(zoneTap(.digit2, 130), [batchPlaced([2], monitor: .index(1), preset: .two),
                                               .commitBatch, .focusBatchFirst, .endSession(.placed)])
    }
}
