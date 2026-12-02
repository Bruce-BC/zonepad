import XCTest
@testable import ZonepadCore

final class InputMachineTests: XCTestCase {
    // XCTest makes a fresh instance per test method, so each test starts idle.
    var m = InputMachine(configuration: .defaults)
    var ctx = InputContext(monitorCount: 3)

    func down(_ k: PhysicalKey, _ t: Millis, _ mods: Modifiers = []) -> InputEvent {
        .keyDown(KeyStroke(key: k, modifiers: mods), at: t)
    }
    func repeatDown(_ k: PhysicalKey, _ t: Millis, _ mods: Modifiers = []) -> InputEvent {
        .keyDown(KeyStroke(key: k, modifiers: mods, isRepeat: true), at: t)
    }
    func up(_ k: PhysicalKey, _ t: Millis) -> InputEvent { .keyUp(k, at: t) }
    @discardableResult func send(_ e: InputEvent) -> InputResult { m.handle(e, context: ctx) }
    func fx(_ e: InputEvent) -> [InputEffect] { send(e).effects }

    /// prefix @0, monitor key @1, preset key @2 → zone stage entered at t=2 (deadline 3002).
    func enterZones(preset: PhysicalKey = .digit3, monitor: PhysicalKey = .digit2) {
        send(down(.tab, 0, .option))
        send(down(monitor, 1, .option))
        send(down(preset, 2))
    }
    func pv(_ zones: Set<Int>, _ pending: Set<Int> = [], monitor: MonitorChoice = .index(2), preset: PresetKey = .three) -> [InputEffect] {
        [.preview(monitor, preset, zones: zones, pending: pending)]
    }
    func placed(_ zones: Set<Int>, monitor: MonitorChoice = .index(2), preset: PresetKey = .three) -> [InputEffect] {
        [.place(ZoneAddress(monitor: monitor, preset: preset, zones: zones)), .endSession(.placed)]
    }

    // MARK: - brief tests

    func testFullFourStepFlowPlacesQuadZone1() {
        legacy()  // silent armed stage (show_on_prefix = false)
        XCTAssertEqual(m.handle(down(.tab, 0, .option), monitorCount: 3).effects, [.beginSession])
        XCTAssertEqual(m.handle(down(.digit2, 10, .option), monitorCount: 3).effects, [.showPresets(.index(2))])
        XCTAssertEqual(m.handle(down(.digit3, 20), monitorCount: 3).effects, [.showZones(.index(2), .three)])
        XCTAssertEqual(m.handle(down(.digit1, 30), monitorCount: 3).effects, [.preview(.index(2), .three, zones: [1], pending: [])])
        XCTAssertEqual(m.handle(.keyUp(.digit1, at: 40), monitorCount: 3).effects, [.place(ZoneAddress(monitor: .index(2), preset: .three, zones: [1])), .endSession(.placed)])
        XCTAssertEqual(m.stage, .idle)
    }

    func testDoublePrefixShowsObservationThenMonitor() {
        legacy()  // silent armed stage (show_on_prefix = false)
        XCTAssertEqual(fx(down(.tab, 0, .option)), [.beginSession])
        XCTAssertEqual(m.stage, .armed)
        XCTAssertEqual(fx(down(.tab, 10, .option)), [.showObservation])
        XCTAssertEqual(m.stage, .observing)
        // §16.3: tab on the monitor numbers now cycles favourites (none here)
        let again = send(down(.tab, 15, .option))
        XCTAssertTrue(again.swallow)
        XCTAssertEqual(again.effects, [.reject(.noFavorites)])
        XCTAssertEqual(m.stage, .observing)
        XCTAssertEqual(fx(down(.digit1, 20)), [.showPresets(.index(1))])
        XCTAssertEqual(m.stage, .choosingPreset(.index(1)))
    }

    func testZeroMeansCurrentMonitor() {
        send(down(.tab, 0, .option))
        XCTAssertEqual(fx(down(.digit0, 10)), [.showPresets(.current)])
        XCTAssertEqual(m.stage, .choosingPreset(.current))
    }

    func testMonitorOutOfRangeRejectedAndStageKept() {
        legacy()  // silent armed stage (show_on_prefix = false)
        send(down(.tab, 0, .option))
        let r = send(down(.digit4, 10))
        XCTAssertEqual(r.effects, [.reject(.monitorOutOfRange(4))])
        XCTAssertTrue(r.swallow)
        XCTAssertEqual(m.stage, .armed)
    }

