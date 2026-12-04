import XCTest
@testable import ZonepadCore

final class InputMachineTests: XCTestCase {
    // XCTest makes a fresh instance per test method, so each test starts idle.
    var m = InputMachine(configuration: ZonepadConfiguration.defaults.keysHeld)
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
        // §16.14: the prefix key again (tab) moves the monitor cursor (current monitor unknown → monitor 1)
        let again = send(down(.tab, 15, .option))
        XCTAssertTrue(again.swallow)
        XCTAssertEqual(again.effects, [.monitorCursor(1)])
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
        XCTAssertEqual(fx(down(.q, 40)), pv([1, 4]))
        // §16.11: 1+2+q already takes the enclosing rectangle (the whole screen); w changes nothing
        XCTAssertEqual(fx(down(.digit2, 50)), pv([1, 2, 4, 5]))
        XCTAssertEqual(fx(down(.w, 60)), [])
        XCTAssertEqual(m.stage, .choosingZones(.index(2), .three))
        // release all within the grace window, anchor last
        XCTAssertEqual(fx(up(.digit2, 300)), [])
        XCTAssertEqual(fx(up(.q, 301)), [])
        XCTAssertEqual(fx(up(.w, 302)), pv([1]))
        XCTAssertEqual(fx(up(.digit1, 303)), placed([1, 2, 4, 5]))
        XCTAssertEqual(m.stage, .idle)
    }

    func testNonRectangleKeepsLastValidPreview() {
        enterZones()
        XCTAssertEqual(fx(down(.digit1, 10)), pv([1]))
        XCTAssertEqual(fx(down(.w, 20)), pv([1, 2, 4, 5]))
        XCTAssertEqual(fx(up(.w, 30)), pv([1]))
        XCTAssertEqual(fx(up(.digit1, 40)), placed([1, 2, 4, 5]))  // §16.11: 1+w (was 1+4) = whole screen, no longer rejected
        XCTAssertEqual(m.stage, .idle)
    }

    func testNonRectangleNearlySimultaneousReleaseRejected() {
        enterZones()
        XCTAssertEqual(fx(down(.digit1, 10)), pv([1]))
        XCTAssertEqual(fx(down(.w, 20)), pv([1, 2, 4, 5]))
        XCTAssertEqual(fx(up(.w, 30)), pv([1]))
        XCTAssertEqual(fx(up(.digit1, 31)), placed([1, 2, 4, 5]))
        XCTAssertEqual(m.stage, .idle)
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

    func testAnchorReleasedFirstHandsOverToTheKeyStillHeld() {
        // §16.26 ZP-105 replaces 「the anchor's keyUp decides」: 2 is the anchor now; 1 left more than the grace before
        enterZones()
        send(down(.digit1, 10))
        send(down(.digit2, 20))
        let anchorUp = send(up(.digit1, 30))
        XCTAssertTrue(anchorUp.swallow)
        XCTAssertEqual(anchorUp.effects, [])
        XCTAssertEqual(m.stage, .choosingZones(.index(2), .three))
        XCTAssertNil(m.deadline)
        let last = fx(up(.digit2, 500))
        XCTAssertEqual(last, placed([2]))
        XCTAssertEqual(m.stage, .idle)
    }

    func testKeysPressedAfterAHandOffJoinTheSelection() {
        // §16.26 ZP-105 replaces 「keys pressed after the anchor's release are ignored」
        enterZones()
        send(down(.digit1, 10))
        send(down(.digit2, 20))
        XCTAssertEqual(fx(up(.digit1, 30)), [])
        XCTAssertEqual(fx(down(.q, 40)), pv([1, 2, 4, 5]), "2-q encloses the whole quad")
        XCTAssertEqual(fx(up(.digit2, 50)), [], "→ q")
        XCTAssertEqual(fx(up(.q, 60)), placed([1, 2, 4, 5]), "1 and 2 left within the grace")
    }

    func testSixthsBigCell() {
        enterZones(preset: .q)
        XCTAssertEqual(fx(down(.digit1, 10)), pv([1], preset: .q))
        XCTAssertEqual(fx(down(.digit2, 20)), pv([1, 2], preset: .q))
        XCTAssertEqual(fx(down(.q, 30)), pv([1, 2, 4, 5], preset: .q))  // §16.20: 1+2+q encloses the left two-thirds
        XCTAssertEqual(fx(down(.w, 40)), [])
        XCTAssertEqual(fx(up(.digit1, 100)), [])
        XCTAssertEqual(fx(up(.digit2, 101)), [])
        XCTAssertEqual(fx(up(.q, 102)), [])
        XCTAssertEqual(fx(up(.w, 103)), placed([1, 2, 4, 5], preset: .q))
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

    func testEscapeWhileHoldingStepsBack() {  // §16.10: esc steps back one stage (was: cancel)
        enterZones()
        XCTAssertEqual(fx(down(.digit1, 10)), pv([1]))
        XCTAssertEqual(fx(down(.escape, 20)), [.showPresets(.index(2))])
        XCTAssertEqual(m.stage, .choosingPreset(.index(2)))
        XCTAssertEqual(m.deadline, 20 + 3000)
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
        // §16.10: the preset screen steps back to the monitor numbers (was: hidden armed stage)
        let toNumbers = send(down(.delete, 20))
        XCTAssertTrue(toNumbers.swallow)
        XCTAssertEqual(toNumbers.effects, [.showObservation])
        XCTAssertEqual(m.stage, .observing)
        XCTAssertEqual(m.deadline, 20 + 3000)
        XCTAssertEqual(fx(down(.delete, 30)), [.endSession(.cancelled)])
        XCTAssertEqual(m.stage, .idle)
    }

    func testBackspaceFromObservationEndsSession() {  // §16.10 (was: back to the hidden armed stage)
        send(down(.tab, 0, .option))
        send(down(.tab, 10, .option))
        XCTAssertEqual(fx(down(.delete, 20)), [.endSession(.cancelled)])
        XCTAssertEqual(m.stage, .idle)
        XCTAssertNil(m.deadline)
        // silent armed (show_on_prefix = false): the numbers step back to the end, never to the hidden stage
        legacy()
        send(down(.tab, 100, .option))
        send(down(.tab, 110, .option))
        XCTAssertEqual(m.stage, .observing)
        XCTAssertEqual(fx(down(.delete, 120)), [.endSession(.cancelled)])
        send(down(.tab, 200, .option))
        XCTAssertEqual(m.stage, .armed)
        XCTAssertEqual(fx(down(.escape, 210)), [.endSession(.cancelled)])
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

    func testIdleAutoRepeatOfFocusChordStaysSwallowed() {  // §20.3: default alt+h j k l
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
        m = InputMachine(configuration: c.keysHeld)
        send(down(.tab, 0, .option))
        send(down(.digit1, 10))
        let r = send(down(.q, 20))
        XCTAssertTrue(r.swallow)
        XCTAssertEqual(r.effects, [.reject(.presetUnavailable)])
        XCTAssertEqual(m.stage, .choosingPreset(.index(1)))
        XCTAssertEqual(m.deadline, 10 + 3000)
    }

    func testReturnOnPresetStageWithoutRecentIsRefused() {
        // §16.25 ZP-104: return = tab — no cursor, no recent split: refused, the session goes on (no monitor focus)
        send(down(.tab, 0, .option))
        send(down(.digit2, 10))
        XCTAssertEqual(fx(down(.returnKey, 20)), [.reject(.noRecentPreset)])
        XCTAssertEqual(m.stage, .choosingPreset(.index(2)))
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
        var c = ZonepadConfiguration.defaults.keysHeld
        c.presets[.q] = nil
        c.modalTimeoutMs = 5000
        m.updateConfiguration(c)
        XCTAssertEqual(m.configuration, ZonepadConfiguration.defaults.keysHeld)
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
        var c = ZonepadConfiguration.defaults.keysHeld
        c.modalTimeoutMs = 7000
        m.updateConfiguration(c)
        XCTAssertEqual(m.configuration, ZonepadConfiguration.defaults.keysHeld)
        XCTAssertEqual(fx(down(.escape, 10)), [.endSession(.cancelled)])
        XCTAssertEqual(m.configuration, c)
    }

    // MARK: - unexpected keys in each modal stage

    func testUnexpectedKeysAreRejectedAndSwallowed() {
        legacy()  // silent armed stage (show_on_prefix = false)
        send(down(.tab, 0, .option))
        XCTAssertEqual(send(down(.returnKey, 5)).effects, [.reject(.unexpectedKey)])
        send(down(.digit2, 10))
        XCTAssertEqual(fx(down(.v, 15)), [.reject(.unexpectedKey)])  // x is a custom slot since §16.17
        send(down(.digit3, 20))
        // a custom preset letter, 0 and return (no tab cursor yet) are not zone keys; tab is §16.5
        // (q is a zone key of the 4-way split since §16.24)
        for k in [PhysicalKey.z, .digit0, .returnKey] {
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
        m = InputMachine(configuration: c.keysHeld)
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

    func testGraveStartsFavoritesThenTabCycles() {  // §16.14 (was testTabCyclesFavorites: tab started the cycle)
        ctx.favorites = [fav1, fav2]
        send(down(.tab, 0, .option))
        XCTAssertEqual(fx(down(.grave, 10)), [.previewFavorite(index: 0, fav1)])
        XCTAssertEqual(m.stage, .cyclingFavorites(index: 0))
        XCTAssertEqual(m.deadline, 10 + 3000)
        XCTAssertEqual(fx(down(.tab, 20)), [.previewFavorite(index: 1, fav2)])
        XCTAssertEqual(fx(down(.tab, 30)), [.previewFavorite(index: 0, fav1)])
        XCTAssertEqual(fx(down(.tab, 40, .shift)), [.previewFavorite(index: 1, fav2)])
        XCTAssertEqual(m.stage, .cyclingFavorites(index: 1))
        XCTAssertEqual(m.deadline, 40 + 3000)
    }

    func testShiftGraveFromObservationStartsAtLast() {  // §16.14 (was shift+tab)
        ctx.favorites = [fav1, fav2]
        send(down(.tab, 0, .option))
        XCTAssertEqual(fx(down(.grave, 10, [.option, .shift])), [.previewFavorite(index: 1, fav2)])
        XCTAssertEqual(m.stage, .cyclingFavorites(index: 1))
    }

    func testGraveWithNoFavoritesRejects() {  // §16.14 (was tab)
        send(down(.tab, 0, .option))
        let r = send(down(.grave, 10))
        XCTAssertTrue(r.swallow)
        XCTAssertEqual(r.effects, [.reject(.noFavorites)])
        XCTAssertEqual(m.stage, .observing)
        XCTAssertEqual(m.deadline, 3000)
    }

    func testReturnCommitsFavorite() {
        ctx.favorites = [fav1, fav2]
        send(down(.tab, 0, .option))
        send(down(.grave, 10))
        send(down(.tab, 20))
        XCTAssertEqual(fx(down(.returnKey, 30)), [.place(fav2), .endSession(.placed)])
        XCTAssertEqual(m.stage, .idle)
    }

    func testModifierReleaseCommitsWhenHeldAtCycleStart() {
        ctx.favorites = [fav1, fav2]
        send(down(.tab, 0, .option))
        send(up(.tab, 5))
        XCTAssertEqual(fx(down(.grave, 10, .option)), [.previewFavorite(index: 0, fav1)])
        send(up(.grave, 15))
        let r = send(.modifiers([], at: 20))
        XCTAssertFalse(r.swallow)
        XCTAssertEqual(r.effects, [.place(fav1), .endSession(.placed)])
        XCTAssertEqual(m.stage, .idle)
    }

    func testModifierEventWithAltStillHeldDoesNotCommit() {
        ctx.favorites = [fav1, fav2]
        send(down(.tab, 0, .option))
        send(down(.grave, 10, .option))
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
        XCTAssertEqual(fx(down(.grave, 10)), [.previewFavorite(index: 0, fav1)])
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
        send(down(.grave, 10, .option))
        XCTAssertEqual(fx(down(.digit2, 20)), [.showPresets(.index(2))])
        XCTAssertEqual(m.stage, .choosingPreset(.index(2)))
        // the cycle is gone: releasing alt now does not place
        XCTAssertEqual(fx(.modifiers([], at: 30)), [])
    }

    func testDeleteDuringCycleBackToObservation() {
        ctx.favorites = [fav1, fav2]
        send(down(.tab, 0, .option))
        send(down(.grave, 10, .option))
        XCTAssertEqual(fx(down(.delete, 20)), [.showObservation])
        XCTAssertEqual(m.stage, .observing)
        XCTAssertEqual(m.deadline, 20 + 3000)
        XCTAssertEqual(fx(.modifiers([], at: 30)), [])
    }

    func testDirectionKeysInObservationFocusAndStay() {  // §16.13: h j k l only (arrows move the monitor cursor)
        send(down(.tab, 0, .option))
        let cases: [(PhysicalKey, Direction)] = [(.h, .west), (.j, .south), (.k, .north), (.l, .east)]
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
        XCTAssertEqual(fx(down(.a, 20)), [.focusHint(index: 10), .endSession(.focusedWindow)])  // §17.6 labels (was 9)
        XCTAssertEqual(m.stage, .idle)
        send(down(.tab, 100, .option))
        send(down(.f, 110))
        XCTAssertEqual(fx(down(.digit1, 120)), [.focusHint(index: 0), .endSession(.focusedWindow)])
    }

    func testHintLabels() {  // §17.6: default `12345qwertasdfgzxcvb` (was 1-9 then a-z, 35 keys)
        XCTAssertEqual(HintLabels.keys.count, 20)
        XCTAssertEqual(HintLabels.keys, ZonepadConfiguration.defaults.focusControlLabels)
        XCTAssertEqual(HintLabels.index(of: .digit1), 0)
        XCTAssertEqual(HintLabels.index(of: .digit5), 4)
        XCTAssertEqual(HintLabels.index(of: .q), 5)
        XCTAssertEqual(HintLabels.index(of: .a), 10)
        XCTAssertEqual(HintLabels.index(of: .z), 15)
        XCTAssertEqual(HintLabels.index(of: .b), 19)
        XCTAssertNil(HintLabels.index(of: .digit6))
        XCTAssertNil(HintLabels.index(of: .digit0))
        XCTAssertNil(HintLabels.index(of: .space))
        XCTAssertEqual(HintLabels.text(at: 0), "1")
        XCTAssertEqual(HintLabels.text(at: 5), "q")
        XCTAssertEqual(HintLabels.text(at: 19), "b")
        XCTAssertEqual(HintLabels.text(at: 20), "")
    }

    func testHintStageUsesConfiguredLabels() {
        var c = ZonepadConfiguration.defaults
        c.focusControlLabels = [.j, .k]
        m = InputMachine(configuration: c.keysHeld)
        send(down(.tab, 0, .option))
        send(down(.f, 10))
        XCTAssertEqual(fx(down(.digit1, 20)), [.reject(.unexpectedKey)], "not in the configured list")
        XCTAssertEqual(fx(down(.k, 30)), [.focusHint(index: 1), .endSession(.focusedWindow)])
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
        // esc in observation ends the session (step back from the first stage)
        XCTAssertEqual(fx(down(.escape, 60)), [.endSession(.cancelled)])
    }

    // MARK: - focus-control window picker (§17 ZP-40, Task 5)

    func testPickerFlow() {
        let open = send(down(.grave, 0, .option))
        XCTAssertTrue(open.swallow)
        XCTAssertEqual(open.effects, [.beginSession, .showWindowPicker])
        XCTAssertEqual(m.stage, .choosingWindow)
        XCTAssertEqual(m.deadline, 3000)
        XCTAssertTrue(send(up(.grave, 5)).swallow, "the chord's keyUp is swallowed too")
        // other keys beep and keep the picker, also a digit the monitor numbers would take
        XCTAssertEqual(fx(down(.space, 10)), [.reject(.unexpectedKey)])
        XCTAssertEqual(fx(down(.digit9, 15)), [.reject(.unexpectedKey)])
        XCTAssertEqual(m.stage, .choosingWindow)
        XCTAssertEqual(m.deadline, 3000, "a rejected key does not extend the picker")
        // label `w` = index 6 of `12345qwertasdfgzxcvb` → the monitor numbers for that window
        XCTAssertEqual(fx(down(.w, 20, .option)), [.pickWindow(index: 6), .showObservation])
        XCTAssertEqual(m.stage, .observing)
        XCTAssertEqual(m.deadline, 20 + 3000)
        // the rest is the normal flow (tab cursor, numbers, …)
        XCTAssertEqual(fx(down(.digit2, 30)), [.showPresets(.index(2))])
        XCTAssertEqual(fx(down(.escape, 40)), [.showObservation])
        XCTAssertEqual(fx(down(.escape, 50)), [.endSession(.cancelled)], "the numbers after a pick: esc ends the session")
        // esc / delete in the picker: the first stage, the session ends
        send(down(.grave, 100, .option))
        XCTAssertEqual(fx(down(.escape, 110)), [.endSession(.cancelled)])
        send(down(.grave, 200, .option))
        XCTAssertEqual(fx(down(.delete, 210)), [.endSession(.cancelled)])
        // no input: the picker times out like every stage
        send(down(.grave, 300, .option))
        XCTAssertEqual(fx(.tick(at: 300 + 3000)), [.endSession(.timedOut)])
    }

    func testPickerChordOnlyFromIdle() {
        // in a session, grave keeps its §16.3 meaning (favourites cycle start) on the monitor numbers
        ctx.favorites = [ZoneAddress(monitor: .index(1), preset: .three, zones: [1])]
        send(down(.tab, 0, .option))
        XCTAssertEqual(fx(down(.grave, 10, .option)), [.previewFavorite(index: 0, ctx.favorites[0])])
        XCTAssertEqual(fx(down(.escape, 20)), [.showObservation])
        XCTAssertEqual(fx(down(.escape, 30)), [.endSession(.cancelled)])
        // plain grave (no alt) from idle passes through to the app
        let plain = send(down(.grave, 40))
        XCTAssertFalse(plain.swallow); XCTAssertEqual(plain.effects, [])
        // a configured chord replaces alt+grave
        var c = ZonepadConfiguration.defaults
        c.focusControlPrefix = KeyChord(modifiers: [.control, .option], key: .w)
        m = InputMachine(configuration: c.keysHeld)
        XCTAssertFalse(send(down(.grave, 50, .option)).swallow)
        XCTAssertEqual(fx(down(.w, 60, [.control, .option])), [.beginSession, .showWindowPicker])
    }

    func testPickerLabelBeyondWindowCountBeeps() {
        send(down(.grave, 0, .option))
        ctx.pickerWindowCount = 2
        XCTAssertEqual(fx(down(.digit3, 10)), [.reject(.unexpectedKey)], "only two windows: label 3 has none")
        XCTAssertEqual(m.stage, .choosingWindow)
        XCTAssertEqual(fx(down(.digit2, 20)), [.pickWindow(index: 1), .showObservation])
        // configured labels
        var c = ZonepadConfiguration.defaults
        c.focusControlLabels = [.j, .k]
        m = InputMachine(configuration: c.keysHeld)
        ctx.pickerWindowCount = nil  // list not known yet: the effect side checks
        send(down(.grave, 100, .option))
        XCTAssertEqual(fx(down(.digit1, 110)), [.reject(.unexpectedKey)], "not in the configured list")
        XCTAssertEqual(fx(down(.k, 120)), [.pickWindow(index: 1), .showObservation])
    }

    // MARK: - recent split on tab (§16.9 ZP-38)

    // 2026-12-02 user bug: tab is the most recent split on ANY monitor, not the chosen monitor's own record
    func testPresetTabPicksMostRecentSplitOnAnyMonitor() {
        ctx.recentPresets = [2: .q]
        ctx.lastPreset = .w
        send(down(.tab, 0, .option))
        send(down(.digit2, 10))
        let r = send(down(.tab, 20))
        XCTAssertTrue(r.swallow)
        XCTAssertEqual(r.effects, [.showZones(.index(2), .w)])
        XCTAssertEqual(m.stage, .choosingZones(.index(2), .w))
        XCTAssertEqual(m.deadline, 20 + 3000)
        // the zone stage then runs as after the preset key
        XCTAssertEqual(fx(down(.digit1, 30)), pv([1], preset: .w))
        XCTAssertEqual(fx(up(.digit1, 40)), placed([1], preset: .w))
    }

    func testPresetTabFallsBackToLastPreset() {
        ctx.recentPresets = [1: .q]
        ctx.lastPreset = .w
        send(down(.tab, 0, .option))
        send(down(.digit3, 10))
        XCTAssertEqual(fx(down(.tab, 20)), [.showZones(.index(3), .w)])
        XCTAssertEqual(m.stage, .choosingZones(.index(3), .w))
    }

    func testPresetTabCurrentMonitorUsesCurrentIndex() {
        ctx.recentPresets = [1: .q, 3: .e]
        ctx.lastPreset = .q
        ctx.currentMonitor = 3
        send(down(.tab, 0, .option))
        send(down(.digit0, 10))
        XCTAssertEqual(fx(down(.tab, 20)), [.showZones(.current, .q)])
        XCTAssertEqual(m.stage, .choosingZones(.current, .q))
        // current monitor unknown: the last preset on any monitor
        ctx.currentMonitor = nil
        send(down(.escape, 30)); send(down(.escape, 40)); send(down(.escape, 50))
        XCTAssertEqual(m.stage, .idle)
        send(down(.tab, 100, .option))
        send(down(.digit0, 110))
        XCTAssertEqual(fx(down(.tab, 120)), [.showZones(.current, .q)])
    }

    func testPresetTabWithoutRecentRejects() {
        send(down(.tab, 0, .option))
        send(down(.digit2, 10))
        let r = send(down(.tab, 20))
        XCTAssertTrue(r.swallow)
        XCTAssertEqual(r.effects, [.reject(.noRecentPreset)])
        XCTAssertEqual(m.stage, .choosingPreset(.index(2)))
        XCTAssertEqual(m.deadline, 10 + 3000, "a reject does not renew the deadline")
        // shift+tab has no meaning on the preset screen, even with a recent preset
        ctx.recentPresets = [2: .q]
        for mods: Modifiers in [.shift, [.option, .shift]] {
            let b = send(down(.tab, 30, mods))
            XCTAssertTrue(b.swallow)
            XCTAssertEqual(b.effects, [.reject(.unexpectedKey)])
            XCTAssertEqual(m.stage, .choosingPreset(.index(2)))
        }
    }

    func testPresetTabIgnoresPresetMissingFromConfig() {
        var c = ZonepadConfiguration.defaults
        c.presets[.q] = nil
        m = InputMachine(configuration: c.keysHeld)
        ctx.recentPresets = [2: .w]
        ctx.lastPreset = .q
        send(down(.tab, 0, .option))
        send(down(.digit2, 10))
        XCTAssertEqual(fx(down(.tab, 20)), [.reject(.noRecentPreset)])
        XCTAssertEqual(m.stage, .choosingPreset(.index(2)))
        // the shared resolution rule (also used for the highlighted tile): the latest split, whatever the monitor
        XCTAssertNil(ctx.recentPreset(for: .index(2), presets: c.presets))
        XCTAssertNil(ctx.recentPreset(for: .index(1), presets: c.presets))
        XCTAssertEqual(ctx.recentPreset(for: .index(2), presets: ZonepadConfiguration.defaults.presets), .q)
        XCTAssertEqual(ctx.recentPreset(for: .index(3), presets: ZonepadConfiguration.defaults.presets), .q)
        XCTAssertNil(InputContext(monitorCount: 3).recentPreset(for: .current, presets: c.presets))
    }

    // MARK: - esc / delete step back one stage (§16.10 ZP-39)

    func testEscapeInPresetScreenReturnsToMonitorNumbers() {
        send(down(.tab, 0, .option))
        send(down(.digit2, 10))
        let r = send(down(.escape, 20))
        XCTAssertTrue(r.swallow)
        XCTAssertEqual(r.effects, [.showObservation])
        XCTAssertEqual(m.stage, .observing)
        XCTAssertEqual(m.deadline, 20 + 3000)
        // the session continues: another number
        XCTAssertEqual(fx(down(.digit3, 30)), [.showPresets(.index(3))])
        XCTAssertEqual(m.stage, .choosingPreset(.index(3)))
    }

    func testDeleteInPresetScreenReturnsToMonitorNumbers() {
        send(down(.tab, 0, .option))
        send(down(.digit0, 10))
        let r = send(down(.delete, 20))
        XCTAssertTrue(r.swallow)
        XCTAssertEqual(r.effects, [.showObservation])
        XCTAssertEqual(m.stage, .observing)
        XCTAssertEqual(m.deadline, 20 + 3000)
        XCTAssertEqual(fx(down(.digit1, 30)), [.showPresets(.index(1))])
    }

    func testEscapeOrDeleteInObservationEndsSession() {
        for (i, key) in [PhysicalKey.escape, .delete].enumerated() {
            let t = 1000 * i
            send(down(.tab, t, .option))
            XCTAssertEqual(m.stage, .observing, key.name)
            let r = send(down(key, t + 10))
            XCTAssertTrue(r.swallow, key.name)
            XCTAssertEqual(r.effects, [.endSession(.cancelled)], key.name)
            XCTAssertEqual(m.stage, .idle, key.name)
            XCTAssertNil(m.deadline, key.name)
            XCTAssertTrue(send(up(key, t + 20)).swallow, key.name)
        }
    }

    func testZoneStageEscapeReturnsToPresets() {
        enterZones()
        let r = send(down(.escape, 10))
        XCTAssertTrue(r.swallow)
        XCTAssertEqual(r.effects, [.showPresets(.index(2))])
        XCTAssertEqual(m.stage, .choosingPreset(.index(2)))
        XCTAssertEqual(m.deadline, 10 + 3000)
        send(up(.escape, 15))
        // mid-gesture: the anchor is held, esc drops the gesture; the later keyUps are swallowed with no effect
        send(down(.digit3, 20))
        XCTAssertEqual(fx(down(.digit1, 30)), pv([1]))
        XCTAssertEqual(fx(down(.digit2, 40)), pv([1, 2]))
        XCTAssertNil(m.deadline)
        XCTAssertEqual(fx(down(.escape, 50)), [.showPresets(.index(2))])
        XCTAssertEqual(m.stage, .choosingPreset(.index(2)))
        XCTAssertEqual(m.deadline, 50 + 3000)
        for (k, t) in [(PhysicalKey.digit1, 60), (.digit2, 70)] {
            let u = send(up(k, t))
            XCTAssertTrue(u.swallow, k.name)
            XCTAssertEqual(u.effects, [], k.name)
        }
        XCTAssertEqual(m.stage, .choosingPreset(.index(2)))
        // tab cursor dropped too
        send(down(.digit3, 80))
        XCTAssertEqual(fx(down(.tab, 90)), pv([1]))
        XCTAssertEqual(fx(down(.escape, 100)), [.showPresets(.index(2))])
        send(down(.digit3, 110))
        XCTAssertEqual(fx(down(.returnKey, 120)), [.reject(.unexpectedKey)], "no cursor survives the step back")
        // the chain back to the end
        XCTAssertEqual(fx(down(.escape, 130)), [.showPresets(.index(2))])
        XCTAssertEqual(fx(down(.escape, 140)), [.showObservation])
        XCTAssertEqual(fx(down(.escape, 150)), [.endSession(.cancelled)])
    }

    func testEscapeInFavoriteCycleReturnsToMonitorNumbers() {
        ctx.favorites = [fav1, fav2]
        send(down(.tab, 0, .option))
        XCTAssertEqual(fx(down(.grave, 10, .option)), [.previewFavorite(index: 0, fav1)])
        let r = send(down(.escape, 20, .option))
        XCTAssertTrue(r.swallow)
        XCTAssertEqual(r.effects, [.showObservation])
        XCTAssertEqual(m.stage, .observing)
        XCTAssertEqual(m.deadline, 20 + 3000)
        // releasing alt afterwards places nothing
        XCTAssertEqual(fx(.modifiers([], at: 30)), [])
        XCTAssertEqual(m.stage, .observing)
    }

    func testSilentArmedEscapeInPresetsReturnsToObservation() {
        legacy()
        send(down(.tab, 0, .option))
        XCTAssertEqual(m.stage, .armed)
        send(down(.digit2, 10))
        XCTAssertEqual(fx(down(.escape, 20)), [.showObservation])
        XCTAssertEqual(m.stage, .observing)
        XCTAssertEqual(m.deadline, 20 + 3000)
        // delete steps back the same way; from the numbers the session ends
        send(down(.digit2, 30))
        XCTAssertEqual(fx(down(.delete, 40)), [.showObservation])
        XCTAssertEqual(m.stage, .observing)
        XCTAssertEqual(fx(down(.escape, 50)), [.endSession(.cancelled)])
    }

    func testHeldAltCycleDoesNotTimeOut() {
        ctx.favorites = [fav1, fav2]
        send(down(.tab, 0, .option))
        XCTAssertEqual(fx(down(.grave, 10, .option)), [.previewFavorite(index: 0, fav1)])
        XCTAssertNil(m.deadline)
        XCTAssertEqual(fx(down(.tab, 20, .option)), [.previewFavorite(index: 1, fav2)])
        XCTAssertNil(m.deadline)
        XCTAssertEqual(send(.tick(at: 10_020)), InputResult(swallow: false, effects: []))
        XCTAssertEqual(m.stage, .cyclingFavorites(index: 1))
        XCTAssertEqual(fx(.modifiers([], at: 10_030)), [.place(fav2), .endSession(.placed)])
        // a digit leaves the cycle: the preset stage times out again
        send(down(.tab, 20_000, .option))
        send(down(.grave, 20_010, .option))
        send(down(.digit2, 20_020))
        XCTAssertEqual(m.deadline, 20_020 + 3000)
    }

    func testZoneStageTabCursorSkipsLocked() {
        ctx.locked = [2]
        enterZones()
        XCTAssertEqual(fx(down(.tab, 10)), pv([1]))
        XCTAssertEqual(fx(down(.tab, 20)), pv([4]))
        XCTAssertEqual(fx(down(.tab, 30)), pv([5]))
        XCTAssertEqual(fx(down(.tab, 40)), pv([1]))
        XCTAssertEqual(fx(down(.tab, 50, .shift)), pv([5]))
        XCTAssertEqual(m.stage, .choosingZones(.index(2), .three))
        XCTAssertEqual(m.deadline, 50 + 3000)
        XCTAssertEqual(fx(down(.returnKey, 60)), placed([5]))
    }

    // MARK: - §16.23 ZP-69: pinned zones under swap / overlap (`occupied`)

    func testOccupiedZonesComeAfterFreeZonesInTheTabCycle() {
        ctx.occupied = [1, 4]
        enterZones()  // quad 1 2 / q w (slots 1 2 4 5)
        XCTAssertEqual(fx(down(.tab, 10)), pv([2]), "free zones first")
        XCTAssertEqual(fx(down(.tab, 20)), pv([5]))
        XCTAssertEqual(fx(down(.tab, 30)), pv([1]), "then the pinned zones, in reading order")
        XCTAssertEqual(fx(down(.tab, 40)), pv([4]))
        XCTAssertEqual(fx(down(.tab, 50)), pv([2]), "and round again")
        XCTAssertEqual(fx(down(.tab, 60, .shift)), pv([4]))
        XCTAssertEqual(fx(down(.returnKey, 70)), placed([4]), "a pinned zone under the cursor is placed into")
    }

    func testShiftTabFirstGoesToTheLastPinnedZone() {
        ctx.occupied = [1]
        enterZones()
        XCTAssertEqual(fx(down(.tab, 10, .shift)), pv([1]))
    }

    func testEveryZoneOccupiedStillCycles() {
        ctx.occupied = [1, 2, 4, 5]
        enterZones()
        XCTAssertEqual(fx(down(.tab, 10)), pv([1]))
        XCTAssertEqual(fx(down(.tab, 20)), pv([2]))
    }

    func testOccupiedZoneKeyAndMergeArePlaced() {
        ctx.occupied = [1, 4]
        enterZones()
        XCTAssertEqual(fx(down(.digit1, 10)), pv([1]), "the zone key goes straight to a pinned zone")
        XCTAssertEqual(fx(down(.q, 20)), pv([1, 4]))
        send(up(.q, 30))
        XCTAssertEqual(fx(up(.digit1, 31)), placed([1, 4]))
    }

    func testArrowsReachOccupiedZones() {
        ctx.occupied = [2]
        enterZones()
        XCTAssertEqual(fx(down(.right, 10)), pv([1]), "the first arrow shows the first free zone")
        XCTAssertEqual(fx(down(.right, 20)), pv([2]), "arrows go to a pinned zone directly")
        XCTAssertEqual(fx(down(.returnKey, 30)), placed([2]))
    }

    func testFirstArrowFallsBackToAPinnedZone() {
        ctx.occupied = [1, 2, 4, 5]
        enterZones()
        XCTAssertEqual(fx(down(.down, 10)), pv([1]))
    }

    func testZoneStageShiftTabFirstGoesToLastFreeZone() {
        ctx.locked = [5]
        enterZones()
        XCTAssertEqual(fx(down(.tab, 10, .shift)), pv([4]))
    }

    func testZoneStageTabAllLockedRejects() {
        ctx.locked = [1, 2, 4, 5]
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
        send(down(.w, 30))
        send(up(.w, 40))
        XCTAssertEqual(fx(up(.digit1, 41)), placed([1, 2, 4, 5]))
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
        XCTAssertEqual(fx(down(.w, 25)), pv([2, 5]))
        XCTAssertEqual(fx(up(.w, 30)), pv([2]))
        XCTAssertEqual(fx(up(.digit2, 31)), placed([2, 5]))
    }

    func testMergeIncludingLockedRejected() {
        ctx.locked = [4]
        enterZones()
        XCTAssertEqual(fx(down(.digit1, 10)), pv([1]))
        XCTAssertEqual(fx(down(.q, 20)), [.reject(.zoneLocked(4))])
        XCTAssertTrue(send(up(.q, 30)).swallow)
        XCTAssertEqual(fx(up(.digit1, 31)), placed([1]))
    }

    func testReturnInZoneStageWithoutCursorRejects() {
        enterZones()
        XCTAssertEqual(fx(down(.returnKey, 10)), [.reject(.unexpectedKey)])
        XCTAssertEqual(m.stage, .choosingZones(.index(2), .three))
    }

    func testMonitorCountOverloadForwardsWithEmptyContext() {
        XCTAssertEqual(m.handle(down(.tab, 0, .option), monitorCount: 2).effects, [.beginSession, .showObservation])
        XCTAssertEqual(m.handle(down(.grave, 10), monitorCount: 2).effects, [.reject(.noFavorites)])
        XCTAssertEqual(m.handle(down(.digit3, 20), monitorCount: 2).effects, [.reject(.monitorOutOfRange(3))])
    }

    func testNonTabPrefixKeyOnObservationDoesNothing() {
        var c = ZonepadConfiguration.defaults
        c.prefix = KeyChord(modifiers: .control, key: .semicolon)
        m = InputMachine(configuration: c.keysHeld)
        XCTAssertEqual(fx(down(.semicolon, 0, .control)), [.beginSession, .showObservation])
        let again = send(down(.semicolon, 10, .control))
        XCTAssertTrue(again.swallow)
        XCTAssertEqual(again.effects, [])
        XCTAssertEqual(m.stage, .observing)
        // grave starts the cycle (§16.14); with ctrl held at cycle start, releasing ctrl commits
        ctx.favorites = [fav1]
        XCTAssertEqual(fx(down(.grave, 20, .control)), [.previewFavorite(index: 0, fav1)])
        XCTAssertEqual(fx(.modifiers([], at: 30)), [.place(fav1), .endSession(.placed)])
    }

    func testHoldOneThenFourPreviewsWhole() {
        enterZones()
        XCTAssertEqual(fx(down(.digit1, 10)), pv([1]))
        XCTAssertEqual(fx(down(.w, 20)), pv([1, 2, 4, 5], []))
    }

    func testReleaseOneFourPlacesWholeAddress() {
        enterZones()
        send(down(.digit1, 10)); send(down(.w, 20))
        XCTAssertEqual(fx(up(.w, 30)), pv([1]))
        XCTAssertEqual(fx(up(.digit1, 40)), placed([1, 2, 4, 5]))
    }

    // MARK: - wildcard + monitor cursor (spec §16.12 ZP-42, §16.14 ZP-44)

    /// Three 1000×800 monitors side by side, left to right (AX coordinates).
    func sideBySide() -> [Rect] {
        (0..<3).map { Rect(x: Double($0) * 1000, y: 0, width: 1000, height: 800) }
    }

    func wildcardOff() -> ZonepadConfiguration {
        var c = ZonepadConfiguration.defaults
        c.wildcardEnabled = false
        return c
    }

    func testMonitorTabCyclesAndWraps() {
        ctx.currentMonitor = 2
        send(down(.tab, 0, .option))
        let r = send(down(.tab, 10, .option))
        XCTAssertTrue(r.swallow)
        XCTAssertEqual(r.effects, [.monitorCursor(3)])
        XCTAssertEqual(m.stage, .observing)
        XCTAssertEqual(m.deadline, 10 + 3000)
        XCTAssertEqual(fx(down(.tab, 20, .option)), [.monitorCursor(1)])
        XCTAssertEqual(fx(down(.tab, 30, .option)), [.monitorCursor(2)])
        XCTAssertEqual(fx(down(.tab, 40)), [.monitorCursor(3)])
        XCTAssertEqual(m.deadline, 40 + 3000)
    }

    func testMonitorShiftTabReverses() {
        ctx.currentMonitor = 2
        send(down(.tab, 0, .option))
        XCTAssertEqual(fx(down(.tab, 10, [.option, .shift])), [.monitorCursor(1)])
        XCTAssertEqual(fx(down(.tab, 20, [.option, .shift])), [.monitorCursor(3)])
        XCTAssertEqual(fx(down(.tab, 30, .shift)), [.monitorCursor(2)])
        XCTAssertEqual(fx(down(.tab, 40)), [.monitorCursor(3)])
    }

    func testFirstTabJumpsToEmptyMonitor() {
        ctx.currentMonitor = 1
        ctx.wildcardMonitor = 3
        send(down(.tab, 0, .option))
        XCTAssertEqual(fx(down(.tab, 10, .option)), [.monitorCursor(3)])
        XCTAssertEqual(fx(down(.tab, 20, .option)), [.monitorCursor(1)], "later tabs cycle by number")
        XCTAssertEqual(fx(down(.tab, 30, .option)), [.monitorCursor(2)])
    }

    func testFirstTabWithoutEmptyGoesNext() {
        ctx.currentMonitor = 1
        ctx.wildcardMonitor = nil
        send(down(.tab, 0, .option))
        XCTAssertEqual(fx(down(.tab, 10, .option)), [.monitorCursor(2)], "no empty monitor: next number, no reject")
        XCTAssertEqual(m.stage, .observing)
    }

    func testWildcardOffFirstTabGoesNext() {
        m = InputMachine(configuration: wildcardOff().keysHeld)
        ctx.currentMonitor = 1
        ctx.wildcardMonitor = 3
        send(down(.tab, 0, .option))
        XCTAssertEqual(fx(down(.tab, 10, .option)), [.monitorCursor(2)])
        XCTAssertEqual(fx(down(.tab, 20, .option)), [.monitorCursor(3)])
    }

    func testGraveStartsFavorites() {
        for config in [ZonepadConfiguration.defaults, wildcardOff()] {
            m = InputMachine(configuration: config.keysHeld)
            ctx.favorites = [fav1, fav2]
            send(down(.tab, 0, .option))
            XCTAssertEqual(fx(down(.tab, 10, [.option, .shift])), [.monitorCursor(3)], "shift+tab is the cursor, not favourites")
            XCTAssertEqual(fx(down(.grave, 20, .option)), [.previewFavorite(index: 0, fav1)])
            XCTAssertEqual(m.stage, .cyclingFavorites(index: 0))
            XCTAssertEqual(fx(.modifiers([], at: 30)), [.place(fav1), .endSession(.placed)])
        }
    }

    func testAltReleaseConfirmsTabCursor() {
        ctx.currentMonitor = 1
        ctx.wildcardMonitor = 3
        send(down(.tab, 0, .option))
        send(up(.tab, 5))
        XCTAssertEqual(fx(down(.tab, 10, .option)), [.monitorCursor(3)])
        send(up(.tab, 15))
        XCTAssertEqual(send(.modifiers([.option, .shift], at: 18)), InputResult(swallow: false, effects: []),
                       "alt still held: no confirm")
        let r = send(.modifiers([], at: 20))
        XCTAssertFalse(r.swallow)
        XCTAssertEqual(r.effects, [.showPresets(.index(3))])
        XCTAssertEqual(m.stage, .choosingPreset(.index(3)))
        XCTAssertEqual(m.deadline, 20 + 3000)
        // the preset stage then runs as usual; a later release does nothing
        XCTAssertEqual(fx(.modifiers([], at: 30)), [])
        XCTAssertEqual(fx(down(.digit3, 40)), [.showZones(.index(3), .three)])
    }

    func testAltReleaseWithoutCursorStays() {
        ctx.currentMonitor = 1
        send(down(.tab, 0, .option))
        let r = send(.modifiers([], at: 10))
        XCTAssertFalse(r.swallow)
        XCTAssertEqual(r.effects, [])
        XCTAssertEqual(m.stage, .observing)
        // a cursor moved after alt was let go is confirmed by return only (shift for shift+tab must not confirm)
        XCTAssertEqual(fx(down(.tab, 20)), [.monitorCursor(2)])
        XCTAssertEqual(fx(.modifiers([.shift], at: 30)), [])
        XCTAssertEqual(fx(.modifiers([], at: 40)), [])
        XCTAssertEqual(m.stage, .observing)
        XCTAssertEqual(fx(down(.returnKey, 50)), [.showPresets(.index(2))])
    }

    // MARK: - arrows (spec §16.13 ZP-43)

    func testMonitorArrowMovesSpatially() {
        ctx.monitorFrames = sideBySide()
        ctx.currentMonitor = 2
        send(down(.tab, 0, .option))
        XCTAssertEqual(fx(down(.left, 10)), [.monitorCursor(1)])
        XCTAssertEqual(m.deadline, 10 + 3000)
        XCTAssertEqual(fx(down(.right, 20)), [.monitorCursor(2)])
        XCTAssertEqual(fx(down(.right, 30)), [.monitorCursor(3)])
        XCTAssertEqual(m.stage, .observing)
        // stacked: 1 above 2, 3 to the right of 2, a little higher (1 lies beyond ±45° up from 3)
        ctx.monitorFrames = [Rect(x: 0, y: 0, width: 1000, height: 800), Rect(x: 0, y: 800, width: 1000, height: 800),
                             Rect(x: 1000, y: 600, width: 1000, height: 800)]
        send(down(.escape, 40))
        ctx.currentMonitor = 1
        send(down(.tab, 100, .option))
        XCTAssertEqual(fx(down(.down, 110)), [.monitorCursor(2)])
        XCTAssertEqual(fx(down(.right, 120)), [.monitorCursor(3)])
        XCTAssertEqual(fx(down(.up, 130)), [.reject(.noMonitorInDirection)], "1 is beyond 45° from 3")
        XCTAssertEqual(fx(down(.left, 140)), [.monitorCursor(2)])
        XCTAssertEqual(fx(down(.up, 150)), [.monitorCursor(1)])
    }

    func testMonitorArrowNoNeighbourRejects() {
        ctx.monitorFrames = sideBySide()
        ctx.currentMonitor = 3
        send(down(.tab, 0, .option))
        for key in [PhysicalKey.right, .up, .down] {
            let r = send(down(key, 10))
            XCTAssertTrue(r.swallow, key.name)
            XCTAssertEqual(r.effects, [.reject(.noMonitorInDirection)], key.name)
        }
        XCTAssertEqual(m.stage, .observing)
        XCTAssertEqual(m.deadline, 3000, "a reject does not renew the deadline")
        XCTAssertEqual(fx(down(.left, 20)), [.monitorCursor(2)])
        XCTAssertEqual(fx(down(.left, 30)), [.monitorCursor(1)])
        XCTAssertEqual(fx(down(.left, 40)), [.reject(.noMonitorInDirection)], "no wrap for arrows")
    }

    func testMonitorReturnConfirmsCursor() {
        ctx.monitorFrames = sideBySide()
        ctx.currentMonitor = 2
        send(down(.tab, 0, .option))
        XCTAssertEqual(fx(down(.returnKey, 5)), [.reject(.unexpectedKey)], "no cursor yet: return means nothing")
        send(down(.right, 10))
        XCTAssertEqual(fx(down(.returnKey, 20)), [.showPresets(.index(3))])
        XCTAssertEqual(m.stage, .choosingPreset(.index(3)))
    }

    func testObservationArrowsNoLongerFocus() {
        ctx.monitorFrames = sideBySide()
        ctx.currentMonitor = 2
        send(down(.tab, 0, .option))
        XCTAssertEqual(fx(down(.left, 10)), [.monitorCursor(1)])
        XCTAssertEqual(fx(down(.up, 20)), [.reject(.noMonitorInDirection)])
        for (key, dir) in [(PhysicalKey.h, Direction.west), (.j, .south), (.k, .north), (.l, .east)] {
            XCTAssertEqual(fx(down(key, 30)), [.focus(dir)], key.name)
        }
    }

    func testPresetArrowStartsOnRecent() {
        ctx.lastPreset = .q
        send(down(.tab, 0, .option))
        send(down(.digit2, 10))
        let r = send(down(.down, 20))
        XCTAssertTrue(r.swallow)
        XCTAssertEqual(r.effects, [.presetCursor(.index(2), .q)], "the first arrow only shows the cursor")
        XCTAssertEqual(m.stage, .choosingPreset(.index(2)))
        XCTAssertEqual(m.deadline, 20 + 3000)
        XCTAssertEqual(fx(down(.right, 30)), [.presetCursor(.index(2), .w)])
    }

    func testPresetArrowStartsOnOneWithoutRecent() {
        send(down(.tab, 0, .option))
        send(down(.digit2, 10))
        XCTAssertEqual(fx(down(.right, 20)), [.presetCursor(.index(2), .one)])
        XCTAssertEqual(fx(down(.right, 30)), [.presetCursor(.index(2), .two)])
        XCTAssertEqual(fx(down(.down, 40)), [.presetCursor(.index(2), .w)])
        XCTAssertEqual(fx(down(.down, 50)), [.presetCursor(.index(2), .s)])
        XCTAssertEqual(fx(down(.left, 60)), [.presetCursor(.index(2), .a)])
    }

    func testPresetArrowEdgeRejects() {
        var c = ZonepadConfiguration.defaults
        c.presets[.two] = nil
        c.presets[.w] = nil
        c.presets[.s] = nil
        m = InputMachine(configuration: c.keysHeld)
        send(down(.tab, 0, .option))
        send(down(.digit1, 10))
        XCTAssertEqual(fx(down(.left, 20)), [.presetCursor(.index(1), .one)])
        XCTAssertEqual(fx(down(.left, 30)), [.reject(.cursorAtEdge)])
        XCTAssertEqual(fx(down(.up, 40)), [.reject(.cursorAtEdge)])
        XCTAssertEqual(m.deadline, 20 + 3000)
        XCTAssertEqual(fx(down(.right, 50)), [.presetCursor(.index(1), .three)], "absent 2 is skipped")
        XCTAssertEqual(fx(down(.left, 60)), [.presetCursor(.index(1), .one)])
        // the middle column below 2 is absent all the way down
        send(down(.right, 70))  // 3
        XCTAssertEqual(fx(down(.down, 80)), [.presetCursor(.index(1), .e)])
        XCTAssertEqual(fx(down(.left, 90)), [.presetCursor(.index(1), .q)], "absent w is skipped")
        XCTAssertEqual(fx(down(.right, 100)), [.presetCursor(.index(1), .e)])
        XCTAssertEqual(fx(down(.right, 110)), [.reject(.cursorAtEdge)])
    }

    func testPresetReturnWithoutCursorTakesTheRecentSplit() {
        // §16.25 ZP-104: replaces the v1 「return = focus the monitor」 on the preset screen
        ctx.lastPreset = .q
        send(down(.tab, 0, .option))
        send(down(.digit2, 10))
        XCTAssertEqual(fx(down(.returnKey, 20)), [.showZones(.index(2), .q)])
        XCTAssertEqual(m.stage, .choosingZones(.index(2), .q))
    }

    func testPresetReturnWithCursorPicksPreset() {
        send(down(.tab, 0, .option))
        send(down(.digit2, 10))
        send(down(.right, 20))  // 1
        send(down(.right, 30))  // 2
        XCTAssertEqual(fx(down(.returnKey, 40)), [.showZones(.index(2), .two)])
        XCTAssertEqual(m.stage, .choosingZones(.index(2), .two))
        XCTAssertEqual(fx(down(.digit1, 50)), pv([1], preset: .two))
        XCTAssertEqual(fx(up(.digit1, 60)), placed([1], preset: .two))
    }

    func testZoneArrowMovesSpatiallySkippingLocked() {
        ctx.locked = [2]
        enterZones()  // quad 1 2 / q w (slots 1 2 4 5)
        XCTAssertEqual(fx(down(.right, 10)), pv([1]), "the first arrow shows the cursor on the first free zone")
        XCTAssertEqual(m.deadline, 10 + 3000)
        XCTAssertEqual(fx(down(.right, 20)), pv([5]), "locked 2 is skipped; w lies within 45°")
        XCTAssertEqual(fx(down(.left, 30)), pv([4]))
        XCTAssertEqual(fx(down(.up, 40)), pv([1]))
        XCTAssertEqual(fx(down(.up, 50)), [.reject(.cursorAtEdge)])
        XCTAssertEqual(fx(down(.down, 60)), pv([4]))
        // tab continues from the same cursor
        XCTAssertEqual(fx(down(.tab, 70)), pv([5]))
        XCTAssertEqual(fx(down(.up, 80)), pv([1]), "north of w: locked 2 skipped, 1 is on the 45° edge")
        XCTAssertEqual(fx(down(.returnKey, 90)), placed([1]))
    }

    func testBackResetsCursor() {
        ctx.currentMonitor = 2
        send(down(.tab, 0, .option))
        XCTAssertEqual(fx(down(.tab, 10, .option)), [.monitorCursor(3)])
        XCTAssertEqual(fx(down(.returnKey, 20)), [.showPresets(.index(3))])
        XCTAssertEqual(fx(down(.right, 30)), [.presetCursor(.index(3), .one)])
        XCTAssertEqual(fx(down(.right, 35)), [.presetCursor(.index(3), .two)])
        XCTAssertEqual(fx(down(.escape, 40)), [.showObservation])
        // the monitor cursor is gone: return means nothing, releasing alt confirms nothing, tab starts over
        XCTAssertEqual(fx(down(.returnKey, 50)), [.reject(.unexpectedKey)])
        XCTAssertEqual(fx(.modifiers([], at: 55)), [])
        XCTAssertEqual(m.stage, .observing)
        XCTAssertEqual(fx(down(.tab, 60, .option)), [.monitorCursor(3)])
        XCTAssertEqual(fx(down(.digit2, 70)), [.showPresets(.index(2))])
        XCTAssertEqual(fx(down(.right, 80)), [.presetCursor(.index(2), .one)], "the preset cursor starts over")
        // zone cursor: back to the presets and in again drops it
        send(down(.digit3, 90))
        XCTAssertEqual(fx(down(.tab, 100)), pv([1]))
        XCTAssertEqual(fx(down(.escape, 110)), [.showPresets(.index(2))])
        XCTAssertEqual(fx(down(.returnKey, 120)), [.reject(.noRecentPreset)],
                       "the preset cursor was reset too (no recent split: refused, §16.25)")
    }

    // MARK: - wildcard preset tab fallback (spec §16.12, §16.16)

    func testPresetTabOrientationDefaultOnlyWithoutHistory() {
        ctx.orientations = [1: .landscape, 2: .portrait, 3: .landscape]
        send(down(.tab, 0, .option))
        send(down(.digit2, 10))
        XCTAssertEqual(fx(down(.tab, 20)), [.showZones(.index(2), .s)], "portrait, no history → rows-2")
        send(down(.escape, 30)); send(down(.escape, 35)); send(down(.digit1, 40))
        XCTAssertEqual(fx(down(.tab, 50)), [.showZones(.index(1), .two)], "landscape, no history → halves")
        // any history wins, whatever the orientation
        ctx.lastPreset = .q
        send(down(.escape, 60)); send(down(.escape, 70))
        send(down(.digit2, 80))
        XCTAssertEqual(fx(down(.tab, 90)), [.showZones(.index(2), .q)])
        // `0` uses the current monitor's orientation
        ctx.lastPreset = nil
        ctx.currentMonitor = 2
        XCTAssertEqual(ctx.recentPreset(for: .current, configuration: .defaults), .s)
        ctx.currentMonitor = nil
        XCTAssertNil(ctx.recentPreset(for: .current, configuration: .defaults), "orientation unknown: no fallback")
        // wildcard off: the last preset only
        XCTAssertNil(ctx.recentPreset(for: .index(2), configuration: wildcardOff()))
        // fallback preset missing from the configuration: nothing
        var c = ZonepadConfiguration.defaults
        c.presets[.s] = nil
        XCTAssertNil(ctx.recentPreset(for: .index(2), configuration: c))
        XCTAssertEqual(ctx.recentPreset(for: .index(1), configuration: c), .two)
        // history exists but is missing from the configuration: no orientation fallback either
        ctx.lastPreset = .s
        XCTAssertNil(ctx.recentPreset(for: .index(1), configuration: c))
    }

    // MARK: - §16.20 ZP-49 zone keys follow the grid characters

    func testZoneStageQKeyIsZoneFour() {
        enterZones(preset: .q)
        send(up(.q, 5))  // the preset key goes up first
        XCTAssertEqual(fx(down(.q, 10)), pv([4], preset: .q))
        XCTAssertEqual(fx(up(.q, 20)), placed([4], preset: .q))
    }

    func testSixSplitLeftAndRightTwoThirdsKeys() {
        enterZones(preset: .q)
        send(up(.q, 5))
        XCTAssertEqual(fx(down(.digit1, 10)), pv([1], preset: .q))
        XCTAssertEqual(fx(down(.w, 20)), pv([1, 2, 4, 5], preset: .q))  // 1+w
        XCTAssertEqual(fx(up(.w, 30)), pv([1], preset: .q))
        XCTAssertEqual(fx(down(.w, 40)), pv([1, 2, 4, 5], preset: .q))
        XCTAssertEqual(fx(up(.digit1, 50)), [])
        XCTAssertEqual(fx(up(.w, 60)), placed([1, 2, 4, 5], preset: .q))
        enterZones(preset: .q)
        send(up(.q, 5))
        XCTAssertEqual(fx(down(.digit2, 10)), pv([2], preset: .q))
        XCTAssertEqual(fx(down(.e, 20)), pv([2, 3, 5, 6], preset: .q))  // 2+e
        XCTAssertEqual(fx(up(.digit2, 30)), [])
        XCTAssertEqual(fx(up(.e, 40)), placed([2, 3, 5, 6], preset: .q))
    }

    func testSixSplitOnlyGridCharacters() {
        enterZones(preset: .q)
        send(up(.q, 5))
        // 4–6 name the same slots as q w e but the grid wrote letters; a s d are not in the grid
        for k in [PhysicalKey.digit4, .digit5, .digit6] { XCTAssertEqual(fx(down(k, 10)), [.reject(.unexpectedKey)], k.name) }
        XCTAssertEqual(fx(down(.a, 20)), [.reject(.zoneNotInPreset(7))])
        XCTAssertEqual(m.stage, .choosingZones(.index(2), .q))
    }

    func testPresetKeyUpNotZoneInput() {
        enterZones(preset: .q)  // q still held: it chose the 6-split
        XCTAssertEqual(fx(down(.digit1, 10)), pv([1], preset: .q))
        let r = send(up(.q, 15))
        XCTAssertTrue(r.swallow)
        XCTAssertEqual(r.effects, [], "the preset key's keyUp is not a zone release")
        XCTAssertEqual(fx(down(.w, 20)), pv([1, 2, 4, 5], preset: .q))
        XCTAssertEqual(fx(up(.w, 30)), pv([1], preset: .q))
        XCTAssertEqual(fx(up(.digit1, 300)), placed([1], preset: .q))  // past the release grace
        // released before any zone key: nothing at all
        enterZones(preset: .q)
        XCTAssertEqual(fx(up(.q, 5)), [])
        XCTAssertEqual(m.stage, .choosingZones(.index(2), .q))
    }

    /// §16.24 regression: a user who writes `[presets.3] grid = ["12","34"]` keeps the old digit keys exactly.
    func testUserDigitQuartersKeepTheOldKeys() throws {
        var c = ZonepadConfiguration.defaults
        c.presets[.three] = try PresetGrid(name: "quarters", rows: ["12", "34"])
        m = InputMachine(configuration: c.keysHeld)
        enterZones()
        send(up(.digit3, 5))
        XCTAssertEqual(fx(down(.digit4, 10)), pv([4]), "4 = bottom right in the user's grid")
        XCTAssertEqual(fx(down(.q, 15)), [.reject(.unexpectedKey)], "q is not written in 12/34")
        XCTAssertEqual(fx(down(.digit1, 20)), pv([1, 2, 3, 4]))
        XCTAssertEqual(fx(up(.digit4, 30)), [])
        XCTAssertEqual(fx(up(.digit1, 40)), placed([1, 2, 3, 4]))
        enterZones()
        send(up(.digit3, 5))
        XCTAssertEqual(fx(down(.digit3, 10)), pv([3]), "3 = bottom left")
        XCTAssertEqual(fx(up(.digit3, 20)), placed([3]))
    }

    func testZoneCursorReadingOrder() throws {
        var c = ZonepadConfiguration.defaults
        c.presets[.q] = try PresetGrid(name: "sixths", rows: ["1 2 5", "3 4 6"])  // a user-written digit grid
        m = InputMachine(configuration: c.keysHeld)
        enterZones(preset: .q)
        var order: [Int] = []
        for i in 0..<7 {
            guard case .preview(_, _, let z, _)? = fx(down(.tab, 10 + i)).first, let only = z.first else { return XCTFail() }
            order.append(only)
        }
        XCTAssertEqual(order, [1, 2, 5, 3, 4, 6, 1], "top → bottom, left → right, wrapping")
        XCTAssertEqual(fx(down(.tab, 30, .shift)), pv([6], preset: .q))
        // locked zones are skipped in the same order
        ctx.locked = [5]
        XCTAssertEqual(fx(down(.tab, 40, .shift)), pv([4], preset: .q))
        XCTAssertEqual(fx(down(.tab, 41, .shift)), pv([3], preset: .q))
        XCTAssertEqual(fx(down(.tab, 42, .shift)), pv([2], preset: .q))
    }
}

// MARK: - §16.24 ZP-98 4-way split keys 1 2 / q w

extension InputMachineTests {
    func testQuarterZoneKeysAreOneTwoQW() {
        enterZones()  // preset 3
        send(up(.digit3, 5))
        XCTAssertEqual(fx(down(.digit3, 10)), [.reject(.zoneNotInPreset(3))], "3 is no zone any more: beep")
        XCTAssertEqual(fx(down(.digit4, 12)), [.reject(.unexpectedKey)], "4 names q's slot but the grid wrote q: beep")
        XCTAssertEqual(m.stage, .choosingZones(.index(2), .three))
        XCTAssertEqual(fx(down(.q, 20)), pv([4]))
        XCTAssertEqual(fx(up(.q, 30)), placed([4]))
    }

    func testQuarterMergesByHolding() {
        // 1 held, w → whole; let w go → 1 again; w again, release both → whole
        enterZones()
        send(up(.digit3, 5))
        XCTAssertEqual(fx(down(.digit1, 10)), pv([1]))
        XCTAssertEqual(fx(down(.w, 20)), pv([1, 2, 4, 5]))
        XCTAssertEqual(fx(up(.w, 30)), pv([1]))
        XCTAssertEqual(fx(down(.w, 40)), pv([1, 2, 4, 5]))
        XCTAssertEqual(fx(up(.digit1, 50)), [])
        XCTAssertEqual(fx(up(.w, 60)), placed([1, 2, 4, 5]))
        // q held, w → bottom half
        enterZones()
        send(up(.digit3, 5))
        XCTAssertEqual(fx(down(.q, 10)), pv([4]))
        XCTAssertEqual(fx(down(.w, 20)), pv([4, 5]))
        XCTAssertEqual(fx(up(.q, 30)), [])
        XCTAssertEqual(fx(up(.w, 40)), placed([4, 5]))
        // 1 held, q → left half
        enterZones()
        send(up(.digit3, 5))
        send(down(.digit1, 10))
        XCTAssertEqual(fx(down(.q, 20)), pv([1, 4]))
        send(up(.digit1, 30))
        XCTAssertEqual(fx(up(.q, 40)), placed([1, 4]))
    }

    func testQuarterPresetKeyUpIsNotAZone() {
        enterZones()  // 3 still held: it chose the 4-way split
        XCTAssertEqual(fx(down(.digit2, 10)), pv([2]))
        XCTAssertEqual(fx(up(.digit3, 15)), [], "the preset key's keyUp is not a zone release")
        XCTAssertEqual(fx(down(.w, 20)), pv([2, 5]))
        XCTAssertEqual(fx(up(.w, 30)), pv([2]))
        XCTAssertEqual(fx(up(.digit2, 300)), placed([2]))
    }
}
