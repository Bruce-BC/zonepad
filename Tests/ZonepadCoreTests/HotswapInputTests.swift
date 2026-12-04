import XCTest
@testable import ZonepadCore

/// spec §30 ZP-108: on the monitor numbers a second monitor key pressed within `[hotswap] chord_ms` while the first is
/// still held swaps the two monitors' windows once both keys are up. The first key still decides on its keyDown.
final class HotswapInputTests: XCTestCase {
    var m = InputMachine(configuration: .defaults)
    var ctx = InputContext(monitorCount: 3, currentMonitor: 1)
    var chord: Millis { ZonepadConfiguration.defaults.hotswap.chordMs }

    @discardableResult func dn(_ k: PhysicalKey, _ t: Millis) -> [InputEffect] {
        m.handle(.keyDown(KeyStroke(key: k, modifiers: []), at: t), context: ctx).effects
    }
    @discardableResult func up(_ k: PhysicalKey, _ t: Millis) -> [InputEffect] {
        m.handle(.keyUp(k, at: t), context: ctx).effects
    }
    /// prefix at t=0 (numbers shown), released at t=1.
    func prefix() {
        _ = m.handle(.keyDown(KeyStroke(key: .tab, modifiers: .option), at: 0), context: ctx)
        _ = m.handle(.keyUp(.tab, at: 1), context: ctx)
    }

    func testDefaults() {
        XCTAssertTrue(ZonepadConfiguration.defaults.hotswap.enabled)
        XCTAssertEqual(ZonepadConfiguration.defaults.hotswap.chordMs, 50)
    }

    func testSingleMonitorKeyStillDecidesOnKeyDown() {
        prefix()
        XCTAssertEqual(dn(.digit2, 100), [], "§30.10 ③: the preset screen waits while a chord can come")
        XCTAssertEqual(m.stage, .choosingPreset(.index(2)), "the decision is still the first keyDown")
        XCTAssertEqual(dn(.digit3, 100 + chord + 1), [.showZones(.index(2), .three)],
                       "a preset key (no tick came yet) goes straight to the zones")
    }

    // §30.10 ③: no flash of presets before the chord — the preset screen shows when the window ends or the key goes up

    func testHeldBackPresetScreenShowsOnTheTickAfterTheChordWindow() {
        prefix()
        dn(.digit2, 100)
        XCTAssertEqual(m.deadline, 100 + chord, "a tick is asked for when the window ends")
        XCTAssertEqual(m.handle(.tick(at: 100 + chord - 1), context: ctx).effects, [])
        XCTAssertEqual(m.handle(.tick(at: 100 + chord), context: ctx).effects, [.showPresets(.index(2))])
        XCTAssertEqual(m.handle(.tick(at: 100 + chord + 5), context: ctx).effects, [], "once")
        XCTAssertEqual(m.stage, .choosingPreset(.index(2)))
    }

    func testHeldBackPresetScreenShowsWhenTheKeyGoesUp() {
        prefix()
        dn(.digit2, 100)
        XCTAssertEqual(up(.digit2, 120), [.showPresets(.index(2))])
        XCTAssertEqual(m.handle(.tick(at: 100 + chord), context: ctx).effects, [], "nothing left to show")
    }

    func testChordNeverShowsThePresetScreen() {
        prefix()
        dn(.digit1, 100)
        XCTAssertEqual(dn(.digit2, 120), [.showHotswap(1, 2)], "straight from the numbers to the swap marks")
        XCTAssertEqual(m.handle(.tick(at: 100 + chord + 1), context: ctx).effects, [])
    }

    func testOneMonitorOrDisabledShowsThePresetsAtOnce() {
        ctx = InputContext(monitorCount: 1, currentMonitor: 1)
        prefix()
        XCTAssertEqual(dn(.digit1, 100), [.showPresets(.index(1))], "no chord possible with one monitor")
        var c = ZonepadConfiguration.defaults
        c.hotswap.enabled = false
        m = InputMachine(configuration: c)
        ctx = InputContext(monitorCount: 3, currentMonitor: 1)
        prefix()
        XCTAssertEqual(dn(.digit1, 100), [.showPresets(.index(1))])
    }

    // §30.10 ④: both keys up together = swap; one up first and the other held on = the held one's presets