    func testAnchorPreviewMapsAndUnmaps() {  // §5.4 table, quad, anchor 1
        enterZones()
        XCTAssertEqual(fx(down(.digit1, 10)), pv([1]))
        XCTAssertEqual(fx(down(.digit2, 20)), pv([1, 2]))
        XCTAssertEqual(fx(up(.digit2, 30)), pv([1]))
        XCTAssertEqual(fx(down(.digit3, 40)), pv([1, 3]))
        // 1+2+3 is not a rectangle on the way to "all": last valid shape (1+3) stays, 2 is pending.
        XCTAssertEqual(fx(down(.digit2, 50)), pv([1, 3], [2]))
        XCTAssertEqual(fx(down(.digit4, 60)), pv([1, 2, 3, 4]))
        XCTAssertEqual(m.stage, .choosingZones(.index(2), .three))
        // release all within the grace window, anchor last
        XCTAssertEqual(fx(up(.digit2, 300)), pv([1, 3], [4]))
        XCTAssertEqual(fx(up(.digit3, 301)), pv([1], [4]))
        XCTAssertEqual(fx(up(.digit4, 302)), pv([1]))
        XCTAssertEqual(fx(up(.digit1, 303)), placed([1, 2, 3, 4]))
        XCTAssertEqual(m.stage, .idle)
    }

    func testNonRectangleKeepsLastValidPreview() {
        enterZones()
        XCTAssertEqual(fx(down(.digit1, 10)), pv([1]))
        XCTAssertEqual(fx(down(.digit4, 20)), pv([1], [4]))
        XCTAssertEqual(fx(up(.digit4, 30)), pv([1]))
        XCTAssertEqual(fx(up(.digit1, 40)), [.reject(.notRectangle([1, 4])), .showZones(.index(2), .three)])
        XCTAssertEqual(m.stage, .choosingZones(.index(2), .three))
        XCTAssertEqual(m.deadline, 40 + 3000)
        // a fresh gesture follows: the new first key is the anchor
        XCTAssertEqual(fx(down(.digit2, 100)), pv([2]))
        XCTAssertEqual(fx(up(.digit2, 110)), placed([2]))
    }

    func testNonRectangleNearlySimultaneousReleaseRejected() {
        enterZones()
        XCTAssertEqual(fx(down(.digit1, 10)), pv([1]))
        XCTAssertEqual(fx(down(.digit4, 20)), pv([1], [4]))
        XCTAssertEqual(fx(up(.digit4, 30)), pv([1]))
        XCTAssertEqual(fx(up(.digit1, 31)), [.reject(.notRectangle([1, 4])), .showZones(.index(2), .three)])
        XCTAssertEqual(m.stage, .choosingZones(.index(2), .three))
        XCTAssertEqual(m.deadline, 31 + 3000)
    }

    func testReleaseGraceKeepsNearlySimultaneousKeys() {
        enterZones()
        XCTAssertEqual(fx(down(.digit1, 10)), pv([1]))
        XCTAssertEqual(fx(down(.digit2, 15)), pv([1, 2]))
        XCTAssertEqual(fx(up(.digit2, 110)), pv([1]))
        XCTAssertEqual(fx(up(.digit1, 160)), placed([1, 2]))  // 50 ms ≤ 80 ms
    }

    func testReleaseGraceBoundaryIsInclusive() {
        enterZones()
        send(down(.digit1, 10))
        send(down(.digit2, 15))
        send(up(.digit2, 110))
        XCTAssertEqual(fx(up(.digit1, 190)), placed([1, 2]))  // exactly 80 ms
    }

    func testReleaseOutsideGraceDropsKey() {
        enterZones()
        send(down(.digit1, 10))
        send(down(.digit2, 15))
        XCTAssertEqual(fx(up(.digit2, 110)), pv([1]))
        XCTAssertEqual(fx(up(.digit1, 210)), placed([1]))  // 100 ms > 80 ms
    }

    func testAnchorReleasedFirstDecidesThenWaitsForRest() {
        enterZones()
        send(down(.digit1, 10))
        send(down(.digit2, 20))
        let anchorUp = send(up(.digit1, 30))
        XCTAssertTrue(anchorUp.swallow)
        XCTAssertEqual(anchorUp.effects, [])
        XCTAssertEqual(m.stage, .choosingZones(.index(2), .three))
        XCTAssertNil(m.deadline)
        let last = fx(up(.digit2, 500))
        XCTAssertEqual(last, placed([1, 2]))
        XCTAssertEqual(m.stage, .idle)
    }

    func testKeysPressedAfterDecisionAreIgnored() {
        enterZones()
        send(down(.digit1, 10))
        send(down(.digit2, 20))
        XCTAssertEqual(fx(up(.digit1, 30)), [])
        XCTAssertEqual(fx(down(.digit3, 40)), [])
        XCTAssertEqual(fx(up(.digit2, 50)), [])  // 3 is still held
        XCTAssertEqual(fx(up(.digit3, 60)), placed([1, 2]))
    }

    func testSixthsBigCell() {
        enterZones(preset: .q)
        XCTAssertEqual(fx(down(.digit1, 10)), pv([1], preset: .q))
        XCTAssertEqual(fx(down(.digit2, 20)), pv([1, 2], preset: .q))
        XCTAssertEqual(fx(down(.digit3, 30)), pv([1, 2], [3], preset: .q))
        XCTAssertEqual(fx(down(.digit4, 40)), pv([1, 2, 3, 4], preset: .q))
        XCTAssertEqual(fx(up(.digit1, 100)), [])
        XCTAssertEqual(fx(up(.digit2, 101)), [])
        XCTAssertEqual(fx(up(.digit3, 102)), [])
        XCTAssertEqual(fx(up(.digit4, 103)), placed([1, 2, 3, 4], preset: .q))
    }

    func testZoneNotInPresetRejected() {
        enterZones(preset: .digit2)
        let r = send(down(.digit3, 10))
        XCTAssertTrue(r.swallow)
        XCTAssertEqual(r.effects, [.reject(.zoneNotInPreset(3))])
        XCTAssertEqual(m.stage, .choosingZones(.index(2), .two))
        let rUp = send(up(.digit3, 15))
        XCTAssertTrue(rUp.swallow)
        XCTAssertEqual(rUp.effects, [])
        // while an anchor is held: rejected, gesture unchanged, keyUp swallowed
        XCTAssertEqual(fx(down(.digit1, 20)), pv([1], preset: .two))
        XCTAssertEqual(fx(down(.digit3, 30)), [.reject(.zoneNotInPreset(3))])
        let held = send(up(.digit3, 40))
        XCTAssertTrue(held.swallow)
        XCTAssertEqual(held.effects, [])
        XCTAssertEqual(fx(up(.digit1, 50)), placed([1], preset: .two))
    }

    func testEscapeWhileHoldingCancels() {
        enterZones()
        XCTAssertEqual(fx(down(.digit1, 10)), pv([1]))
        XCTAssertEqual(fx(down(.escape, 20)), [.endSession(.cancelled)])
        XCTAssertEqual(m.stage, .idle)
        XCTAssertNil(m.deadline)
        let r = send(up(.digit1, 30))
        XCTAssertTrue(r.swallow)
        XCTAssertEqual(r.effects, [])
        XCTAssertTrue(send(up(.escape, 40)).swallow)
    }

    func testBackspaceStepsBack() {
        enterZones()
        XCTAssertEqual(fx(down(.delete, 10)), [.showPresets(.index(2))])
        XCTAssertEqual(m.stage, .choosingPreset(.index(2)))
        XCTAssertEqual(m.deadline, 10 + 3000)
        let toArmed = send(down(.delete, 20))
        XCTAssertTrue(toArmed.swallow)
        XCTAssertEqual(toArmed.effects, [.hideOverlay])
        XCTAssertEqual(m.stage, .armed)
        XCTAssertEqual(fx(down(.delete, 30)), [.endSession(.cancelled)])
        XCTAssertEqual(m.stage, .idle)
    }

    func testBackspaceFromObservationReturnsToArmed() {
        send(down(.tab, 0, .option))
        send(down(.tab, 10, .option))
        XCTAssertEqual(fx(down(.delete, 20)), [.hideOverlay])
        XCTAssertEqual(m.stage, .armed)
        XCTAssertEqual(m.deadline, 20 + 3000)
    }

    func testBackspaceWhileHoldingZoneDropsGesture() {
        enterZones()
        send(down(.digit1, 10))
        XCTAssertEqual(fx(down(.delete, 20)), [.showPresets(.index(2))])
        let r = send(up(.digit1, 30))
        XCTAssertTrue(r.swallow)
        XCTAssertEqual(r.effects, [])
        XCTAssertEqual(m.stage, .choosingPreset(.index(2)))
    }

    func testTimeoutFromStageEntryNotExtendedByRejects() {
        legacy()  // silent armed stage (show_on_prefix = false)
        send(down(.tab, 0, .option))
        XCTAssertEqual(m.deadline, 3000)
        XCTAssertEqual(fx(down(.x, 2000)), [.reject(.unexpectedKey)])
        XCTAssertEqual(m.deadline, 3000)
        XCTAssertEqual(fx(.tick(at: 2999)), [])
        XCTAssertEqual(m.stage, .armed)
        let r = send(.tick(at: 3000))
        XCTAssertEqual(r.effects, [.endSession(.timedOut)])
        XCTAssertEqual(m.stage, .idle)
        XCTAssertNil(m.deadline)
        XCTAssertEqual(fx(.tick(at: 9000)), [])
    }

    func testStageEntryRestartsTimeout() {
        send(down(.tab, 0, .option))
        send(down(.digit2, 1000))
        XCTAssertEqual(m.deadline, 4000)
        XCTAssertEqual(fx(.tick(at: 3500)), [])
        XCTAssertEqual(fx(.tick(at: 4000)), [.endSession(.timedOut)])
    }

    func testNoTimeoutWhileZoneKeyHeld() {
        enterZones()
        XCTAssertEqual(m.deadline, 3002)
        send(down(.digit1, 100))
        XCTAssertNil(m.deadline)
        XCTAssertEqual(fx(.tick(at: 10_000)), [])
        XCTAssertEqual(m.stage, .choosingZones(.index(2), .three))
        XCTAssertEqual(fx(up(.digit1, 10_010)), placed([1]))
    }