    func testKeysLetGoOneAfterTheOtherGoToTheLastMonitorsPresets() {
        prefix()
        dn(.digit1, 100); dn(.digit2, 110)
        XCTAssertEqual(up(.digit1, 200), [])
        XCTAssertEqual(up(.digit2, 200 + 2 * chord + 1), [.showPresets(.index(2))], "no swap: monitor 2 chooses")
        XCTAssertEqual(m.stage, .choosingPreset(.index(2)))
    }

    func testHoldingOnAfterThePartnerWentUpTurnsIntoPresetsLive() {
        prefix()
        dn(.digit3, 100); dn(.digit1, 110)
        up(.digit3, 200)
        XCTAssertEqual(m.deadline, 200 + 2 * chord)
        XCTAssertEqual(m.handle(.tick(at: 200 + 2 * chord - 1), context: ctx).effects, [])
        XCTAssertEqual(m.handle(.tick(at: 200 + 2 * chord), context: ctx).effects, [.showPresets(.index(1))],
                       "the ⇄ goes away while the key is still down")
        XCTAssertEqual(up(.digit1, 400), [], "letting go later changes nothing")
        XCTAssertEqual(m.stage, .choosingPreset(.index(1)))
    }

    func testKeysLetGoWithinTheReleaseWindowSwap() {
        prefix()
        dn(.digit1, 100); dn(.digit2, 110)
        up(.digit2, 200)
        XCTAssertEqual(up(.digit1, 200 + 2 * chord), [.hotswap(1, 2), .endSession(.hotswapped)], "edge included")
    }

    func testTwoMonitorKeysTogetherShowTheSwapThenSwapOnRelease() {
        prefix()
        dn(.digit1, 100)
        XCTAssertEqual(dn(.digit2, 100 + chord), [.showHotswap(1, 2)], "within chord_ms (edge included)")
        XCTAssertEqual(m.stage, .hotswapping(1, 2))
        XCTAssertEqual(up(.digit1, 200), [], "one key still down")
        XCTAssertEqual(up(.digit2, 210), [.hotswap(1, 2), .endSession(.hotswapped)])
        XCTAssertEqual(m.stage, .idle)
    }

    func testReleaseOrderDoesNotMatter() {
        prefix()
        dn(.digit3, 100); dn(.digit1, 110)
        XCTAssertEqual(up(.digit1, 150), [])
        XCTAssertEqual(up(.digit3, 160), [.hotswap(3, 1), .endSession(.hotswapped)])
    }

    func testSecondKeyAfterTheWindowIsThePresetKeyAsBefore() {
        prefix()
        dn(.digit1, 100)
        XCTAssertEqual(dn(.digit2, 100 + chord + 1), [.showZones(.index(1), .two)], "a rollover past chord_ms = preset 2")
    }

    func testSecondKeyAfterTheFirstWasReleasedIsThePresetKey() {
        prefix()
        dn(.digit1, 100); up(.digit1, 110)
        XCTAssertEqual(dn(.digit2, 120), [.showZones(.index(1), .two)])
    }

    func testNonMonitorKeyWithinTheWindowIsThePresetKey() {
        prefix()
        dn(.digit1, 100)
        XCTAssertEqual(dn(.q, 110), [.showZones(.index(1), .q)])
    }

    func testSameMonitorTwiceBeepsAndGoesBackToTheNumbers() {
        ctx.currentMonitor = 2
        prefix()
        dn(.digit2, 100)
        XCTAssertEqual(dn(.digit0, 110), [.reject(.unexpectedKey), .showObservation], "0 = monitor 2 here: A+A")
        XCTAssertEqual(m.stage, .observing)
    }

    func testZeroResolvesToTheCurrentMonitor() {
        ctx.currentMonitor = 3
        prefix()
        dn(.digit0, 100)
        XCTAssertEqual(dn(.digit1, 110), [.showHotswap(3, 1)])
    }

    func testZeroWithoutACurrentMonitorBeeps() {
        ctx.currentMonitor = nil
        prefix()
        dn(.digit0, 100)
        XCTAssertEqual(dn(.digit1, 110), [.reject(.unexpectedKey), .showObservation])
    }