    func testAutoRepeatDoesNotChangeAnchor() {
        enterZones()
        XCTAssertEqual(fx(down(.digit1, 10)), pv([1]))
        let rep = send(repeatDown(.digit1, 20))
        XCTAssertTrue(rep.swallow)
        XCTAssertEqual(rep.effects, [])
        XCTAssertEqual(fx(down(.digit2, 30)), pv([1, 2]))
        XCTAssertEqual(fx(repeatDown(.digit2, 40)), [])
        XCTAssertEqual(fx(up(.digit2, 200)), pv([1]))
        XCTAssertEqual(fx(up(.digit1, 300)), placed([1]))  // 100 ms after 2 went up: outside the grace
    }

    func testAutoRepeatOfPrefixDoesNotAdvance() {
        legacy()  // silent armed stage (show_on_prefix = false)
        send(down(.tab, 0, .option))
        let rep = send(repeatDown(.tab, 400, .option))
        XCTAssertTrue(rep.swallow)
        XCTAssertEqual(rep.effects, [])
        XCTAssertEqual(m.stage, .armed)
    }

    func testKeyUpAfterSessionEndIsSwallowed() {
        send(down(.tab, 0, .option))
        XCTAssertEqual(fx(down(.escape, 10)), [.endSession(.cancelled)])
        XCTAssertEqual(m.stage, .idle)
        XCTAssertTrue(send(up(.escape, 15)).swallow)
        let tabUp = send(up(.tab, 20))
        XCTAssertTrue(tabUp.swallow)
        XCTAssertEqual(tabUp.effects, [])
        // only once per swallowed keyDown; unrelated keyUps pass through
        XCTAssertFalse(send(up(.tab, 30)).swallow)
        XCTAssertFalse(send(up(.x, 40)).swallow)
    }

    func testResetKeepsSwallowedKeysSoTheirKeyUpsAreSwallowed() {
        send(down(.tab, 0, .option))
        send(down(.digit2, 5))
        m.reset(configuration: .defaults)
        XCTAssertEqual(m.stage, .idle)
        XCTAssertNil(m.deadline)
        XCTAssertTrue(send(up(.tab, 10)).swallow, "orphan keyUp of the swallowed prefix")
        XCTAssertTrue(send(up(.digit2, 12)).swallow, "orphan keyUp of a swallowed modal key")
        XCTAssertFalse(send(up(.tab, 14)).swallow, "only once")
    }

    func testFreshKeyDownForgetsAKeyUpThatWasLost() {
        send(down(.tab, 0, .option))
        m.reset(configuration: .defaults)  // the tab keyUp was lost while the tap was disabled
        XCTAssertFalse(send(down(.tab, 50)).swallow, "plain tab passes")
        XCTAssertFalse(send(up(.tab, 60)).swallow, "and so does its keyUp")
    }

    func testCancelEndsSessionAndKeepsSwallowedKeys() {
        XCTAssertEqual(m.cancel(), [], "idle: nothing to cancel")
        send(down(.tab, 0, .option))
        send(down(.digit0, 5))
        XCTAssertEqual(m.stage, .choosingPreset(.current))
        XCTAssertEqual(m.cancel(), [.endSession(.cancelled)])
        XCTAssertEqual(m.stage, .idle)
        XCTAssertNil(m.deadline)
        XCTAssertTrue(send(up(.digit0, 8)).swallow)
        XCTAssertFalse(send(down(.q, 9)).swallow, "idle again: preset keys pass")
    }

    func testModalKeyUpOfKeyPressedBeforeSessionPassesThrough() {
        legacy()  // silent armed stage (show_on_prefix = false)
        XCTAssertFalse(send(down(.x, 0)).swallow)
        send(down(.tab, 5, .option))
        let r = send(up(.x, 10))
        XCTAssertFalse(r.swallow)
        XCTAssertEqual(r.effects, [])
        XCTAssertEqual(m.stage, .armed)
    }

    func testIdleAutoRepeatOfFocusChordStaysSwallowed() {
        XCTAssertEqual(fx(down(.h, 0, .option)), [.focus(.west)])
        let rep = send(repeatDown(.h, 400, .option))
        XCTAssertTrue(rep.swallow)
        XCTAssertEqual(rep.effects, [])
        XCTAssertTrue(send(up(.h, 450)).swallow)
    }

    func testIdleFocusChordAndPassThrough() {
        let f = send(down(.h, 0, .option))
        XCTAssertTrue(f.swallow)
        XCTAssertEqual(f.effects, [.focus(.west)])
        XCTAssertTrue(send(up(.h, 5)).swallow)
        XCTAssertEqual(fx(down(.l, 6, .option)), [.focus(.east)])
        XCTAssertEqual(m.stage, .idle)
        let plain = send(down(.h, 10))
        XCTAssertFalse(plain.swallow)
        XCTAssertEqual(plain.effects, [])
        XCTAssertFalse(send(up(.h, 15)).swallow)
        // the prefix key without its modifier is not the prefix
        let bareTab = send(down(.tab, 20))
        XCTAssertFalse(bareTab.swallow)
        XCTAssertEqual(m.stage, .idle)
    }

    func testUnavailablePresetRejected() {
        var c = ZonepadConfiguration.defaults
        c.presets[.q] = nil
        m = InputMachine(configuration: c)
        send(down(.tab, 0, .option))
        send(down(.digit1, 10))
        let r = send(down(.q, 20))
        XCTAssertTrue(r.swallow)
        XCTAssertEqual(r.effects, [.reject(.presetUnavailable)])
        XCTAssertEqual(m.stage, .choosingPreset(.index(1)))
        XCTAssertEqual(m.deadline, 10 + 3000)
    }

    func testReturnOnPresetStageFocusesMonitor() {
        send(down(.tab, 0, .option))
        send(down(.digit2, 10))
        XCTAssertEqual(fx(down(.returnKey, 20)), [.focusMonitor(.index(2)), .endSession(.focusedMonitor)])
        XCTAssertEqual(m.stage, .idle)
    }

    // MARK: - configuration updates

    func testConfigurationUpdateAppliesImmediatelyWhenIdle() {
        var c = ZonepadConfiguration.defaults
        c.modalTimeoutMs = 5000
        m.updateConfiguration(c)
        XCTAssertEqual(m.configuration, c)
        send(down(.tab, 0, .option))
        XCTAssertEqual(m.deadline, 5000)
    }

    func testConfigurationUpdateMidGestureIsDeferredUntilSessionEnds() {
        enterZones(preset: .q)
        XCTAssertEqual(fx(down(.digit1, 10)), pv([1], preset: .q))
        var c = ZonepadConfiguration.defaults
        c.presets[.q] = nil
        c.modalTimeoutMs = 5000
        m.updateConfiguration(c)
        XCTAssertEqual(m.configuration, .defaults)
        // the gesture completes with the old preset
        XCTAssertEqual(fx(down(.digit2, 20)), pv([1, 2], preset: .q))
        XCTAssertEqual(fx(up(.digit1, 30)), [])
        XCTAssertEqual(fx(up(.digit2, 31)), placed([1, 2], preset: .q))
        XCTAssertEqual(m.configuration, c)
        // the next session uses the new configuration
        send(down(.tab, 100, .option))
        XCTAssertEqual(m.deadline, 5100)
        send(down(.digit1, 110))
        XCTAssertEqual(fx(down(.q, 120)), [.reject(.presetUnavailable)])
    }

    func testDeferredConfigurationAppliesOnCancel() {
        send(down(.tab, 0, .option))
        var c = ZonepadConfiguration.defaults
        c.modalTimeoutMs = 7000
        m.updateConfiguration(c)
        XCTAssertEqual(m.configuration, .defaults)
        XCTAssertEqual(fx(down(.escape, 10)), [.endSession(.cancelled)])
        XCTAssertEqual(m.configuration, c)
    }

    // MARK: - unexpected keys in each modal stage

    func testUnexpectedKeysAreRejectedAndSwallowed() {
        legacy()  // silent armed stage (show_on_prefix = false)
        send(down(.tab, 0, .option))
        XCTAssertEqual(send(down(.returnKey, 5)).effects, [.reject(.unexpectedKey)])
        send(down(.digit2, 10))
        XCTAssertEqual(fx(down(.x, 15)), [.reject(.unexpectedKey)])
        send(down(.digit3, 20))
        // another preset letter, 0 and return (no tab cursor yet) are not zone digits; tab is §16.5
        for k in [PhysicalKey.q, .digit0, .returnKey] {
            let r = send(down(k, 30))
            XCTAssertTrue(r.swallow, k.name)
            XCTAssertEqual(r.effects, [.reject(.unexpectedKey)], k.name)
        }
        XCTAssertEqual(m.stage, .choosingZones(.index(2), .three))
    }

    // MARK: - v1.1 (spec §16): numbers on prefix, favourites, in-session focus, hints, tab cursor, locked zones

    let fav1 = ZoneAddress.parse("1.3.12")!
    let fav2 = ZoneAddress.parse("2.q.1234")!

    func legacy() {
        var c = ZonepadConfiguration.defaults
        c.showOnPrefix = false
        m = InputMachine(configuration: c)
    }

    func testPrefixShowsObservationAtOnce() {
        let r = send(down(.tab, 0, .option))
        XCTAssertTrue(r.swallow)
        XCTAssertEqual(r.effects, [.beginSession, .showObservation])
        XCTAssertEqual(m.stage, .observing)
        XCTAssertEqual(m.deadline, 3000)
    }

    func testShowOnPrefixFalseKeepsSilentArmed() {
        legacy()
        XCTAssertEqual(fx(down(.tab, 0, .option)), [.beginSession])
        XCTAssertEqual(m.stage, .armed)
        XCTAssertEqual(fx(down(.tab, 10, .option)), [.showObservation])
        XCTAssertEqual(m.stage, .observing)
    }