    func testMissingMonitorBeeps() {
        prefix()
        dn(.digit1, 100)
        XCTAssertEqual(dn(.digit4, 110), [.reject(.monitorOutOfRange(4)), .showObservation])
        ctx = InputContext(monitorCount: 1, currentMonitor: 1)
        m = InputMachine(configuration: .defaults)
        prefix()
        dn(.digit1, 100)
        XCTAssertEqual(dn(.digit2, 110), [.reject(.monitorOutOfRange(2)), .showObservation], "one monitor only")
    }

    func testEscDuringTheChordGoesBackToTheNumbersAndMovesNothing() {
        prefix()
        dn(.digit1, 100); dn(.digit2, 110)
        XCTAssertEqual(dn(.escape, 120), [.showObservation])
        XCTAssertEqual(up(.digit1, 130), [])
        XCTAssertEqual(up(.digit2, 140), [], "no swap after esc")
        XCTAssertEqual(m.stage, .observing)
    }

    func testThirdMonitorKeyDuringTheChordBeeps() {
        prefix()
        dn(.digit1, 100); dn(.digit2, 110)
        XCTAssertEqual(dn(.digit3, 115), [.reject(.unexpectedKey)])
        XCTAssertEqual(m.stage, .hotswapping(1, 2))
    }

    func testDisabledKeepsTheOldBehaviour() {
        var c = ZonepadConfiguration.defaults
        c.hotswap.enabled = false
        m = InputMachine(configuration: c)
        prefix()
        dn(.digit1, 100)
        XCTAssertEqual(dn(.digit2, 105), [.showZones(.index(1), .two)])
    }

    func testChordWindowFollowsTheSetting() {
        var c = ZonepadConfiguration.defaults
        c.hotswap.chordMs = 150
        m = InputMachine(configuration: c)
        prefix()
        dn(.digit1, 100)
        XCTAssertEqual(dn(.digit2, 240), [.showHotswap(1, 2)])
    }

    func testArmedStageReadsTheChordToo() {
        var c = ZonepadConfiguration.defaults
        c.showOnPrefix = false
        m = InputMachine(configuration: c)
        prefix()
        XCTAssertEqual(m.stage, .armed)
        dn(.digit2, 100)
        XCTAssertEqual(dn(.digit1, 120), [.showHotswap(2, 1)])
    }

    func testRepeatOfTheHeldKeysIsSwallowedQuietly() {
        prefix()
        dn(.digit1, 100); dn(.digit2, 110)
        let r = m.handle(.keyDown(KeyStroke(key: .digit2, modifiers: [], isRepeat: true), at: 400), context: ctx)
        XCTAssertTrue(r.swallow)
        XCTAssertEqual(r.effects, [])
    }

    func testTimeoutWhileHeldEndsWithoutSwapping() {
        prefix()
        dn(.digit1, 100); dn(.digit2, 110)
        let t = 110 + ZonepadConfiguration.defaults.modalTimeoutMs
        XCTAssertEqual(m.handle(.tick(at: t), context: ctx).effects, [.endSession(.timedOut)])
        XCTAssertEqual(up(.digit1, t + 1), [])
        XCTAssertEqual(up(.digit2, t + 2), [])
    }

    func testConfigurationParsesAndChecksTheRange() throws {
        let c = try ConfigurationLoader.parse("[hotswap]\nenabled = false\nchord_ms = 80\n").0
        XCTAssertFalse(c.hotswap.enabled)
        XCTAssertEqual(c.hotswap.chordMs, 80)
        XCTAssertThrowsError(try ConfigurationLoader.parse("[hotswap]\nchord_ms = 500\n"))
        XCTAssertNoThrow(try ConfigurationLoader.parse("[hotswap]\nbogus = 1\n"), "an unknown key is ignored, like elsewhere")
        XCTAssertThrowsError(try ConfigurationLoader.parse("[hotswap]\nchord_ms = 10\n"))
    }
}

extension ZonepadConfiguration {
    /// The older input suites send keyDowns without keyUps (every key stays held), a few ms apart; with the §30 chord on,
    /// a held monitor key and the next digit would read as a hotswap. Those suites run with the chord off — the chord and
    /// its regressions (a later or released key is the preset key, as before) are this file's tests.
    var keysHeld: ZonepadConfiguration {
        var c = self
        c.hotswap.enabled = false
        return c
    }
}