    func testTabCyclesFavorites() {
        ctx.favorites = [fav1, fav2]
        send(down(.tab, 0, .option))
        XCTAssertEqual(fx(down(.tab, 10)), [.previewFavorite(index: 0, fav1)])
        XCTAssertEqual(m.stage, .cyclingFavorites(index: 0))
        XCTAssertEqual(m.deadline, 10 + 3000)
        XCTAssertEqual(fx(down(.tab, 20)), [.previewFavorite(index: 1, fav2)])
        XCTAssertEqual(fx(down(.tab, 30)), [.previewFavorite(index: 0, fav1)])
        XCTAssertEqual(fx(down(.tab, 40, .shift)), [.previewFavorite(index: 1, fav2)])
        XCTAssertEqual(m.stage, .cyclingFavorites(index: 1))
        XCTAssertEqual(m.deadline, 40 + 3000)
    }

    func testShiftTabFromObservationStartsAtLast() {
        ctx.favorites = [fav1, fav2]
        send(down(.tab, 0, .option))
        XCTAssertEqual(fx(down(.tab, 10, [.option, .shift])), [.previewFavorite(index: 1, fav2)])
        XCTAssertEqual(m.stage, .cyclingFavorites(index: 1))
    }

    func testTabWithNoFavoritesRejects() {
        send(down(.tab, 0, .option))
        let r = send(down(.tab, 10))
        XCTAssertTrue(r.swallow)
        XCTAssertEqual(r.effects, [.reject(.noFavorites)])
        XCTAssertEqual(m.stage, .observing)
        XCTAssertEqual(m.deadline, 3000)
    }

    func testReturnCommitsFavorite() {
        ctx.favorites = [fav1, fav2]
        send(down(.tab, 0, .option))
        send(down(.tab, 10))
        send(down(.tab, 20))
        XCTAssertEqual(fx(down(.returnKey, 30)), [.place(fav2), .endSession(.placed)])
        XCTAssertEqual(m.stage, .idle)
    }

    func testModifierReleaseCommitsWhenHeldAtCycleStart() {
        ctx.favorites = [fav1, fav2]
        send(down(.tab, 0, .option))
        send(up(.tab, 5))
        XCTAssertEqual(fx(down(.tab, 10, .option)), [.previewFavorite(index: 0, fav1)])
        send(up(.tab, 15))
        let r = send(.modifiers([], at: 20))
        XCTAssertFalse(r.swallow)
        XCTAssertEqual(r.effects, [.place(fav1), .endSession(.placed)])
        XCTAssertEqual(m.stage, .idle)
    }

    func testModifierEventWithAltStillHeldDoesNotCommit() {
        ctx.favorites = [fav1, fav2]
        send(down(.tab, 0, .option))
        send(down(.tab, 10, .option))
        let shiftDown = send(.modifiers([.option, .shift], at: 15))
        XCTAssertFalse(shiftDown.swallow)
        XCTAssertEqual(shiftDown.effects, [])
        XCTAssertEqual(fx(down(.tab, 20, [.option, .shift])), [.previewFavorite(index: 1, fav2)])
        XCTAssertEqual(fx(.modifiers([.option], at: 25)), [])
        XCTAssertEqual(m.stage, .cyclingFavorites(index: 1))
        XCTAssertEqual(fx(.modifiers([], at: 30)), [.place(fav2), .endSession(.placed)])
    }

    func testPlainTabCycleDoesNotCommitOnModifierEvent() {
        ctx.favorites = [fav1, fav2]
        send(down(.tab, 0, .option))
        let altUp = send(.modifiers([], at: 5))  // alt released while observing: nothing happens
        XCTAssertFalse(altUp.swallow)
        XCTAssertEqual(altUp.effects, [])
        XCTAssertEqual(m.stage, .observing)
        XCTAssertEqual(fx(down(.tab, 10)), [.previewFavorite(index: 0, fav1)])
        XCTAssertEqual(fx(.modifiers([], at: 20)), [])
        XCTAssertEqual(fx(.modifiers([.option], at: 25)), [])
        XCTAssertEqual(fx(.modifiers([], at: 30)), [])
        XCTAssertEqual(m.stage, .cyclingFavorites(index: 0))
        XCTAssertEqual(fx(down(.returnKey, 40)), [.place(fav1), .endSession(.placed)])
    }

    func testModifierEventsOutsideACycleDoNothing() {
        let idle = send(.modifiers([.option], at: 0))
        XCTAssertFalse(idle.swallow)
        XCTAssertEqual(idle.effects, [])
        enterZones()
        XCTAssertEqual(send(.modifiers([], at: 10)), InputResult(swallow: false, effects: []))
        XCTAssertEqual(m.stage, .choosingZones(.index(2), .three))
    }

    func testDigitDuringCycleGoesToPresets() {
        ctx.favorites = [fav1, fav2]
        send(down(.tab, 0, .option))
        send(down(.tab, 10, .option))
        XCTAssertEqual(fx(down(.digit2, 20)), [.showPresets(.index(2))])
        XCTAssertEqual(m.stage, .choosingPreset(.index(2)))
        // the cycle is gone: releasing alt now does not place
        XCTAssertEqual(fx(.modifiers([], at: 30)), [])
    }

    func testDeleteDuringCycleBackToObservation() {
        ctx.favorites = [fav1, fav2]
        send(down(.tab, 0, .option))
        send(down(.tab, 10, .option))
        XCTAssertEqual(fx(down(.delete, 20)), [.showObservation])
        XCTAssertEqual(m.stage, .observing)
        XCTAssertEqual(m.deadline, 20 + 3000)
        XCTAssertEqual(fx(.modifiers([], at: 30)), [])
    }

    func testDirectionKeysInObservationFocusAndStay() {
        send(down(.tab, 0, .option))
        let cases: [(PhysicalKey, Direction)] = [(.h, .west), (.j, .south), (.k, .north), (.l, .east),
                                                 (.left, .west), (.right, .east), (.up, .north), (.down, .south)]
        for (i, (key, dir)) in cases.enumerated() {
            let t = 1000 * (i + 1)
            let r = send(down(key, t))
            XCTAssertTrue(r.swallow, key.name)
            XCTAssertEqual(r.effects, [.focus(dir)], key.name)
            XCTAssertEqual(m.stage, .observing, key.name)
            XCTAssertEqual(m.deadline, t + 3000, key.name)
            send(up(key, t + 5))
        }
    }

    func testHintFlow() {
        send(down(.tab, 0, .option))
        XCTAssertEqual(fx(down(.f, 10)), [.showHints])
        XCTAssertEqual(m.stage, .hinting)
        XCTAssertEqual(m.deadline, 10 + 3000)
        XCTAssertEqual(fx(down(.a, 20)), [.focusHint(index: 9), .endSession(.focusedWindow)])
        XCTAssertEqual(m.stage, .idle)
        send(down(.tab, 100, .option))
        send(down(.f, 110))
        XCTAssertEqual(fx(down(.digit1, 120)), [.focusHint(index: 0), .endSession(.focusedWindow)])
    }

    func testHintLabels() {
        XCTAssertEqual(HintLabels.keys.count, 35)
        XCTAssertEqual(HintLabels.index(of: .digit1), 0)
        XCTAssertEqual(HintLabels.index(of: .digit9), 8)
        XCTAssertEqual(HintLabels.index(of: .a), 9)
        XCTAssertEqual(HintLabels.index(of: .z), 34)
        XCTAssertNil(HintLabels.index(of: .digit0))
        XCTAssertNil(HintLabels.index(of: .space))
        XCTAssertEqual(HintLabels.text(at: 0), "1")
        XCTAssertEqual(HintLabels.text(at: 9), "a")
        XCTAssertEqual(HintLabels.text(at: 34), "z")
    }

    func testEscapeInHintingReturnsToObservation() {
        send(down(.tab, 0, .option))
        send(down(.f, 10))
        XCTAssertEqual(fx(down(.escape, 20)), [.showObservation])
        XCTAssertEqual(m.stage, .observing)
        XCTAssertEqual(m.deadline, 20 + 3000)
        send(down(.f, 30))
        let r = send(down(.space, 40))
        XCTAssertTrue(r.swallow)
        XCTAssertEqual(r.effects, [.reject(.unexpectedKey)])
        XCTAssertEqual(m.stage, .hinting)
        XCTAssertEqual(fx(down(.delete, 50)), [.showObservation])
        XCTAssertEqual(m.stage, .observing)
        // outside hinting esc still cancels
        XCTAssertEqual(fx(down(.escape, 60)), [.endSession(.cancelled)])
    }

    func testPresetStageTabMovesMonitor() {
        send(down(.tab, 0, .option))
        send(down(.digit3, 10))
        XCTAssertEqual(fx(down(.tab, 20)), [.showPresets(.index(1))])
        XCTAssertEqual(m.stage, .choosingPreset(.index(1)))
        XCTAssertEqual(m.deadline, 20 + 3000)
        XCTAssertEqual(fx(down(.tab, 30, .shift)), [.showPresets(.index(3))])
        XCTAssertEqual(fx(down(.tab, 40, [.option, .shift])), [.showPresets(.index(2))])
        XCTAssertEqual(fx(down(.escape, 50)), [.endSession(.cancelled)])

        ctx.currentMonitor = 2
        send(down(.tab, 100, .option))
        send(down(.digit0, 110))
        XCTAssertEqual(fx(down(.tab, 120)), [.showPresets(.index(3))])
        send(down(.escape, 130))

        ctx.currentMonitor = nil
        send(down(.tab, 200, .option))
        send(down(.digit0, 210))
        XCTAssertEqual(fx(down(.tab, 220)), [.showPresets(.index(2))])
        send(down(.escape, 230))

        send(down(.tab, 300, .option))
        send(down(.digit0, 310))
        XCTAssertEqual(fx(down(.tab, 320, .shift)), [.showPresets(.index(3))])  // from 1 backwards wraps
    }

    func testZoneStageTabCursorSkipsLocked() {
        ctx.locked = [2]
        enterZones()
        XCTAssertEqual(fx(down(.tab, 10)), pv([1]))
        XCTAssertEqual(fx(down(.tab, 20)), pv([3]))
        XCTAssertEqual(fx(down(.tab, 30)), pv([4]))
        XCTAssertEqual(fx(down(.tab, 40)), pv([1]))
        XCTAssertEqual(fx(down(.tab, 50, .shift)), pv([4]))
        XCTAssertEqual(m.stage, .choosingZones(.index(2), .three))
        XCTAssertEqual(m.deadline, 50 + 3000)
        XCTAssertEqual(fx(down(.returnKey, 60)), placed([4]))
    }

    func testZoneStageShiftTabFirstGoesToLastFreeZone() {
        ctx.locked = [4]
        enterZones()
        XCTAssertEqual(fx(down(.tab, 10, .shift)), pv([3]))
    }

    func testZoneStageTabAllLockedRejects() {
        ctx.locked = [1, 2, 3, 4]
        enterZones()
        XCTAssertEqual(fx(down(.tab, 10)), [.reject(.noFreeZone)])
        XCTAssertEqual(m.stage, .choosingZones(.index(2), .three))
    }

    func testDigitClearsCursor() {
        enterZones()
        XCTAssertEqual(fx(down(.tab, 10)), pv([1]))
        XCTAssertEqual(fx(down(.digit2, 20)), pv([2]))
        XCTAssertEqual(fx(up(.digit2, 30)), placed([2]))
    }

    func testCursorGoneAfterRejectedGesture() {
        enterZones()
        send(down(.tab, 10))
        send(down(.digit1, 20))
        send(down(.digit4, 30))
        send(up(.digit4, 40))
        XCTAssertEqual(fx(up(.digit1, 41)), [.reject(.notRectangle([1, 4])), .showZones(.index(2), .three)])
        XCTAssertEqual(fx(down(.returnKey, 50)), [.reject(.unexpectedKey)])
    }

    func testLockedZoneKeyRejected() {
        ctx.locked = [1]
        enterZones()
        let r = send(down(.digit1, 10))
        XCTAssertTrue(r.swallow)
        XCTAssertEqual(r.effects, [.reject(.zoneLocked(1))])
        let rUp = send(up(.digit1, 15))
        XCTAssertTrue(rUp.swallow)
        XCTAssertEqual(rUp.effects, [])
        XCTAssertEqual(m.stage, .choosingZones(.index(2), .three))
        XCTAssertEqual(fx(down(.digit2, 20)), pv([2]))
        XCTAssertEqual(fx(down(.digit4, 25)), pv([2, 4]))
        XCTAssertEqual(fx(up(.digit4, 30)), pv([2]))
        XCTAssertEqual(fx(up(.digit2, 31)), placed([2, 4]))
    }

    func testMergeIncludingLockedRejected() {
        ctx.locked = [3]
        enterZones()
        XCTAssertEqual(fx(down(.digit1, 10)), pv([1]))
        XCTAssertEqual(fx(down(.digit3, 20)), [.reject(.zoneLocked(3))])
        XCTAssertTrue(send(up(.digit3, 30)).swallow)
        XCTAssertEqual(fx(up(.digit1, 31)), placed([1]))
    }

    func testReturnInZoneStageWithoutCursorRejects() {
        enterZones()
        XCTAssertEqual(fx(down(.returnKey, 10)), [.reject(.unexpectedKey)])
        XCTAssertEqual(m.stage, .choosingZones(.index(2), .three))
    }

    func testMonitorCountOverloadForwardsWithEmptyContext() {
        XCTAssertEqual(m.handle(down(.tab, 0, .option), monitorCount: 2).effects, [.beginSession, .showObservation])
        XCTAssertEqual(m.handle(down(.tab, 10), monitorCount: 2).effects, [.reject(.noFavorites)])
        XCTAssertEqual(m.handle(down(.digit3, 20), monitorCount: 2).effects, [.reject(.monitorOutOfRange(3))])
    }

    func testNonTabPrefixKeyOnObservationDoesNothing() {
        var c = ZonepadConfiguration.defaults
        c.prefix = KeyChord(modifiers: .control, key: .semicolon)
        m = InputMachine(configuration: c)
        XCTAssertEqual(fx(down(.semicolon, 0, .control)), [.beginSession, .showObservation])
        let again = send(down(.semicolon, 10, .control))
        XCTAssertTrue(again.swallow)
        XCTAssertEqual(again.effects, [])
        XCTAssertEqual(m.stage, .observing)
        // tab still cycles; with ctrl held at cycle start, releasing ctrl commits
        ctx.favorites = [fav1]
        XCTAssertEqual(fx(down(.tab, 20, .control)), [.previewFavorite(index: 0, fav1)])
        XCTAssertEqual(fx(.modifiers([], at: 30)), [.place(fav1), .endSession(.placed)])
    }
}
