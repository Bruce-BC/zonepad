import CoreGraphics
import XCTest
import ZonepadCore
@testable import ZonepadKit

final class FakeOverlay: OverlayPort {
    enum Event: Equatable { case show(OverlayScene), hide }
    var events: [Event] = []
    /// false = the overlay is still held back by `overlay_delay_ms`.
    var isPresented = true
    /// Runs inside `show` (e.g. to advance a fake clock as drawing would, or to log call order).
    var onShow: ((OverlayScene) -> Void)?
    func show(_ scene: OverlayScene) { events.append(.show(scene)); onShow?(scene) }
    /// §16.2: counts forced commits of the first frame; `onFlush` runs inside.
    var flushes = 0
    var onFlush: (() -> Void)?
    func flush() { flushes += 1; onFlush?() }
    func hide() { events.append(.hide) }
    var scenes: [OverlayScene] { events.compactMap { if case .show(let s) = $0 { return s }; return nil } }
    var lastScene: OverlayScene? { scenes.last }
}

final class SessionControllerTests: XCTestCase {
    var now: Millis = 1_000

    /// v1 key flow: the first prefix only arms, the second shows the monitor numbers (spec §16.2 off).
    var silentArmed: ZonepadConfiguration {
        var c = ZonepadConfiguration.defaults
        c.showOnPrefix = false
        return c
    }

    /// v1 scenes (§16.9) without the §16.12 keycap and orientation fallback.
    var silentArmedWildcardOff: ZonepadConfiguration {
        var c = silentArmed
        c.wildcardEnabled = false
        return c
    }

    func makeSession(_ r: Rig, _ o: FakeOverlay, config: ZonepadConfiguration = .defaults) -> SessionController {
        SessionController(service: r.service, overlay: o, feedback: r.fb, clock: { [unowned self] in self.now },
                          configuration: config)
    }

    @discardableResult
    func down(_ s: SessionController, _ key: PhysicalKey, _ mods: Modifiers = []) -> Bool {
        now += 10
        return s.handle(.keyDown(KeyStroke(key: key, modifiers: mods), at: now))
    }

    @discardableResult
    func up(_ s: SessionController, _ key: PhysicalKey) -> Bool {
        now += 10
        return s.handle(.keyUp(key, at: now))
    }

    func tap(_ s: SessionController, _ key: PhysicalKey, _ mods: Modifiers = []) {
        down(s, key, mods); up(s, key)
    }

    func prefix(_ s: SessionController) { tap(s, .tab, .option) }

    func win(_ x: Double, _ y: Double) -> FakeWindow { FakeWindow(frame: Rect(x: x, y: y, width: 400, height: 300)) }

    func zoneFrames(_ display: DisplayInfo, _ grid: PresetGrid, gap: Double = 1) -> [Int: Rect] {
        Dictionary(uniqueKeysWithValues: grid.zones.map {
            ($0, LayoutEngine.frame(for: grid.cells(of: $0)!, in: grid, usable: display.visibleFrame, gap: gap))
        })
    }

    func testSessionCapturesTargetAtPrefixOnly() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        let first = win(100, 100), second = win(500, 500)
        r.ax.focused = first
        prefix(s)
        r.ax.focused = second  // focus changes after the prefix
        tap(s, .digit1); tap(s, .digit3); tap(s, .digit1)
        XCTAssertEqual(first.setFrameCalls, [r.expected("1.3.1")])
        XCTAssertFalse(second.touched)
    }

    func testSessionShowsScenesInOrder() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o, config: silentArmedWildcardOff)
        r.ax.focused = win(100, 100)
        XCTAssertTrue(down(s, .tab, .option)); up(s, .tab)
        XCTAssertTrue(o.scenes.isEmpty, "armed shows nothing")
        prefix(s)
        let ordered = [FakeDisplays.left, FakeDisplays.mid, FakeDisplays.builtin]
        XCTAssertEqual(o.lastScene, .observation(displays: ordered))
        tap(s, .digit1)
        XCTAssertEqual(o.lastScene, .presets(display: FakeDisplays.left, presets: ZonepadConfiguration.defaults.presets, recent: nil))
        tap(s, .digit3)
        let grid = DefaultPresets.all[.three]!
        let frames = zoneFrames(FakeDisplays.left, grid)
        XCTAssertEqual(o.lastScene, .zones(display: FakeDisplays.left, grid: grid, frames: frames,
                                           lit: [], pending: [], rejected: []))
        // frames shown are exactly the placement targets
        XCTAssertEqual(frames[1], r.expected("1.3.1"))
        down(s, .digit1)
        XCTAssertEqual(o.lastScene, .zones(display: FakeDisplays.left, grid: grid, frames: frames,
                                           lit: [1], pending: [], rejected: []))
        down(s, .digit2)
        XCTAssertEqual(o.lastScene, .zones(display: FakeDisplays.left, grid: grid, frames: frames,
                                           lit: [1, 2], pending: [], rejected: []))
    }

    func testSessionPlacesAndHides() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        let w = win(100, 100); r.ax.focused = w
        prefix(s); tap(s, .digit2); tap(s, .digit3)
        down(s, .digit1); down(s, .digit2)
        XCTAssertTrue(w.setFrameCalls.isEmpty, "nothing moves while keys are held")
        up(s, .digit1)
        XCTAssertTrue(w.setFrameCalls.isEmpty)
        up(s, .digit2)
        XCTAssertEqual(w.setFrameCalls, [r.expected("2.3.12")])
        XCTAssertEqual(o.events.last, .hide)
        XCTAssertNil(s.deadline)
        XCTAssertFalse(down(s, .digit1), "idle again: keys pass through")
    }

    func testSessionCancelHidesWithoutMove() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o, config: silentArmedWildcardOff)
        let w = win(100, 100); r.ax.focused = w
        prefix(s); prefix(s); tap(s, .digit1)
        // §16.10: esc steps back to the monitor numbers, then ends the session (was: one esc cancels)
        XCTAssertTrue(down(s, .escape)); up(s, .escape)
        XCTAssertEqual(o.lastScene, .observation(displays: [FakeDisplays.left, FakeDisplays.mid, FakeDisplays.builtin]))
        XCTAssertTrue(down(s, .escape)); up(s, .escape)
        XCTAssertEqual(o.events.last, .hide)
        XCTAssertFalse(w.touched)
        XCTAssertEqual(r.fb.beeps, 0)
    }

    func testSessionTimeoutHidesThroughTick() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        r.ax.focused = win(100, 100)
        prefix(s); prefix(s)
        let d = try! XCTUnwrap(s.deadline)
        now = d - 1; s.tick()
        XCTAssertNotEqual(o.events.last, .hide)
        now = d; s.tick()
        XCTAssertEqual(o.events.last, .hide)
        XCTAssertNil(s.deadline)
    }

    func testDeleteInPresetsShowsMonitorNumbers() {  // §16.10 (was testBackToArmedHidesOverlay: delete hid the overlay)
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o, config: wildcardOff)  // §16.9 scenes without the §16.12 keycap / fallback
        r.ax.focused = win(100, 100)
        prefix(s); tap(s, .digit1)
        tap(s, .delete)
        XCTAssertEqual(o.lastScene, .observation(displays: [FakeDisplays.left, FakeDisplays.mid, FakeDisplays.builtin]))
        XCTAssertFalse(s.isIdle)
        tap(s, .digit2)
        XCTAssertEqual(o.lastScene, .presets(display: FakeDisplays.mid, presets: ZonepadConfiguration.defaults.presets, recent: nil))
    }

    func testSessionRejectMarksRedAndBeeps() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        let w = win(100, 100); r.ax.focused = w
        prefix(s); tap(s, .digit1); tap(s, .digit3)
        down(s, .digit1); down(s, .w)
        let grid = DefaultPresets.all[.three]!
        // §16.11: 1+w lights the whole screen and is placed, no longer rejected
        XCTAssertEqual(o.lastScene, .zones(display: FakeDisplays.left, grid: grid,
                                           frames: zoneFrames(FakeDisplays.left, grid),
                                           lit: [1, 2, 4, 5], pending: [], rejected: []))
        up(s, .digit1); up(s, .w)
        XCTAssertEqual(r.fb.beeps, 0)
        XCTAssertTrue(w.touched)
    }

    func testRejectedKeyBeepsAndKeepsStage() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o, config: wildcardOff)  // §16.9 scenes without the §16.12 keycap / fallback
        r.ax.focused = win(100, 100)
        prefix(s)
        XCTAssertTrue(down(s, .digit7))  // monitor 7 is not connected
        XCTAssertEqual(r.fb.beeps, 1)
        tap(s, .digit1)
        XCTAssertEqual(o.lastScene, .presets(display: FakeDisplays.left, presets: ZonepadConfiguration.defaults.presets, recent: nil))
    }

    func testSessionPresetReturnWithoutRecentKeepsTheSession() {
        // §16.25 ZP-104: return = tab on the preset screen — no recent split (and no §16.12 orientation default):
        // a beep, the session goes on, no focus
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o, config: wildcardOff)
        let source = win(100, 100); r.ax.focused = source
        let onBuiltin = FakeWindow(frame: Rect(x: 2000, y: 100, width: 400, height: 300))
        r.ax.add(id: 7, onBuiltin)
        prefix(s); tap(s, .digit3); tap(s, .returnKey)
        XCTAssertEqual(onBuiltin.focusCalls, 0)
        XCTAssertEqual(r.fb.beeps, 1)
        XCTAssertFalse(s.isIdle)
        XCTAssertNotEqual(o.events.last, .hide)
        XCTAssertFalse(source.touched)
    }

    func testCurrentMonitorResolvesFromCapturedWindow() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o, config: wildcardOff)  // §16.9 scenes without the §16.12 keycap / fallback
        let w = FakeWindow(frame: Rect(x: 2000, y: 100, width: 400, height: 300)); r.ax.focused = w  // on builtin
        prefix(s)
        r.ax.focused = win(100, 100)
        tap(s, .digit0)
        XCTAssertEqual(o.lastScene, .presets(display: FakeDisplays.builtin, presets: ZonepadConfiguration.defaults.presets, recent: nil))
        tap(s, .digit2); tap(s, .digit2)
        XCTAssertEqual(w.setFrameCalls, [r.expected("3.2.2")])
    }

    func testIdleFocusChordFocuses() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        let source = win(100, 100); r.ax.focused = source; r.ax.add(id: 1, source)
        let east = win(900, 100); r.ax.add(id: 2, east)
        XCTAssertTrue(down(s, .l, .option)); up(s, .l)  // §20.3: alt+l = east
        XCTAssertEqual(east.focusCalls, 1)
        XCTAssertTrue(o.events.isEmpty)
    }

    func testResetReturnsToIdleAndHides() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        let w = win(100, 100); r.ax.focused = w
        prefix(s); tap(s, .digit1); tap(s, .digit3)
        s.reset()
        XCTAssertEqual(o.events.last, .hide)
        XCTAssertNil(s.deadline)
        XCTAssertFalse(down(s, .digit1), "idle after reset: keys pass through")
        XCTAssertFalse(w.touched)
    }

    func testCurrentMonitorWithoutTargetWindowEndsSession() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        r.ax.focused = nil  // nothing focused at the prefix
        prefix(s)
        XCTAssertTrue(down(s, .digit0))
        XCTAssertEqual(r.fb.beeps, 1)
        XCTAssertEqual(o.events.last, .hide)
        XCTAssertTrue(s.isIdle, "the machine leaves the preset stage instead of swallowing keys until the timeout")
        XCTAssertNil(s.deadline)
        XCTAssertTrue(up(s, .digit0), "the keyUp of the swallowed 0 is still swallowed")
        XCTAssertFalse(down(s, .q), "ordinary typing passes again")
        XCTAssertEqual(r.fb.beeps, 1)
    }

    func testStaleCancelFromEffectSideDoesNotEndANewerSession() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        var queue: [() -> Void] = []
        s.schedule = { queue.append($0) }  // effects run later (main); the cancel hop runs inline (tap thread)
        r.ax.focused = nil
        prefix(s); tap(s, .digit0)  // session 1 waits in the preset stage
        tap(s, .escape)             // §16.10: back to the monitor numbers
        tap(s, .escape)             // ends session 1 on the tap thread
        prefix(s)                   // session 2 armed before main ran session 1's effects
        queue.forEach { $0() }
        XCTAssertFalse(s.isIdle, "session 1's cancel must not end session 2")
    }

    func testResetKeepsOrphanKeyUpsSwallowed() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        r.ax.focused = win(100, 100)
        XCTAssertTrue(down(s, .tab, .option))  // prefix held while the tap is disabled
        s.reset()
        XCTAssertTrue(up(s, .tab), "its keyUp is swallowed as its keyDown was")
        XCTAssertFalse(up(s, .tab))
    }

    func testConfigurationUpdateDefersUntilIdle() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        r.ax.focused = win(100, 100)
        var next = ZonepadConfiguration.defaults
        next.gap = 7
        prefix(s); tap(s, .digit1)
        s.updateConfiguration(next)
        XCTAssertEqual(r.service.configuration.gap, 1, "service keeps the session's configuration")
        tap(s, .digit3); tap(s, .digit1)
        XCTAssertEqual(r.service.configuration.gap, 7, "applied after the session ends")
        s.updateConfiguration(.defaults)
        XCTAssertEqual(r.service.configuration.gap, 1, "applied at once when idle")
    }

    func testEffectsRunThroughScheduler() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        var queue: [() -> Void] = []
        s.schedule = { queue.append($0) }
        let w = win(100, 100); r.ax.focused = w
        XCTAssertTrue(down(s, .tab, .option))
        up(s, .tab)
        tap(s, .digit1); tap(s, .digit3); tap(s, .digit1)
        XCTAssertTrue(o.events.isEmpty, "no UI or AX work inside handle()")
        XCTAssertFalse(w.touched)
        queue.forEach { $0() }
        XCTAssertEqual(w.setFrameCalls, [r.expected("1.3.1")])
        XCTAssertEqual(o.events.last, .hide)
    }

    func testTapEventConversionUsesKeycodeAndDeviceIndependentModifiers() {
        // 0x80000 = option, 0x20 = left-option device bit, 0x100 = non-coalesced bit
        let flags = CGEventFlags(rawValue: 0x80000 | 0x20 | 0x100)
        XCTAssertEqual(EventTapController.inputEvent(type: .keyDown, keyCode: 48, flags: flags, autorepeat: 0, at: 5),
                       .keyDown(KeyStroke(key: .tab, modifiers: .option, isRepeat: false), at: 5))
        XCTAssertEqual(EventTapController.inputEvent(type: .keyDown, keyCode: 18, flags: [], autorepeat: 1, at: 6),
                       .keyDown(KeyStroke(key: .digit1, modifiers: [], isRepeat: true), at: 6))
        XCTAssertEqual(EventTapController.inputEvent(type: .keyUp, keyCode: 18, flags: flags, autorepeat: 0, at: 7),
                       .keyUp(.digit1, at: 7))
    }

    func testFlagsChangedMapsToModifiersEventNotSwallowed() {
        // option down (0x80000 + left-option device bit 0x20), then everything released
        let optionDown = CGEventFlags(rawValue: 0x80000 | 0x20 | 0x100)
        XCTAssertEqual(EventTapController.inputEvent(type: .flagsChanged, keyCode: 58, flags: optionDown, autorepeat: 0, at: 8),
                       .modifiers(.option, at: 8))
        XCTAssertEqual(EventTapController.inputEvent(type: .flagsChanged, keyCode: 58, flags: CGEventFlags(rawValue: 0x100),
                                                     autorepeat: 0, at: 9),
                       .modifiers([], at: 9))
        // the handler sees the event, but a flagsChanged is never swallowed even when the handler says so
        var seen: [InputEvent] = []
        let swallowAll: (InputEvent) -> Bool = { seen.append($0); return true }
        XCTAssertFalse(EventTapController.route(type: .flagsChanged, keyCode: 58, flags: [], autorepeat: 0, at: 10,
                                                handler: swallowAll))
        XCTAssertEqual(seen, [.modifiers([], at: 10)])
        XCTAssertTrue(EventTapController.route(type: .keyDown, keyCode: 18, flags: [], autorepeat: 0, at: 11,
                                               handler: swallowAll), "key events still follow the handler")
        XCTAssertFalse(EventTapController.route(type: .null, keyCode: 0, flags: [], autorepeat: 0, at: 12,
                                                handler: swallowAll), "other types pass through untouched")
        XCTAssertEqual(seen.count, 2)
    }

    func testAltReleaseThroughTheTapConfirmsTheTabMovedMonitorCursor() {
        // §16.14 through the tap routing: alt+tab (prefix) → tab with alt held → alt released = monitor chosen
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        r.ax.focused = win(100, 100)
        func route(_ type: CGEventType, _ code: Int64, _ flags: CGEventFlags) -> Bool {
            now += 10
            return EventTapController.route(type: type, keyCode: code, flags: flags, autorepeat: 0, at: now) { s.handle($0) }
        }
        let alt = CGEventFlags(rawValue: 0x80000 | 0x20)
        XCTAssertFalse(route(.flagsChanged, 58, alt), "alt down is passed on")
        XCTAssertTrue(route(.keyDown, 48, alt)); _ = route(.keyUp, 48, alt)  // prefix: numbers
        XCTAssertTrue(route(.keyDown, 48, alt)); _ = route(.keyUp, 48, alt)  // tab moves the cursor (alt held)
        XCTAssertEqual(o.lastScene, .observation(displays: ordered, wildcard: 1, cursor: 1))
        XCTAssertFalse(route(.flagsChanged, 58, []), "alt release is passed on")
        XCTAssertEqual(o.lastScene, .presets(display: FakeDisplays.left, presets: ZonepadConfiguration.defaults.presets,
                                             recent: .two, cursor: nil), "releasing alt confirmed monitor 1")
    }

    func testHandleOffMainUsesCachedCountAndSchedulesEffects() {
        final class RecordingDisplays: DisplayPort {
            let key: DispatchSpecificKey<Bool>
            let lock = NSLock()
            var callsOnTapQueue = 0
            init(key: DispatchSpecificKey<Bool>) { self.key = key }
            func displays() -> [DisplayInfo] {
                lock.lock(); defer { lock.unlock() }
                if DispatchQueue.getSpecific(key: key) == true { callsOnTapQueue += 1 }
                return [FakeDisplays.builtin, FakeDisplays.mid, FakeDisplays.left]
            }
        }
        let tapKey = DispatchSpecificKey<Bool>()
        let tapQueue = DispatchQueue(label: "test.tap")
        tapQueue.setSpecific(key: tapKey, value: true)
        let effects = DispatchQueue(label: "test.effects")
        let displays = RecordingDisplays(key: tapKey)
        let ax = FakeAccessibility(), fb = FakeFeedback(), o = FakeOverlay()
        let w = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300)); ax.focused = w
        let service = PlacementService(accessibility: ax, displays: displays, feedback: fb,
                                       mover: ImmediateMover(), configuration: .defaults)
        var t: Millis = 0
        let s = SessionController(service: service, overlay: o, feedback: fb, clock: { t }, configuration: .defaults)
        s.schedule = { effects.async(execute: $0) }
        effects.sync { s.refreshDisplayCount() }
        var swallowed: [Bool] = []
        tapQueue.sync {
            func key(_ k: PhysicalKey, _ m: Modifiers = []) {
                t += 10; swallowed.append(s.handle(.keyDown(KeyStroke(key: k, modifiers: m), at: t)))
                t += 10; swallowed.append(s.handle(.keyUp(k, at: t)))
            }
            key(.tab, .option); key(.digit1); key(.digit3); key(.digit1)
        }
        effects.sync {}
        XCTAssertEqual(swallowed, Array(repeating: true, count: 8))
        XCTAssertEqual(displays.callsOnTapQueue, 0, "handle() never queries DisplayPort on the tap thread")
        let ordered = MonitorOrdering.ordered(displays.displays(), order: .leftToRight)
        let expected = try! PlacementPlanner.target(for: ZoneAddress.parse("1.3.1")!, displays: ordered,
                                                    currentIndex: nil, configuration: .defaults).frame
        XCTAssertEqual(w.setFrameCalls, [expected])
        XCTAssertEqual(o.events.last, .hide)
    }

    func testCachedDisplayCountBoundsMonitorChoice() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o, config: wildcardOff)  // §16.9 scenes without the §16.12 keycap / fallback
        r.ax.focused = win(100, 100)
        s.displayCount.value = 3
        prefix(s)  // session start re-reads the count (3) on the effect side
        XCTAssertEqual(s.displayCount.value, 3)
        s.displayCount.value = 1  // e.g. a display was unplugged and the cache refreshed
        XCTAssertTrue(down(s, .digit2))
        XCTAssertEqual(r.fb.beeps, 1, "monitor 2 is out of range for a cached count of 1")
        up(s, .digit2)
        s.refreshDisplayCount()
        XCTAssertEqual(s.displayCount.value, 3)
        tap(s, .digit2)
        XCTAssertEqual(o.lastScene, .presets(display: FakeDisplays.mid, presets: ZonepadConfiguration.defaults.presets, recent: nil))
    }

    // MARK: - recent split on tab (§16.9 ZP-38)

    func testPresetsSceneMarksRecent() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o, config: wildcardOff)  // §16.9 scenes without the §16.12 keycap / fallback
        let w = win(100, 100); r.ax.focused = w  // on mid
        let presets = ZonepadConfiguration.defaults.presets
        prefix(s); tap(s, .digit2)
        XCTAssertEqual(o.lastScene, .presets(display: FakeDisplays.mid, presets: presets, recent: nil))
        tap(s, .q); tap(s, .digit1)
        XCTAssertEqual(w.setFrameCalls, [r.expected("2.q.1")])
        prefix(s); tap(s, .digit2)
        XCTAssertEqual(o.lastScene, .presets(display: FakeDisplays.mid, presets: presets, recent: .q))
        // another monitor without its own record: the last preset on any monitor
        tap(s, .escape); tap(s, .digit1)
        XCTAssertEqual(o.lastScene, .presets(display: FakeDisplays.left, presets: presets, recent: .q))
    }

    func testTabAfterPlacementSelectsSamePreset() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        let w = win(100, 100); r.ax.focused = w  // on mid
        // place 2.q.12 with the merge gesture
        prefix(s); tap(s, .digit2); tap(s, .q)
        down(s, .digit1); down(s, .digit2); up(s, .digit1); up(s, .digit2)
        XCTAssertEqual(w.setFrameCalls, [r.expected("2.q.12")])
        XCTAssertTrue(s.isIdle)
        // prefix 2 tab → the zones of preset q on mid
        let q = DefaultPresets.all[.q]!
        prefix(s); tap(s, .digit2)
        XCTAssertTrue(down(s, .tab)); up(s, .tab)
        XCTAssertEqual(o.lastScene, .zones(display: FakeDisplays.mid, grid: q, frames: zoneFrames(FakeDisplays.mid, q),
                                           lit: [], pending: [], rejected: []))
        XCTAssertEqual(r.fb.beeps, 0)
        // then the zone keys as usual
        tap(s, .w)  // §16.20: zone 5 of 123/qwe
        XCTAssertEqual(w.setFrameCalls.last, r.expected("2.q.5"))

        // move the window to builtin with preset w: `0` + tab now follows the window's monitor
        prefix(s); tap(s, .digit3); tap(s, .w); tap(s, .digit1)
        XCTAssertEqual(w.setFrameCalls.last, r.expected("3.w.1"))
        let wGrid = DefaultPresets.all[.w]!
        prefix(s); tap(s, .digit0)
        XCTAssertEqual(o.lastScene, .presets(display: FakeDisplays.builtin, presets: ZonepadConfiguration.defaults.presets,
                                             recent: .w))
        tap(s, .tab)
        XCTAssertEqual(o.lastScene, .zones(display: FakeDisplays.builtin, grid: wGrid,
                                           frames: zoneFrames(FakeDisplays.builtin, wGrid), lit: [], pending: [], rejected: []))
        tap(s, .escape); tap(s, .escape)  // zones → presets → numbers
        // 2026-12-02 user bug: tab follows the latest split on any monitor — mid now gets w too
        tap(s, .digit2); tap(s, .tab)
        XCTAssertEqual(o.lastScene, .zones(display: FakeDisplays.mid, grid: wGrid, frames: zoneFrames(FakeDisplays.mid, wGrid),
                                           lit: [], pending: [], rejected: []))
        XCTAssertEqual(r.fb.beeps, 0)
    }

    func testPresetTabWithoutRecentBeeps() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o, config: wildcardOff)  // §16.9 scenes without the §16.12 keycap / fallback
        r.ax.focused = win(100, 100)
        prefix(s); tap(s, .digit2)
        XCTAssertTrue(down(s, .tab)); up(s, .tab)
        XCTAssertEqual(r.fb.beeps, 1)
        XCTAssertEqual(o.lastScene, .presets(display: FakeDisplays.mid, presets: ZonepadConfiguration.defaults.presets,
                                             recent: nil))
    }

    func testCLIPlacementCountsAsRecent() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        let w = win(100, 100); r.ax.focused = w
        _ = r.service.place(.parse("1.e.1")!, window: w)  // e.g. `zonepad place 1.e.1`
        prefix(s); tap(s, .digit1)
        XCTAssertEqual(o.lastScene, .presets(display: FakeDisplays.left, presets: ZonepadConfiguration.defaults.presets,
                                             recent: .e))
    }

    func testMachTimeToMillis() {
        // Apple silicon timebase 125/3: 24 MHz ticks
        XCTAssertEqual(MonotonicClock.millis(fromMachTime: 24_000_000, numer: 125, denom: 3), 1_000)
        XCTAssertEqual(MonotonicClock.millis(fromMachTime: 5_000_000, numer: 1, denom: 1), 5)
        let a = MonotonicClock.millis(fromMachTime: mach_absolute_time())
        let b = Int(DispatchTime.now().uptimeNanoseconds / 1_000_000)
        XCTAssertLessThanOrEqual(abs(a - b), 2, "event timestamps share the DispatchTime uptime base")
        XCTAssertLessThanOrEqual(abs(MonotonicClock.now() - b), 2)
    }

    func testTimestampUnitSelfCalibrates() {
        // Apple silicon: 1e9 ticks at 24 MHz = 41.67 s = 41_666_666_666 ns
        let machNow: UInt64 = 1_000_000_000, nanosNow: UInt64 = 41_666_666_666
        XCTAssertEqual(MonotonicClock.timestampUnit(eventTimestamp: 999_990_000, machNow: machNow, nanosNow: nanosNow),
                       .machTicks)
        XCTAssertEqual(MonotonicClock.timestampUnit(eventTimestamp: 41_666_600_000, machNow: machNow, nanosNow: nanosNow),
                       .nanoseconds)
        // an event slightly in the future of both samples still resolves
        XCTAssertEqual(MonotonicClock.timestampUnit(eventTimestamp: 41_666_700_000, machNow: machNow, nanosNow: nanosNow),
                       .nanoseconds)
        XCTAssertEqual(MonotonicClock.millis(eventTimestamp: 41_666_000_000, unit: .nanoseconds), 41_666)
        XCTAssertEqual(MonotonicClock.millis(eventTimestamp: 24_000_000, unit: .machTicks),
                       MonotonicClock.millis(fromMachTime: 24_000_000))
        // both bases convert to the same "now" in ms
        let m = mach_absolute_time(), n = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        XCTAssertLessThanOrEqual(abs(MonotonicClock.millis(eventTimestamp: m, unit: .machTicks)
                                     - MonotonicClock.millis(eventTimestamp: n, unit: .nanoseconds)), 2)
    }

    func testImplausibleEventTimestampFallsBackToNowWithoutCaching() {
        let m = mach_absolute_time(), n = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let now = MonotonicClock.millis(fromMachTime: m)
        // a plausible event decides the unit and is used as is
        let ok = MonotonicClock.eventMillis(timestamp: m, cached: nil, machNow: m, nanosNow: n)
        XCTAssertLessThanOrEqual(abs(ok.millis - now), 2)
        XCTAssertNotNil(ok.unit)
        // far in the future (> 10 s from now): now is used, nothing cached from it
        let future = MonotonicClock.eventMillis(timestamp: UInt64.max / 2, cached: nil, machNow: m, nanosNow: n)  // no overflow at any uptime
        XCTAssertEqual(future.millis, now)
        XCTAssertNil(future.unit)
        // a cached unit that no longer fits this event: now is used, the cached unit is kept
        let other: MonotonicClock.TimestampUnit = n > m * 2 ? .nanoseconds : .machTicks
        let event = other == .nanoseconds ? m : n  // the event is in the other base
        if n > m * 2 {  // Apple silicon: the two bases differ ≈ 41.7×, so the mismatch is > 10 s after boot
            let stale = MonotonicClock.eventMillis(timestamp: event, cached: other, machNow: m, nanosNow: n)
            XCTAssertEqual(stale.millis, now)
            XCTAssertEqual(stale.unit, other)
        }
        // zero timestamp: now, cache untouched
        let zero = MonotonicClock.eventMillis(timestamp: 0, cached: .machTicks, machNow: m, nanosNow: n)
        XCTAssertEqual(zero.millis, now)
        XCTAssertEqual(zero.unit, .machTicks)
    }

    // MARK: - v1.1 session effects (plan Task 3: spec §16.2–16.6, §17.6)

    func favConfig(_ list: [String], pinning: Bool = true) -> ZonepadConfiguration {
        var c = ZonepadConfiguration.defaults
        c.favorites = list.map { ZoneAddress.parse($0)! }
        c.pinningEnabled = pinning
        return c
    }

    /// Places `w` at `address` through the service (records a pin) and lists it as visible.
    func pinned(_ r: Rig, _ w: FakeWindow, at address: String, id: Int) {
        _ = r.service.place(.parse(address)!, window: w)
        r.ax.add(id: id, w)
    }

    func testPrefixShowsObservationBeforeCapturingTarget() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        r.ax.focused = win(100, 100)
        var log: [String] = []
        o.onShow = { scene in if case .observation = scene { log.append("show observation") } }
        o.onFlush = { log.append("flush") }
        r.ax.onFocusedWindow = { log.append("focusedWindow") }
        r.ax.onVisibleWindows = { log.append("visibleWindows") }
        down(s, .tab, .option)
        // §16.12: the window list for the wildcard keycap is read after the capture, then the numbers are redrawn
        XCTAssertEqual(log, ["show observation", "flush", "focusedWindow", "visibleWindows", "show observation"],
                       "the numbers are committed to the screen before any AX query")
        // the target is still the window focused at the prefix
        tap(s, .digit2); tap(s, .digit3); tap(s, .digit1)
        XCTAssertEqual((r.ax.focused!).setFrameCalls, [r.expected("2.3.1")])
        XCTAssertEqual(o.flushes, 1, "only the session's first frame is forced")
    }

    func testSilentArmedStillCapturesTarget() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o, config: silentArmed)
        let w = win(100, 100); r.ax.focused = w
        prefix(s)
        XCTAssertTrue(o.scenes.isEmpty)
        r.ax.focused = win(500, 500)
        prefix(s); tap(s, .digit0); tap(s, .digit3); tap(s, .digit1)
        XCTAssertEqual(w.setFrameCalls, [r.expected("2.3.1")], "captured at the first prefix even with nothing shown")
    }

    func testFavoritePreviewSceneAndPlate() {
        let r = Rig(); let o = FakeOverlay()
        let s = makeSession(r, o, config: favConfig(["1.3.12", "2.q.1"]))
        let plate = FakePlate(); s.plate = plate
        let w = win(100, 100); r.ax.focused = w
        prefix(s)
        tap(s, .grave)
        let three = DefaultPresets.all[.three]!
        XCTAssertEqual(o.lastScene, .zones(display: FakeDisplays.left, grid: three, frames: zoneFrames(FakeDisplays.left, three),
                                           lit: [1, 2], pending: [], rejected: [], locked: [], caption: "★1 1.3.12"))
        XCTAssertEqual(plate.shownFrames.last, r.expected("1.3.12"))
        tap(s, .tab)
        let q = DefaultPresets.all[.q]!
        XCTAssertEqual(o.lastScene, .zones(display: FakeDisplays.mid, grid: q, frames: zoneFrames(FakeDisplays.mid, q),
                                           lit: [1], pending: [], rejected: [], locked: [], caption: "★2 2.q.1"))
        XCTAssertEqual(plate.shownFrames.last, r.expected("2.q.1"))
        XCTAssertFalse(w.touched, "a preview never moves the window")
        XCTAssertEqual(r.fb.beeps, 0)
    }

    func testFavoriteCommitPlaces() {
        let r = Rig(); let o = FakeOverlay()
        let s = makeSession(r, o, config: favConfig(["1.3.12", "2.q.1"]))
        let w = win(100, 100); r.ax.focused = w
        prefix(s); tap(s, .grave); tap(s, .tab); tap(s, .returnKey)
        XCTAssertEqual(w.setFrameCalls, [r.expected("2.q.1")])
        XCTAssertEqual(o.events.last, .hide)
        XCTAssertTrue(s.isIdle)
        // cmd+tab style: grave with alt still held, then alt released
        down(s, .tab, .option); up(s, .tab)
        down(s, .grave, .option); up(s, .grave)
        now += 10; s.handle(.modifiers([], at: now))
        XCTAssertEqual(w.setFrameCalls.last, r.expected("1.3.12"))
        XCTAssertTrue(s.isIdle)
    }

    func testFavoritesWithLockedZoneLeaveTheCycle() {
        var c = favConfig(["2.3.1", "2.q.6"]); c.pinningOnOccupied = .block
        let r = Rig(); let o = FakeOverlay()
        let s = makeSession(r, o, config: c)
        let other = FakeWindow(frame: Rect(x: 10, y: 10, width: 300, height: 200), pid: 200)
        pinned(r, other, at: "2.3.1", id: 9)
        let w = win(1000, 600); r.ax.focused = w
        prefix(s); tap(s, .grave)
        guard case .zones(_, _, _, _, _, _, _, let caption, _, _) = o.lastScene else { return XCTFail("\(String(describing: o.lastScene))") }
        XCTAssertEqual(caption, "★2 2.q.e", "2.3.1 is covered by a pinned window; the caption keeps the list number")
        tap(s, .returnKey)
        XCTAssertEqual(w.setFrameCalls, [r.expected("2.q.6")])
    }

    func testHintsSceneLabelsAndFocus() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        let a = win(100, 100), b = win(900, 100)
        r.ax.focused = a
        r.ax.add(id: 1, a); r.ax.add(id: 2, b)
        prefix(s); tap(s, .f)
        XCTAssertEqual(o.lastScene, .hints([HintMark(label: "1", frame: a.frame!), HintMark(label: "2", frame: b.frame!)]))
        tap(s, .digit2)
        XCTAssertEqual(b.focusCalls, 1)
        XCTAssertEqual(a.focusCalls, 0)
        XCTAssertEqual(o.events.last, .hide)
        XCTAssertTrue(s.isIdle)
        XCTAssertEqual(r.fb.beeps, 0)
        // at most `labels.count` windows get a label, in label order
        for i in 3...25 { r.ax.add(id: i, win(Double(i) * 10, 400)) }
        prefix(s); tap(s, .f)
        guard case .hints(let marks) = o.lastScene else { return XCTFail() }
        XCTAssertEqual(marks.count, 20)
        XCTAssertEqual(marks.map(\.label).joined(), "12345qwertasdfgzxcvb")
    }

    func testHintOutOfRangeBeeps() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        let a = win(100, 100), b = win(900, 100)
        r.ax.focused = a
        r.ax.add(id: 1, a); r.ax.add(id: 2, b)
        prefix(s); tap(s, .f)
        tap(s, .digit3)  // a configured label, but only two windows
        XCTAssertEqual(r.fb.beeps, 1)
        XCTAssertFalse(a.touched); XCTAssertFalse(b.touched)
        XCTAssertTrue(s.isIdle)
    }

    func testInSessionFocusRetargets() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o, config: wildcardOff)  // §16.9 scenes without the §16.12 keycap / fallback
        let source = win(100, 100)  // on mid (monitor 2)
        let west = win(-1000, 100)  // on left (monitor 1)
        r.ax.focused = source
        r.ax.add(id: 1, source); r.ax.add(id: 2, west)
        prefix(s); tap(s, .h)
        XCTAssertEqual(west.focusCalls, 1)
        XCTAssertFalse(s.isIdle, "the session stays")
        // `0` now means the newly focused window's monitor, and placement moves that window
        tap(s, .digit0)
        XCTAssertEqual(o.lastScene, .presets(display: FakeDisplays.left, presets: ZonepadConfiguration.defaults.presets, recent: nil))
        tap(s, .digit3); tap(s, .digit1)
        XCTAssertEqual(west.setFrameCalls, [r.expected("1.3.1")])
        XCTAssertTrue(source.setFrameCalls.isEmpty)
    }

    /// §16.6 under §16.23 `on_occupied = "block"` (the ZP-35 behaviour, no longer the default).
    var blockConfig: ZonepadConfiguration {
        var c = ZonepadConfiguration.defaults
        c.pinningOnOccupied = .block
        return c
    }

    func testLockedZonesShownAndPassedToMachine() {
        let r = Rig(config: blockConfig); let o = FakeOverlay(); let s = makeSession(r, o, config: blockConfig)
        let other = FakeWindow(frame: Rect(x: 10, y: 10, width: 300, height: 200), pid: 200)
        pinned(r, other, at: "2.3.1", id: 9)
        let w = win(1000, 600); r.ax.focused = w
        prefix(s); tap(s, .digit2); tap(s, .digit3)
        let three = DefaultPresets.all[.three]!
        XCTAssertEqual(o.lastScene, .zones(display: FakeDisplays.mid, grid: three, frames: zoneFrames(FakeDisplays.mid, three),
                                           lit: [], pending: [], rejected: [], locked: [1], caption: nil))
        tap(s, .digit1)
        XCTAssertEqual(r.fb.beeps, 1)
        XCTAssertFalse(w.touched)
        XCTAssertFalse(s.isIdle)
        tap(s, .digit2)
        XCTAssertEqual(w.setFrameCalls, [r.expected("2.3.2")])
    }

    // MARK: - §16.23 ZP-69: on_occupied swap (default) / overlap

    func occupiedConfig(_ policy: OccupiedPolicy) -> ZonepadConfiguration {
        var c = ZonepadConfiguration.defaults
        c.pinningOnOccupied = policy
        return c
    }

    func testSwapIsTheDefaultAndTradesPlaces() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        let other = FakeWindow(frame: Rect(x: 10, y: 10, width: 300, height: 200), pid: 200)
        pinned(r, other, at: "2.3.1", id: 9)
        let w = win(1000, 600); r.ax.focused = w; r.ax.add(id: 1, w)
        prefix(s); tap(s, .digit2); tap(s, .digit3)
        let three = DefaultPresets.all[.three]!
        XCTAssertEqual(o.lastScene, .zones(display: FakeDisplays.mid, grid: three, frames: zoneFrames(FakeDisplays.mid, three),
                                           lit: [], pending: [], rejected: [], locked: [1], caption: nil, pinMark: .swap),
                       "the number with ⇄ instead of the lock")
        tap(s, .digit1)
        XCTAssertEqual(r.fb.beeps, 0)
        XCTAssertTrue(s.isIdle)
        XCTAssertEqual(w.setFrameCalls, [r.expected("2.3.1")])
        XCTAssertEqual(other.setFrameCalls.last, Rect(x: 1000, y: 600, width: 400, height: 300), "the pinned window takes w's place")
    }

    func testSwapTabVisitsFreeZonesFirst() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        let other = FakeWindow(frame: Rect(x: 10, y: 10, width: 300, height: 200), pid: 200)
        pinned(r, other, at: "2.3.1", id: 9)
        let w = win(1000, 600); r.ax.focused = w
        prefix(s); tap(s, .digit2); tap(s, .digit3)
        var lit: [Set<Int>] = []
        for _ in 0..<4 {
            tap(s, .tab)
            guard case .zones(_, _, _, let l, _, _, _, _, _, _) = o.lastScene else { return XCTFail() }
            lit.append(l)
        }
        XCTAssertEqual(lit, [[2], [4], [5], [1]], "the pinned zone comes last (1 2 q w)")
        tap(s, .returnKey)
        XCTAssertEqual(w.setFrameCalls, [r.expected("2.3.1")])
    }

    func testFavoritesOverAPinnedZoneComeLastUnderSwap() {
        let r = Rig(); let o = FakeOverlay()
        let s = makeSession(r, o, config: favConfig(["2.3.1", "2.q.6"]))
        let other = FakeWindow(frame: Rect(x: 10, y: 10, width: 300, height: 200), pid: 200)
        pinned(r, other, at: "2.3.1", id: 9)
        let w = win(1000, 600); r.ax.focused = w
        prefix(s); tap(s, .grave)
        guard case .zones(_, _, _, _, _, _, _, let first, _, _) = o.lastScene else { return XCTFail() }
        XCTAssertEqual(first, "★2 2.q.e")
        tap(s, .tab)  // next favourite
        guard case .zones(_, _, _, _, _, _, _, let second, _, _) = o.lastScene else { return XCTFail() }
        XCTAssertEqual(second, "★1 2.3.1", "still in the cycle, after the free one")
        tap(s, .returnKey)
        XCTAssertEqual(w.setFrameCalls, [r.expected("2.3.1")])
        XCTAssertEqual(other.setFrameCalls.count, 2, "swapped")
    }

    func testOverlapPlacesOnTopAndKeepsBothPins() {
        let c = occupiedConfig(.overlap)
        let r = Rig(config: c); let o = FakeOverlay(); let s = makeSession(r, o, config: c)
        let other = FakeWindow(frame: Rect(x: 10, y: 10, width: 300, height: 200), pid: 200)
        pinned(r, other, at: "2.3.1", id: 9)
        let w = win(1000, 600); r.ax.focused = w
        prefix(s); tap(s, .digit2); tap(s, .digit3)
        guard case .zones(_, _, _, _, _, _, let locked, _, _, let mark) = o.lastScene else { return XCTFail() }
        XCTAssertEqual(locked, [1]); XCTAssertEqual(mark, .overlap)
        tap(s, .digit1)
        XCTAssertEqual(r.fb.beeps, 0)
        XCTAssertEqual(w.setFrameCalls, [r.expected("2.3.1")])
        XCTAssertEqual(other.setFrameCalls.count, 1, "the pinned window stays underneath")
        r.ax.add(id: 1, w)
        let live = r.service.pins.pinnedFrames(windows: r.ax.visibleWindows(), excludingPid: nil, excludingFrame: nil)
        XCTAssertEqual(live.count, 2, "both pins kept")
    }

    func testSwapOverTwoPinnedWindowsOverlapsAndSaysSo() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        let a = FakeWindow(frame: Rect(x: 10, y: 10, width: 300, height: 200), pid: 200)
        let b = FakeWindow(frame: Rect(x: 50, y: 50, width: 300, height: 200), pid: 300)
        pinned(r, a, at: "2.3.1", id: 8)
        pinned(r, b, at: "2.3.2", id: 9)
        let w = win(1000, 600); r.ax.focused = w
        prefix(s); tap(s, .digit2); tap(s, .digit3)
        down(s, .digit1); down(s, .digit2)
        guard case .zones(_, _, _, let lit, _, _, _, let caption, _, _) = o.lastScene else { return XCTFail() }
        XCTAssertEqual(lit, [1, 2])
        XCTAssertEqual(caption, "2 pinned windows — placed on top")
        up(s, .digit2); up(s, .digit1)
        XCTAssertEqual(w.setFrameCalls, [r.expected("2.3.12")])
        XCTAssertEqual(a.setFrameCalls.count, 1); XCTAssertEqual(b.setFrameCalls.count, 1)
        XCTAssertEqual(r.fb.beeps, 0)
    }

    /// Review I3 / §16.23 [제안]: A pinned in 1 and B in 2 on a quad; A over 1-2 → overlap, the preview says so.
    func testSwapWhosePreviousFrameOverlapsTheTargetOverlapsAndSaysSo() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        let b = FakeWindow(frame: Rect(x: 50, y: 50, width: 300, height: 200), pid: 300)
        pinned(r, b, at: "2.3.2", id: 9)
        let a = FakeWindow(frame: Rect(x: 10, y: 10, width: 300, height: 200), pid: 200)
        pinned(r, a, at: "2.3.1", id: 8)
        r.ax.focused = a
        prefix(s); tap(s, .digit2); tap(s, .digit3)
        down(s, .digit1); down(s, .digit2)
        guard case .zones(_, _, _, _, _, _, _, let caption, _, _) = o.lastScene else { return XCTFail() }
        XCTAssertEqual(caption, "Spot taken — placed on top")
        up(s, .digit2); up(s, .digit1)
        XCTAssertEqual(a.setFrameCalls.last, r.expected("2.3.12"))
        XCTAssertEqual(b.setFrameCalls.count, 1, "B stays")
        XCTAssertEqual(r.fb.beeps, 0)
    }

    /// Review minor: a favourite whose placement falls back to overlap says so on its name plate.
    func testFavoriteOverTwoPinnedWindowsSaysItOverlaps() {
        let r = Rig(); let o = FakeOverlay()
        let s = makeSession(r, o, config: favConfig(["2.3.12"]))
        pinned(r, FakeWindow(frame: Rect(x: 10, y: 10, width: 300, height: 200), pid: 200), at: "2.3.1", id: 8)
        pinned(r, FakeWindow(frame: Rect(x: 50, y: 50, width: 300, height: 200), pid: 300), at: "2.3.2", id: 9)
        let w = win(1000, 600); r.ax.focused = w
        prefix(s); tap(s, .grave)
        guard case .zones(_, _, _, _, _, _, _, let caption, _, _) = o.lastScene else { return XCTFail() }
        XCTAssertEqual(caption, "★1 2.3.12 · 2 pinned windows — placed on top")
    }

    func testPinModeOverrideTakesEffectInTheNextSession() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        r.service.pins.occupiedOverride = .block
        let other = FakeWindow(frame: Rect(x: 10, y: 10, width: 300, height: 200), pid: 200)
        pinned(r, other, at: "2.3.1", id: 9)
        let w = win(1000, 600); r.ax.focused = w
        prefix(s); tap(s, .digit2); tap(s, .digit3)
        guard case .zones(_, _, _, _, _, _, _, _, _, let mark) = o.lastScene else { return XCTFail() }
        XCTAssertEqual(mark, .lock)
        tap(s, .digit1)
        XCTAssertEqual(r.fb.beeps, 1)
        XCTAssertFalse(w.touched)
    }

    func testOwnPinNotLocked() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        let w = win(1000, 600)
        pinned(r, w, at: "2.3.1", id: 1)
        r.ax.focused = w
        prefix(s); tap(s, .digit2); tap(s, .digit3)
        guard case .zones(_, _, _, _, _, _, let locked, _, _, _) = o.lastScene else { return XCTFail() }
        XCTAssertEqual(locked, [], "the window being moved does not lock its own zone")
        tap(s, .digit1)
        XCTAssertEqual(r.fb.beeps, 0)
        XCTAssertEqual(w.setFrameCalls.count, 2)
    }

    func testPinningOffNoLocks() {
        var c = ZonepadConfiguration.defaults; c.pinningEnabled = false
        let r = Rig(config: c); let o = FakeOverlay(); let s = makeSession(r, o, config: c)
        let other = FakeWindow(frame: Rect(x: 10, y: 10, width: 300, height: 200), pid: 200)
        pinned(r, other, at: "2.3.1", id: 9)
        let w = win(1000, 600); r.ax.focused = w
        prefix(s); tap(s, .digit2); tap(s, .digit3)
        guard case .zones(_, _, _, _, _, _, let locked, _, _, _) = o.lastScene else { return XCTFail() }
        XCTAssertEqual(locked, [])
        tap(s, .digit1)
        XCTAssertEqual(w.setFrameCalls, [r.expected("2.3.1")])
        XCTAssertEqual(r.fb.beeps, 0)
    }

    func testPlaceRechecksLocks() {
        let r = Rig(config: blockConfig); let o = FakeOverlay(); let s = makeSession(r, o, config: blockConfig)
        let w = win(1000, 600); r.ax.focused = w
        prefix(s); tap(s, .digit2); tap(s, .digit3)
        // a window lands on zone 1 after the zones were shown (e.g. a CLI place)
        let other = FakeWindow(frame: Rect(x: 10, y: 10, width: 300, height: 200), pid: 200)
        pinned(r, other, at: "2.3.1", id: 9)
        down(s, .digit1); up(s, .digit1)
        XCTAssertEqual(r.fb.beeps, 1, "the placement re-checks the locks")
        XCTAssertFalse(w.touched)
        XCTAssertTrue(s.isIdle)
        XCTAssertEqual(o.events.last, .hide)
    }

    func testPlaceFullScreenStillWorksWithPinning() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        let w = win(100, 100); w.isFullScreen = true
        w.onExitFullScreen = { [unowned w] in w.isFullScreen = false }
        r.ax.focused = w
        prefix(s); tap(s, .digit2); tap(s, .digit3); tap(s, .digit1)
        XCTAssertEqual(w.exitFullScreenCalls, 1)
        r.sched.runAll()
        XCTAssertEqual(w.setFrameCalls, [r.expected("2.3.1")])
        XCTAssertEqual(r.fb.beeps, 0)
    }

    func testLatencyMeasured() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        r.ax.focused = win(100, 100)
        XCTAssertNil(s.lastPrefixLatencyMs)
        o.onShow = { [unowned self] _ in self.now += 7 }
        o.onFlush = { [unowned self] in self.now += 5 }  // the forced commit counts: the timer stops after it
        r.ax.onFocusedWindow = { [unowned self] in self.now += 400 }  // a slow AX call after the frame does not
        down(s, .tab, .option); up(s, .tab)
        XCTAssertEqual(s.lastPrefixLatencyMs, 12)
        XCTAssertEqual(s.lastPrefixDelayMs, 0)
        tap(s, .digit1)  // later scenes of the same session do not count
        XCTAssertEqual(s.lastPrefixLatencyMs, 12)
        tap(s, .escape); tap(s, .escape)
        o.onShow = { [unowned self] _ in self.now += 3 }
        o.onFlush = nil
        down(s, .tab, .option)
        XCTAssertEqual(s.lastPrefixLatencyMs, 3, "the last prefix")
    }

    func testLatencyNotesOverlayDelay() {  // `overlay_delay_ms` holds the frame back: doctor says so
        var c = ZonepadConfiguration.defaults; c.overlayDelayMs = 120
        let r = Rig(config: c); let o = FakeOverlay(); let s = makeSession(r, o, config: c)
        r.ax.focused = win(100, 100)
        o.isPresented = false
        down(s, .tab, .option)
        XCTAssertEqual(s.lastPrefixLatencyMs, 0)
        XCTAssertEqual(s.lastPrefixDelayMs, 120)
        XCTAssertEqual(CommandHandler.prefixLatencyLine(s.lastPrefixLatencyMs, delayedMs: s.lastPrefixDelayMs),
                       "prefix → overlay: 0 ms (delayed 120 ms by overlay_delay_ms, not included)")
    }

    // MARK: - wildcard and cursors (spec §16.12, §16.13, §16.14)

    var wildcardOff: ZonepadConfiguration {
        var c = ZonepadConfiguration.defaults
        c.wildcardEnabled = false
        return c
    }

    let ordered = [FakeDisplays.left, FakeDisplays.mid, FakeDisplays.builtin]

    func testObservationSceneMarksWildcard() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        r.ax.focused = win(100, 100)  // on mid
        r.ax.add(id: 5, FakeWindow(frame: Rect(x: -1900, y: -150, width: 1000, height: 800), pid: 200))  // fills left
        prefix(s)
        XCTAssertEqual(o.scenes.first, .observation(displays: ordered), "the first frame never waits for the window list")
        XCTAssertEqual(o.lastScene, .observation(displays: ordered, wildcard: 3, cursor: nil),
                       "mid holds only the target, builtin is empty: tab will pick builtin")
        tap(s, .tab)
        XCTAssertEqual(o.lastScene, .observation(displays: ordered, wildcard: 3, cursor: 3))
        tap(s, .escape)
        XCTAssertTrue(s.isIdle)
        // no empty monitor: no keycap, tab goes to the next number
        r.ax.add(id: 6, FakeWindow(frame: Rect(x: 1920, y: 25, width: 1512, height: 957), pid: 300))  // fills builtin
        r.ax.add(id: 7, FakeWindow(frame: Rect(x: 0, y: 25, width: 1920, height: 1055), pid: 400))  // fills mid
        prefix(s)
        XCTAssertEqual(o.lastScene, .observation(displays: ordered, wildcard: nil, cursor: nil))
        tap(s, .tab)
        XCTAssertEqual(o.lastScene, .observation(displays: ordered, wildcard: nil, cursor: 3))
        XCTAssertEqual(r.fb.beeps, 0)
    }

    func testObservationSceneWithoutWildcardWhenOff() {
        let r = Rig(config: wildcardOff); let o = FakeOverlay(); let s = makeSession(r, o, config: wildcardOff)
        r.ax.focused = win(100, 100)
        var listed = 0
        r.ax.onVisibleWindows = { listed += 1 }
        prefix(s)
        XCTAssertEqual(o.lastScene, .observation(displays: ordered))
        XCTAssertEqual(o.scenes.count, 1, "nothing changed after the capture: no second draw")
        XCTAssertEqual(listed, 0, "wildcard off: no window list is read for it")
        tap(s, .tab)
        XCTAssertEqual(o.lastScene, .observation(displays: ordered, wildcard: nil, cursor: 3))
    }

    func testSceneCarriesCursor() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        r.ax.focused = win(100, 100)  // on mid; no other window: every monitor is empty → wildcard = left (1)
        let presets = ZonepadConfiguration.defaults.presets
        prefix(s)
        XCTAssertEqual(o.lastScene, .observation(displays: ordered, wildcard: 1, cursor: nil))
        tap(s, .right)
        XCTAssertEqual(o.lastScene, .observation(displays: ordered, wildcard: 1, cursor: 3))
        tap(s, .left)
        XCTAssertEqual(o.lastScene, .observation(displays: ordered, wildcard: 1, cursor: 2))
        tap(s, .returnKey)
        // nothing placed yet: the landscape default `2` is the tab preset
        XCTAssertEqual(o.lastScene, .presets(display: FakeDisplays.mid, presets: presets, recent: .two, cursor: nil))
        tap(s, .down)
        XCTAssertEqual(o.lastScene, .presets(display: FakeDisplays.mid, presets: presets, recent: .two, cursor: .two))
        tap(s, .down)
        XCTAssertEqual(o.lastScene, .presets(display: FakeDisplays.mid, presets: presets, recent: .two, cursor: .w))
        // esc back to the numbers drops the cursors
        tap(s, .escape)
        XCTAssertEqual(o.lastScene, .observation(displays: ordered, wildcard: 1, cursor: nil))
        // cmd+tab style: tab with alt held, then releasing alt opens that monitor's presets
        down(s, .tab, .option); up(s, .tab)
        XCTAssertEqual(o.lastScene, .observation(displays: ordered, wildcard: 1, cursor: 1))
        now += 10
        XCTAssertFalse(s.handle(.modifiers([], at: now)))
        XCTAssertEqual(o.lastScene, .presets(display: FakeDisplays.left, presets: presets, recent: .two, cursor: nil))
        tap(s, .tab); tap(s, .digit1)
        XCTAssertEqual(r.ax.focused!.setFrameCalls, [r.expected("1.2.1")])
        XCTAssertEqual(r.fb.beeps, 0)
    }

    /// h j k l drop the machine's monitor cursor (the stage is entered again): the ring must go too, whether or not
    /// the focus moved (review fix: return / alt release / tab would otherwise not match the ring on screen).
    func testFocusKeyClearsMonitorCursor() {
        for config in [ZonepadConfiguration.defaults, wildcardOff] {
            let r = Rig(config: config); let o = FakeOverlay(); let s = makeSession(r, o, config: config)
            let source = win(100, 100)  // on mid
            let west = win(-1000, 100)  // on left
            r.ax.focused = source
            r.ax.add(id: 1, source); r.ax.add(id: 2, west)
            prefix(s)
            tap(s, .tab)
            if case .observation(_, _, let cursor, _) = o.lastScene { XCTAssertNotNil(cursor) } else { XCTFail("numbers") }
            tap(s, .h)  // moves the focus west
            XCTAssertEqual(west.focusCalls, 1)
            guard case .observation(_, _, let afterMove, _) = o.lastScene else { return XCTFail("numbers") }
            XCTAssertNil(afterMove, "focus moved: no ring")
            tap(s, .tab)
            tap(s, .k)  // nothing above: the focus does not move, the ring still goes
            guard case .observation(_, _, let afterFail, _) = o.lastScene else { return XCTFail("numbers") }
            XCTAssertNil(afterFail, "focus did not move: no ring either")
            tap(s, .escape)
        }
    }

    // MARK: - §16.20 ZP-49 zone keys and labels follow the grid characters

    func testZoneSceneLabelsLetters() throws {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        let w = win(100, 100); r.ax.focused = w
        prefix(s); tap(s, .digit2); tap(s, .q)
        guard case .zones(_, let grid, _, _, _, _, _, _, _, _) = o.lastScene else { return XCTFail("\(String(describing: o.lastScene))") }
        XCTAssertEqual(ZoneLabelStyle.labels(grid).map(\.text), ["1", "2", "3", "q", "w", "e"])
        XCTAssertEqual(ZoneLabelStyle.labels(grid).map(\.zone), [1, 2, 3, 4, 5, 6])
        // 1 held, then w: the preview is the left two-thirds; releasing places it
        down(s, .digit1); down(s, .w)
        guard case .zones(_, _, _, let lit, _, _, _, _, _, _) = o.lastScene else { return XCTFail() }
        XCTAssertEqual(lit, [1, 2, 4, 5])
        up(s, .digit1); up(s, .w)
        XCTAssertEqual(w.setFrameCalls, [r.expected("2.q.1w")])
        XCTAssertEqual(r.expected("2.q.1w"), r.expected("2.q.12qw"))
        // a user-written digit grid keeps its digits, drawn in reading order
        let old = try PresetGrid(name: "sixths", rows: ["1 2 5", "3 4 6"])
        XCTAssertEqual(ZoneLabelStyle.labels(old).map(\.text), ["1", "2", "5", "3", "4", "6"])
    }

    /// §16.24 ZP-98: the 4-way zone screen says 1 2 q w; tab and the arrows walk 1 → 2 → q → w; 3 and 4 beep.
    func testQuarterSceneLabelsAndCursor() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        let w = win(100, 100); r.ax.focused = w
        prefix(s); tap(s, .digit2); tap(s, .digit3)
        guard case .zones(_, let grid, _, _, _, _, _, _, _, _) = o.lastScene else { return XCTFail("\(String(describing: o.lastScene))") }
        XCTAssertEqual(ZoneLabelStyle.labels(grid).map(\.text), ["1", "2", "q", "w"])
        XCTAssertEqual(ZoneLabelStyle.labels(grid).map(\.zone), [1, 2, 4, 5])
        var order: [Int] = []
        for _ in 0..<4 {
            tap(s, .tab)
            guard case .zones(_, _, _, let lit, _, _, _, _, _, _) = o.lastScene, lit.count == 1 else { return XCTFail() }
            order.append(lit.first!)
        }
        XCTAssertEqual(order, [1, 2, 4, 5], "tab: 1 → 2 → q → w")
        tap(s, .up)  // from w: up = 2
        guard case .zones(_, _, _, let litUp, _, _, _, _, _, _) = o.lastScene else { return XCTFail() }
        XCTAssertEqual(litUp, [2])
        tap(s, .left)
        guard case .zones(_, _, _, let litLeft, _, _, _, _, _, _) = o.lastScene else { return XCTFail() }
        XCTAssertEqual(litLeft, [1])
        tap(s, .digit3); tap(s, .digit4)
        XCTAssertEqual(r.fb.beeps, 2, "3 and 4 are no zones of 12/qw")
        // q held, w: the bottom half
        down(s, .q); down(s, .w)
        guard case .zones(_, _, _, let bottom, _, _, _, _, _, _) = o.lastScene else { return XCTFail() }
        XCTAssertEqual(bottom, [4, 5])
        up(s, .q); up(s, .w)
        XCTAssertEqual(w.setFrameCalls, [r.expected("2.3.qw")])
    }

    func testZoneCursorReadingOrder() throws {
        var c = ZonepadConfiguration.defaults
        c.presets[.q] = try PresetGrid(name: "sixths", rows: ["1 2 5", "3 4 6"])
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o, config: c)
        r.ax.focused = win(100, 100)
        prefix(s); tap(s, .digit2); tap(s, .q)
        var order: [Int] = []
        for _ in 0..<6 {
            tap(s, .tab)
            guard case .zones(_, _, _, let lit, _, _, _, _, _, _) = o.lastScene, lit.count == 1 else { return XCTFail() }
            order.append(lit.first!)
        }
        XCTAssertEqual(order, [1, 2, 5, 3, 4, 6])
    }

    func testFavoriteCaptionUsesGridLetters() {
        let r = Rig(); let o = FakeOverlay()
        let s = makeSession(r, o, config: favConfig(["2.q.1245"]))
        r.ax.focused = win(100, 100)
        prefix(s); tap(s, .grave)
        guard case .zones(_, _, _, _, _, _, _, let caption, _, _) = o.lastScene else { return XCTFail() }
        XCTAssertEqual(caption, "★1 2.q.12qw")
    }
    // MARK: - §20.1 ZP-56 left-hand keys through the controller

    func testLeftHandOnlyPlacesThroughController() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o, config: wildcardOff)
        let w = win(100, 100); r.ax.focused = w
        prefix(s); tap(s, .digit2); tap(s, .digit3)
        tap(s, .tab); tap(s, .tab)  // zone cursor on 2
        XCTAssertTrue(down(s, .space), "space confirms inside the session")
        XCTAssertEqual(w.setFrameCalls, [r.expected("2.3.2")])
        XCTAssertEqual(o.events.last, .hide)
        up(s, .space)
        XCTAssertFalse(down(s, .space), "idle again: space types")
        XCTAssertFalse(up(s, .space))
    }

    func testSpaceOutsideSessionPassesThrough() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        r.ax.focused = win(100, 100)
        for mods: Modifiers in [[], .shift, .option, .control] {
            XCTAssertFalse(down(s, .space, mods), "\(mods)")
            XCTAssertFalse(up(s, .space))
        }
        XCTAssertTrue(o.events.isEmpty)
        XCTAssertEqual(r.fb.beeps, 0)
    }

    func testSessionFocusASWDRetargets() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o, config: wildcardOff)
        let source = win(100, 100)  // on mid (monitor 2)
        let west = win(-1000, 100)  // on left (monitor 1)
        r.ax.focused = source
        r.ax.add(id: 1, source); r.ax.add(id: 2, west)
        prefix(s); tap(s, .a)
        XCTAssertEqual(west.focusCalls, 1)
        XCTAssertFalse(s.isIdle, "the session stays")
        tap(s, .digit0); tap(s, .digit3); tap(s, .digit1)
        XCTAssertEqual(west.setFrameCalls, [r.expected("1.3.1")])
        XCTAssertTrue(source.setFrameCalls.isEmpty)
    }

    func testEditorKeysOpenTheEditors() {  // §20.1: r / o open the order editor, t / = the split editor (Task 8)
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        r.ax.focused = win(100, 100)
        prefix(s)
        for key in [PhysicalKey.r, .o] {
            tap(s, key)
            guard case .monitorOrder? = o.lastScene else { return XCTFail("\(key.name): the order editor") }
            tap(s, .escape)
            guard case .observation? = o.lastScene else { return XCTFail("\(key.name): esc → the monitor numbers") }
        }
        tap(s, .digit2)
        for key in [PhysicalKey.t, .equal] {
            tap(s, key)
            guard case .splitSlots? = o.lastScene else { return XCTFail("\(key.name): the slot card") }
            tap(s, .escape)
            guard case .presets? = o.lastScene else { return XCTFail("\(key.name): esc → the preset screen") }
        }
        XCTAssertEqual(r.fb.beeps, 0)
        XCTAssertFalse(s.isIdle)
    }
}

/// Records what the session asks the picker source for (§17.3 / §17.4).
final class FakePickerSource: WindowPickerSourcePort {
    var permission = false
    var titles: [Int: String] = [:]
    var icons: [Int32: CGImage] = [:]
    var captureCalls: [[Int]] = []
    var pendingCompletion: (([Int: CGImage]) -> Void)?
    var budgets: [TimeInterval] = []
    func icon(pid: Int32) -> CGImage? { icons[pid] }
    func titles(for windows: [PickerWindow]) -> [Int: String] { titles.filter { id, _ in windows.contains { $0.id == id } } }
    func canCapturePreviews() -> Bool { permission }
    func capturePreviews(_ windows: [PickerWindow], budget: TimeInterval, completion: @escaping ([Int: CGImage]) -> Void) {
        captureCalls.append(windows.map(\.id)); budgets.append(budget); pendingCompletion = completion
    }
}

/// spec §17 ZP-40: the focus-control window picker on the effect side.
final class WindowPickerSessionTests: XCTestCase {
    var now: Millis = 1_000
    let ordered = [FakeDisplays.left, FakeDisplays.mid, FakeDisplays.builtin]

    func makeSession(_ r: Rig, _ o: FakeOverlay, config: ZonepadConfiguration = .defaults) -> SessionController {
        SessionController(service: r.service, overlay: o, feedback: r.fb, clock: { [unowned self] in self.now },
                          configuration: config)
    }
    func tap(_ s: SessionController, _ key: PhysicalKey, _ mods: Modifiers = []) {
        now += 10; s.handle(.keyDown(KeyStroke(key: key, modifiers: mods), at: now))
        now += 10; s.handle(.keyUp(key, at: now))
    }
    func openPicker(_ s: SessionController) { tap(s, .grave, .option) }
    func win(_ x: Double, _ y: Double, pid: Int32 = 100) -> FakeWindow {
        FakeWindow(frame: Rect(x: x, y: y, width: 400, height: 300), pid: pid)
    }
    func image() -> CGImage {
        let ctx = CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return ctx.makeImage()!
    }

    /// a on mid (focused), b lower on mid, c on left; each covers > 10 % of its monitor (§16.12 occupancy), so the
    /// builtin display is the only empty one.
    func threeWindows(_ r: Rig) -> (a: FakeWindow, b: FakeWindow, c: FakeWindow) {
        func big(_ x: Double, _ y: Double, pid: Int32) -> FakeWindow {
            FakeWindow(frame: Rect(x: x, y: y, width: 1000, height: 800), pid: pid)
        }
        let a = big(100, 100, pid: 100), b = big(900, 200, pid: 200), c = big(-1900, -150, pid: 300)
        r.ax.focused = a
        r.ax.add(id: 1, a); r.ax.add(id: 2, b); r.ax.add(id: 3, c)
        return (a, b, c)
    }

    func testPickerSceneCards() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        let (a, b, c) = threeWindows(r)
        var log: [String] = []
        o.onShow = { scene in if case .windowPicker = scene { log.append("show picker") } }
        o.onFlush = { log.append("flush") }
        r.ax.onFocusedWindow = { log.append("focusedWindow") }
        openPicker(s)
        XCTAssertEqual(log.prefix(2), ["show picker", "flush"], "the picker is the session's first frame")
        XCTAssertFalse(log.contains("focusedWindow"), "the target is the picked window: nothing is captured at the start")
        XCTAssertNotNil(s.lastPrefixLatencyMs)
        let snaps = r.ax.visibleWindows()
        let cards = WindowPicker.assign(windows: snaps, displays: ordered, labels: HintLabels.keys)
        XCTAssertEqual(cards.map(\.window.id), [3, 1, 2])
        let expected = cards.map { PickerCardView(id: $0.window.id, frame: $0.frame, from: $0.window.frame,
                                                  label: $0.label?.name, title: $0.window.title, icon: nil, preview: nil) }
        XCTAssertEqual(o.lastScene, .windowPicker(expected))
        XCTAssertEqual(expected.map(\.from), [c.frame!, a.frame!, b.frame!])
        XCTAssertEqual(r.fb.beeps, 0)
        tap(s, .escape)
        XCTAssertTrue(s.isIdle)
        XCTAssertEqual(o.events.last, .hide)
        XCTAssertFalse(a.touched || b.touched || c.touched, "esc in the picker moves and focuses nothing")
    }

    func testPickerTargetsChosenWindow() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        let (a, b, _) = threeWindows(r)
        var focusedReads = 0
        r.ax.onFocusedWindow = { focusedReads += 1 }
        openPicker(s)
        tap(s, .digit3)  // label 3 = b (left first, then mid top → bottom)
        XCTAssertEqual(b.focusCalls, 1, "raised + focused")
        XCTAssertEqual(a.focusCalls, 0)
        guard case .observation(let displays, let wildcard, nil, _) = o.lastScene else { return XCTFail("\(String(describing: o.lastScene))") }
        XCTAssertEqual(displays, ordered)
        XCTAssertEqual(wildcard, 3, "wildcard from the picked window: builtin is the empty monitor")
        tap(s, .digit2); tap(s, .digit3); tap(s, .digit1)
        XCTAssertEqual(b.setFrameCalls, [r.expected("2.3.1")], "the picked window is placed")
        XCTAssertTrue(a.setFrameCalls.isEmpty, "not the previously focused one")
        XCTAssertEqual(focusedReads, 0, "the monitor numbers never re-capture the focused window")
        XCTAssertTrue(s.isIdle)
        XCTAssertEqual(r.fb.beeps, 0)
    }

    func testPickThenMonitorCursorAndCurrentMonitor() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        let (a, _, c) = threeWindows(r)
        openPicker(s)
        tap(s, .digit1)  // c, on left
        // tab: the wildcard empty monitor for c is builtin (mid holds a and b)
        tap(s, .tab)
        XCTAssertEqual(o.lastScene, .observation(displays: ordered, wildcard: 3, cursor: 3))
        tap(s, .escape)
        XCTAssertTrue(s.isIdle, "esc on the numbers after a pick ends the session")
        XCTAssertEqual(c.focusCalls, 1, "the focus stays on the picked window")
        XCTAssertFalse(a.touched)
        // `0` = the picked window's monitor
        openPicker(s); tap(s, .digit1); tap(s, .digit0)
        XCTAssertEqual(o.lastScene, .presets(display: FakeDisplays.left, presets: ZonepadConfiguration.defaults.presets,
                                             recent: .two, cursor: nil))
    }

    func testPickWithoutWindowBeepsAndEnds() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        let (a, b, c) = threeWindows(r)
        openPicker(s)
        tap(s, .digit5)  // three windows: the machine knows the count and rejects
        XCTAssertEqual(r.fb.beeps, 1)
        XCTAssertFalse(s.isIdle, "the picker stays")
        // the window vanished between the list and the pick: beep once and end
        r.ax.windows.removeAll { $0.snapshot.id == 2 }
        tap(s, .digit3)
        XCTAssertEqual(r.fb.beeps, 2)
        XCTAssertTrue(s.isIdle)
        XCTAssertEqual(o.events.last, .hide)
        XCTAssertFalse(a.touched || b.touched || c.touched)
        // no window at all: nothing to pick, beep and end at once instead of an empty picker
        r.ax.windows.removeAll()
        openPicker(s)
        XCTAssertEqual(r.fb.beeps, 3)
        XCTAssertTrue(s.isIdle)
        XCTAssertEqual(o.events.last, .hide)
    }

    func testPickerTitlesAndIconsFromSource() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        let src = FakePickerSource(); s.pickerSource = src
        _ = threeWindows(r)
        let icon = image()
        src.icons[200] = icon
        src.titles = [2: "Notes — todo", 3: ""]
        r.ax.windows[2].snapshot.title = ""  // c: the system list has no titles without Screen Recording
        openPicker(s)
        guard case .windowPicker(let cards, _) = o.lastScene else { return XCTFail() }
        XCTAssertEqual(cards.map(\.title), ["App", "t1", "Notes — todo"], "AX title, else the list's title, else the app name")
        XCTAssertEqual(cards.map { $0.icon != nil }, [false, false, true])
    }

    func testPickerWithoutPermissionHasNoPreviews() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        let src = FakePickerSource(); s.pickerSource = src
        _ = threeWindows(r)
        src.permission = false
        openPicker(s)
        XCTAssertTrue(src.captureCalls.isEmpty, "no Screen Recording permission: no capture call")
        guard case .windowPicker(let cards, _) = o.lastScene else { return XCTFail() }
        XCTAssertTrue(cards.allSatisfy { $0.preview == nil })
        tap(s, .escape)
        // permission already granted: one capture call for the listed windows, 150 ms budget; cards first, previews after
        src.permission = true
        openPicker(s)
        XCTAssertEqual(src.captureCalls, [[3, 1, 2]])
        XCTAssertEqual(src.budgets, [0.15])
        guard case .windowPicker(let before, _) = o.lastScene else { return XCTFail() }
        XCTAssertTrue(before.allSatisfy { $0.preview == nil }, "icon + title are drawn before any preview")
        let shot = image()
        src.pendingCompletion?([1: shot])
        guard case .windowPicker(let after, _) = o.lastScene else { return XCTFail() }
        XCTAssertEqual(after.map { $0.preview != nil }, [false, true, false])
        XCTAssertEqual(after.map(\.frame), before.map(\.frame), "previews do not move the cards")
        // previews arriving after the pick are dropped
        tap(s, .escape)
        openPicker(s)
        let late = src.pendingCompletion
        tap(s, .digit1)
        let shown = o.events.count
        late?([3: shot])
        XCTAssertEqual(o.events.count, shown, "the picker is gone: nothing is redrawn")
    }
}

/// spec §17.8 ZP-55 multi-mapping on the effect side: the deck on the zone screen, batch placement, exceptions.
final class MultiMappingSessionTests: XCTestCase {
    var now: Millis = 1_000
    let ordered = [FakeDisplays.left, FakeDisplays.mid, FakeDisplays.builtin]

    func makeSession(_ r: Rig, _ o: FakeOverlay, config: ZonepadConfiguration = .defaults) -> SessionController {
        SessionController(service: r.service, overlay: o, feedback: r.fb, clock: { [unowned self] in self.now },
                          configuration: config)
    }
    func tap(_ s: SessionController, _ key: PhysicalKey, _ mods: Modifiers = []) {
        now += 10; s.handle(.keyDown(KeyStroke(key: key, modifiers: mods), at: now))
        now += 10; s.handle(.keyUp(key, at: now))
    }

    /// `n` windows on the mid display, top to bottom, so label i (`1 2 3 4 5 q w …`) = window id i + 1.
    func windows(_ r: Rig, _ n: Int) -> [FakeWindow] {
        (0..<n).map { i in
            let w = FakeWindow(frame: Rect(x: 100 + Double(i) * 20, y: 40 + Double(i) * 100, width: 400, height: 300),
                               pid: Int32(100 + i))
            r.ax.add(id: i + 1, app: "App\(i + 1)", w)
            return w
        }
    }

    /// alt+tab, `g`, the labels, return.
    func pick(_ s: SessionController, _ labels: [PhysicalKey]) {
        tap(s, .tab, .option); tap(s, .g)
        for l in labels { tap(s, l) }
        tap(s, .returnKey)
    }

    func deck(_ o: FakeOverlay) -> ZoneDeck? {
        guard case .zones(_, _, _, _, _, _, _, _, let deck, _) = o.lastScene else { return nil }
        return deck
    }

    func zoneFrame(_ address: String, _ r: Rig) -> Rect { r.expected(address) }

    func testZonesSceneCarriesDeck() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        let src = FakePickerSource(); s.pickerSource = src
        let w = windows(r, 4)
        r.ax.focused = w[3]
        tap(s, .tab, .option); tap(s, .g)
        // the multi picker: the same cards, order badges in selection order, the picked ones highlighted
        tap(s, .digit3); tap(s, .digit1)
        guard case .windowPicker(let cards, multi: true) = o.lastScene else { return XCTFail("\(String(describing: o.lastScene))") }
        XCTAssertEqual(cards.map(\.id), [1, 2, 3, 4])
        XCTAssertEqual(cards.map(\.order), [2, nil, 1, nil])
        XCTAssertEqual(cards.map(\.highlighted), [true, false, true, false])
        XCTAssertTrue(cards[1].alpha < 1 && cards[0].alpha == 1, "not picked = a little darker once something is picked")
        tap(s, .digit2); tap(s, .digit4)  // selection 3 1 2 4
        tap(s, .returnKey)
        XCTAssertEqual(o.lastScene, .observation(displays: ordered, wildcard: 1, cursor: nil), "the numbers again")
        XCTAssertTrue(w.allSatisfy { $0.focusCalls == 0 }, "nothing is raised while the batch waits")
        tap(s, .digit2); tap(s, .digit3)
        guard let d0 = deck(o) else { return XCTFail("no deck on \(String(describing: o.lastScene))") }
        let mid = FakeDisplays.mid
        let g4 = DeckLayout.layout(count: 4, visible: 5, in: mid.visibleFrame)
        XCTAssertEqual(d0.cards.map(\.id), [3, 1, 2, 4], "selection order, head first")
        XCTAssertEqual(d0.cards.map(\.frame), g4.cards)
        XCTAssertEqual(d0.cards.map(\.highlighted), [true, false, false, false], "「다음」: the head card")
        XCTAssertEqual(d0.cards.map(\.title), ["t3", "t1", "t2", "t4"])
        XCTAssertEqual(d0.more, 0)
        XCTAssertNil(d0.badge)
        XCTAssertNil(d0.departing)
        XCTAssertEqual(d0.filled, [])
        // zone 1: the head (window 3) gets its place there — §17.8 (2026-12-03) nothing moves and no card flies; the
        // zone is filled, the next card is the head
        tap(s, .digit1)
        XCTAssertTrue(w.allSatisfy { $0.setFrameCalls.isEmpty }, "a place only: no window moves yet")
        guard let d1 = deck(o) else { return XCTFail() }
        XCTAssertEqual(d1.cards.map(\.id), [1, 2, 4])
        XCTAssertEqual(d1.cards.map(\.frame), DeckLayout.layout(count: 3, visible: 5, in: mid.visibleFrame).cards)
        XCTAssertNil(d1.departing, "no card flight")
        XCTAssertEqual(d1.filled, [1])
        XCTAssertFalse(s.isIdle)
        tap(s, .digit2)
        tap(s, .q)  // §16.24: the bottom zones are q w
        XCTAssertTrue(w.allSatisfy { $0.setFrameCalls.isEmpty }, "still nothing moves")
        tap(s, .w)  // the last place: all four windows move now
        XCTAssertEqual(w[2].setFrameCalls, [r.expected("2.3.1")])
        XCTAssertEqual(w[0].setFrameCalls, [r.expected("2.3.2")])
        XCTAssertEqual(w[1].setFrameCalls, [r.expected("2.3.q")])
        XCTAssertEqual(w[3].setFrameCalls, [r.expected("2.3.w")])
        XCTAssertTrue(s.isIdle)
        XCTAssertEqual(o.events.last, .hide)
        XCTAssertEqual(w[2].focusCalls, 1, "the batch's first window gets the focus")
        XCTAssertEqual(r.fb.beeps, 0)
        // at most `visible_cards`, the rest as +N
        var c = ZonepadConfiguration.defaults
        c.multi.visibleCards = 2
        let r2 = Rig(); let o2 = FakeOverlay(); let s2 = makeSession(r2, o2, config: c)
        _ = windows(r2, 4)
        pick(s2, [.digit1, .digit2, .digit3, .digit4])
        tap(s2, .digit2); tap(s2, .digit3)
        guard let d2 = deck(o2) else { return XCTFail() }
        XCTAssertEqual(d2.cards.map(\.id), [1, 2])
        XCTAssertEqual(d2.more, 2)
        XCTAssertNotNil(d2.badge)
        // the wildcard tab ignores every window of the batch (§17.8): mid holds only batch windows → empty
        let r4 = Rig(); let o4 = FakeOverlay(); let s4 = makeSession(r4, o4)
        r4.disp.list = [FakeDisplays.mid, FakeDisplays.builtin]
        for i in 0..<2 {
            r4.ax.add(id: i + 1, FakeWindow(frame: Rect(x: 50 + Double(i) * 40, y: 40 + Double(i) * 60, width: 1200, height: 800),
                                            pid: Int32(100 + i)))
        }
        r4.ax.add(id: 9, FakeWindow(frame: Rect(x: 1930, y: 30, width: 1400, height: 900), pid: 900))  // fills builtin
        pick(s4, [.digit1, .digit2])
        XCTAssertEqual(o4.lastScene, .observation(displays: [FakeDisplays.mid, FakeDisplays.builtin], wildcard: 1, cursor: nil))
        // a single place outside a batch has no deck
        let r3 = Rig(); let o3 = FakeOverlay(); let s3 = makeSession(r3, o3)
        r3.ax.focused = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300))
        tap(s3, .tab, .option); tap(s3, .digit2); tap(s3, .digit3)
        XCTAssertNil(deck(o3))
    }

    func zoneFrames(_ display: DisplayInfo, preset: PresetKey = .three) -> [Int: Rect] {
        let grid = DefaultPresets.all[preset]!
        return Dictionary(uniqueKeysWithValues: grid.zones.map {
            ($0, LayoutEngine.frame(for: grid.cells(of: $0)!, in: grid, usable: display.visibleFrame, gap: 1))
        })
    }

    func testClosedWindowSkipped() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        let w = windows(r, 3)
        pick(s, [.digit1, .digit2, .digit3])
        tap(s, .digit2); tap(s, .digit3)
        // window 2 is closed (or minimized: off the on-screen list) while the batch waits
        r.ax.windows.removeAll { $0.snapshot.id == 2 }
        tap(s, .digit1)
        XCTAssertTrue(w[0].setFrameCalls.isEmpty, "a place only")
        XCTAssertEqual(deck(o)?.cards.map(\.id), [3], "its card is dropped quietly")
        tap(s, .digit2)
        XCTAssertEqual(w[0].setFrameCalls, [r.expected("2.3.1")])
        XCTAssertEqual(w[2].setFrameCalls, [r.expected("2.3.2")], "the next live window takes the zone")
        XCTAssertFalse(w[1].touched)
        XCTAssertTrue(s.isIdle)
        XCTAssertEqual(r.fb.beeps, 0, "no beep for a closed window")
        XCTAssertEqual(w[0].focusCalls, 1)
        // every remaining window gone: the session ends as soon as the effect side notices
        let r2 = Rig(); let o2 = FakeOverlay(); let s2 = makeSession(r2, o2)
        _ = windows(r2, 2)
        pick(s2, [.digit1, .digit2])
        tap(s2, .digit2)
        r2.ax.windows.removeAll()
        tap(s2, .digit3)
        XCTAssertTrue(s2.isIdle)
        XCTAssertEqual(o2.events.last, .hide)
    }

    func testFullScreenHeadPlacesAsyncAndAdvances() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        let w = windows(r, 2)
        w[0].isFullScreen = true
        w[0].onExitFullScreen = { w[0].isFullScreen = false; w[0].frame = Rect(x: 200, y: 200, width: 800, height: 600) }
        pick(s, [.digit1, .digit2])
        tap(s, .digit2); tap(s, .digit3)
        tap(s, .digit1)
        XCTAssertEqual(w[0].exitFullScreenCalls, 0, "a place only: full screen ends when the batch lands")
        XCTAssertEqual(deck(o)?.cards.map(\.id), [2])
        XCTAssertFalse(s.isIdle)
        tap(s, .digit2)
        XCTAssertEqual(w[0].exitFullScreenCalls, 1)
        XCTAssertTrue(w[0].setFrameCalls.isEmpty, "placed only once full screen has ended")
        XCTAssertEqual(w[1].setFrameCalls, [r.expected("2.3.2")])
        XCTAssertTrue(s.isIdle)
        r.sched.runAll()
        XCTAssertEqual(w[0].setFrameCalls.last, r.expected("2.3.1"))
        XCTAssertEqual(r.fb.beeps, 0)
    }

    /// Review fix round 1 (Important 1): `g` again during a batch with a single pick is a single placement — the old
    /// batch's deck, head and exclusions are gone on the effect side too.
    func testRepickDuringBatchDropsOldDeck() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        r.ax.liveFrames = true
        let w = windows(r, 3)
        pick(s, [.digit1, .digit2, .digit3])
        tap(s, .digit2); tap(s, .digit3)
        tap(s, .digit1)  // window 1 → 2.3.1, the batch goes on
        tap(s, .escape); tap(s, .escape)
        tap(s, .g); tap(s, .digit2); tap(s, .returnKey)  // label 2 = window 2 (still second from the top)
        XCTAssertEqual(w[1].focusCalls, 1, "a single pick raises and focuses the window")
        tap(s, .digit2); tap(s, .digit3)
        XCTAssertNotNil(o.lastScene)
        XCTAssertNil(deck(o), "no old deck on a single placement")
        tap(s, .w)
        XCTAssertEqual(w[1].setFrameCalls, [r.expected("2.3.w")])
        XCTAssertTrue(w[2].setFrameCalls.isEmpty, "the old batch's next head is not placed")
        XCTAssertTrue(s.isIdle)
        XCTAssertEqual(r.fb.beeps, 0)
    }

    /// §17.8: a batch never swaps with a window it placed itself (`allow_same_zone`: that zone is overlapped).
    func testBatchNeverSwapsWithItsOwnWindows() {
        var c = ZonepadConfiguration.defaults
        c.multi.allowSameZone = true
        let r = Rig(config: c); let o = FakeOverlay(); let s = makeSession(r, o, config: c)
        r.ax.liveFrames = true
        let w = windows(r, 2)
        pick(s, [.digit1, .digit2])
        tap(s, .digit2); tap(s, .digit3)
        tap(s, .digit1)                     // window 1 → 2.3.1
        tap(s, .digit1)                     // window 2 → 2.3.1 too
        XCTAssertEqual(w[0].setFrameCalls, [r.expected("2.3.1")], "window 1 stays: not swapped")
        XCTAssertEqual(w[1].setFrameCalls, [r.expected("2.3.1")])
        XCTAssertTrue(s.isIdle)
    }

    /// Review fix round 1 (Important 2): with pinning on, zones that windows placed earlier in the batch cover show
    /// and act as filled on every other split of that monitor (a single placement would see them locked).
    func testBatchPinnedZonesFilledOnOtherSplit() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        r.ax.liveFrames = true
        let w = windows(r, 3)
        pick(s, [.digit1, .digit2, .digit3])
        tap(s, .digit2); tap(s, .digit2)          // mid, halves
        tap(s, .digit1); tap(s, .digit2)          // window 1 left, window 2 right → no zone left → preset screen
        XCTAssertEqual(r.fb.beeps, 1, "out of zones")
        tap(s, .digit3)                           // quad on the same monitor
        guard case .zones(_, _, _, _, _, _, let locked, _, let d?, _) = o.lastScene else { return XCTFail("\(String(describing: o.lastScene))") }
        XCTAssertEqual(d.filled, [1, 2, 4, 5], "the halves cover every quarter: drawn as filled")
        XCTAssertEqual(locked, [], "batch windows fill, they do not lock")
        tap(s, .digit1)
        XCTAssertEqual(r.fb.beeps, 2, "refused like a filled zone")
        XCTAssertTrue(w[2].setFrameCalls.isEmpty)
        // another monitor is untouched by the batch
        tap(s, .escape); tap(s, .escape); tap(s, .digit1); tap(s, .digit3)
        XCTAssertEqual(deck(o)?.filled, [])
        tap(s, .digit1)
        XCTAssertEqual(w[2].setFrameCalls, [r.expected("1.3.1")])
        XCTAssertTrue(s.isIdle)
        // allow_same_zone: the covered quarter takes the next window
        var c = ZonepadConfiguration.defaults
        c.multi.allowSameZone = true
        let r2 = Rig(); let o2 = FakeOverlay(); let s2 = makeSession(r2, o2, config: c)
        r2.ax.liveFrames = true
        let w2 = windows(r2, 2)
        pick(s2, [.digit1, .digit2])
        tap(s2, .digit2); tap(s2, .digit2); tap(s2, .digit1)   // window 1 → left half
        tap(s2, .escape); tap(s2, .digit3)                      // quad: 1 and q covered, drawn filled, still allowed
        XCTAssertEqual(deck(o2)?.filled, [1, 4])
        tap(s2, .digit1)
        XCTAssertEqual(w2[1].setFrameCalls, [r2.expected("2.3.1")])
        XCTAssertEqual(r2.fb.beeps, 0)
    }

    /// Review fix round 1 (Minor 3): a head that can no longer be placed leaves the batch with a beep.
    func testUnplaceableHeadBeeps() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        let w = windows(r, 3)
        pick(s, [.digit1, .digit2, .digit3])
        tap(s, .digit2); tap(s, .digit3)
        w[0].frame = nil  // AX lost it, though it is still listed on screen
        tap(s, .digit1)
        XCTAssertEqual(r.fb.beeps, 1)
        XCTAssertEqual(deck(o)?.cards.map(\.id), [2, 3], "it left the batch")
        tap(s, .digit2)
        tap(s, .f)  // §17.8 (2026-12-03): the finish key lands the places set so far
        XCTAssertEqual(w[1].setFrameCalls, [r.expected("2.3.2")])
        XCTAssertTrue(w[2].setFrameCalls.isEmpty, "no place: it stays")
        XCTAssertEqual(r.fb.beeps, 1)
    }
}

/// Records what the session asks of Mission Control (§20.2 stage A); `list` nil = the thumbnails never settle.
final class FakeMissionControl: MissionControlPort {
    var openResult = true
    var list: [MCThumbnail]? = []
    var pressResult = true
    var events: [String] = []
    var pressed: [Rect] = []
    /// Runs inside `open` / `thumbnails` (e.g. to log call order or advance a fake clock as the wait would).
    var onOpen: (() -> Void)?
    var onThumbnails: (() -> Void)?
    func open() -> Bool { events.append("open"); onOpen?(); return openResult }
    func thumbnails(timeout: TimeInterval) -> [MCThumbnail]? { events.append("thumbnails \(timeout)"); onThumbnails?(); return list }
    func press(_ thumbnail: MCThumbnail) -> Bool { events.append("press"); pressed.append(thumbnail.frame); return pressResult }
    func close() { events.append("close") }
}

/// spec §20.2 ZP-57 stage A: the window picker's labels on the real Mission Control, replica fallback.
final class MissionControlSessionTests: XCTestCase {
    var now: Millis = 1_000
    let ordered = [FakeDisplays.left, FakeDisplays.mid, FakeDisplays.builtin]
    /// Thumbnails as Mission Control lays them out (AX order b, c, a): c on left, a top of mid, b lower on mid.
    let tb = Rect(x: 800, y: 500, width: 500, height: 400)
    let tc = Rect(x: -1700, y: 100, width: 500, height: 400)
    let ta = Rect(x: 200, y: 150, width: 500, height: 400)

    func makeSession(_ r: Rig, _ o: FakeOverlay, _ mc: MissionControlPort?, config: ZonepadConfiguration = .defaults) -> SessionController {
        let s = SessionController(service: r.service, overlay: o, feedback: r.fb, clock: { [unowned self] in self.now },
                                  configuration: config)
        s.missionControl = mc
        return s
    }
    func tap(_ s: SessionController, _ key: PhysicalKey, _ mods: Modifiers = []) {
        now += 10; s.handle(.keyDown(KeyStroke(key: key, modifiers: mods), at: now))
        now += 10; s.handle(.keyUp(key, at: now))
    }
    func openPicker(_ s: SessionController) { tap(s, .grave, .option) }

    /// a (id 1) and b (id 2) on mid, c (id 3) on left — as `WindowPickerSessionTests.threeWindows`.
    func threeWindows(_ r: Rig) -> (a: FakeWindow, b: FakeWindow, c: FakeWindow) {
        func big(_ x: Double, _ y: Double, pid: Int32) -> FakeWindow {
            FakeWindow(frame: Rect(x: x, y: y, width: 1000, height: 800), pid: pid)
        }
        let a = big(100, 100, pid: 100), b = big(900, 200, pid: 200), c = big(-1900, -150, pid: 300)
        r.ax.focused = a
        r.ax.add(id: 1, a); r.ax.add(id: 2, b); r.ax.add(id: 3, c)
        return (a, b, c)
    }

    /// b and a carry their window titles (`t2`, `t1`); c has none (matched by order and aspect).
    func thumbnails(extra: [MCThumbnail] = []) -> [MCThumbnail] {
        [MCThumbnail(frame: tb, title: "t2", element: FakeMCNode("AXButton")),
         MCThumbnail(frame: tc, title: nil, element: FakeMCNode("AXButton")),
         MCThumbnail(frame: ta, title: "t1", element: FakeMCNode("AXButton"))] + extra
    }

    func badge(_ frame: Rect, _ label: String?, order: Int? = nil, highlighted: Bool = false, dimmed: Bool = false) -> MCBadgeView {
        MCBadgeView(frame: frame, label: label, order: order, highlighted: highlighted, dimmed: dimmed)
    }

    func testThumbnailsGetLabelsInOrder() {
        let r = Rig(); let o = FakeOverlay(); let mc = FakeMissionControl()
        let s = makeSession(r, o, mc)
        let (a, b, c) = threeWindows(r)
        mc.list = thumbnails()
        var log: [String] = []
        o.onShow = { scene in if case .missionControl = scene { log.append("show badges") } }
        o.onFlush = { log.append("flush") }
        openPicker(s)
        XCTAssertEqual(mc.events, ["open", "thumbnails 0.6"])
        XCTAssertEqual(log.prefix(2), ["show badges", "flush"], "the badges are the session's first frame")
        XCTAssertEqual(o.lastScene, .missionControl([badge(tc, "1"), badge(ta, "2"), badge(tb, "3")]),
                       "monitor → top → bottom → left → right, by where the thumbnails are")
        XCTAssertFalse(o.scenes.contains { if case .windowPicker = $0 { return true }; return false }, "no replica")
        XCTAssertEqual(s.lastMissionControlMatch, [.orderAspect, .title, .title])
        tap(s, .digit5)  // three thumbnails: the machine knows the count
        XCTAssertEqual(r.fb.beeps, 1)
        XCTAssertFalse(s.isIdle)
        tap(s, .digit2)  // a
        XCTAssertEqual(mc.pressed, [ta], "AXPress on the thumbnail: macOS raises the window and closes Mission Control")
        XCTAssertEqual(mc.events, ["open", "thumbnails 0.6", "press"], "nothing left to close")
        XCTAssertEqual(a.focusCalls, 0, "the press did the raise")
        guard case .observation(let displays, _, nil, _) = o.lastScene else { return XCTFail("\(String(describing: o.lastScene))") }
        XCTAssertEqual(displays, ordered)
        tap(s, .digit2); tap(s, .digit3); tap(s, .digit1)
        XCTAssertEqual(a.setFrameCalls, [r.expected("2.3.1")], "the picked window is the target")
        XCTAssertFalse(b.touched || c.touched)
        XCTAssertTrue(s.isIdle)
        XCTAssertEqual(r.fb.beeps, 1)
        // c (no title, order + aspect): the target is the window the press brought forward (fix round 1)
        openPicker(s)
        r.ax.focused = c  // what macOS raised for the pressed thumbnail
        tap(s, .digit1)
        tap(s, .digit1); tap(s, .digit3); tap(s, .digit1)
        XCTAssertEqual(c.setFrameCalls, [r.expected("1.3.1")])
    }

    func testPressFailureFallsBackToRaise() {
        let r = Rig(); let o = FakeOverlay(); let mc = FakeMissionControl()
        let s = makeSession(r, o, mc)
        let (a, b, _) = threeWindows(r)
        mc.list = thumbnails()
        mc.pressResult = false
        openPicker(s)
        tap(s, .digit3)  // b
        XCTAssertEqual(mc.events, ["open", "thumbnails 0.6", "press", "close"], "refused: zonepad closes Mission Control")
        XCTAssertEqual(b.focusCalls, 1, "…and raises + focuses the matched window over AX")
        guard case .observation = o.lastScene else { return XCTFail("\(String(describing: o.lastScene))") }
        tap(s, .digit2); tap(s, .digit3); tap(s, .digit1)
        XCTAssertEqual(b.setFrameCalls, [r.expected("2.3.1")])
        XCTAssertFalse(a.touched)
        XCTAssertEqual(r.fb.beeps, 0)
        // a thumbnail no window matched, refused press: nothing to raise — beep and end
        mc.events = []
        mc.list = thumbnails(extra: [MCThumbnail(frame: Rect(x: 2000, y: 100, width: 300, height: 100), title: nil,
                                                 element: FakeMCNode("AXButton"))])
        openPicker(s)
        XCTAssertEqual(s.lastMissionControlMatch, [.orderAspect, .title, .title, MCMatchRule.none])
        tap(s, .digit4)
        XCTAssertEqual(mc.events, ["open", "thumbnails 0.6", "press", "close"])
        XCTAssertEqual(r.fb.beeps, 1)
        XCTAssertTrue(s.isIdle)
        XCTAssertEqual(o.events.last, .hide)
    }

    func testUnmatchedThumbnailPressStillPicksFocusedWindow() {
        let r = Rig(); let o = FakeOverlay(); let mc = FakeMissionControl()
        let s = makeSession(r, o, mc)
        let (a, b, _) = threeWindows(r)
        // single pick of an unmatched thumbnail: AXPress works; the window macOS focused becomes the target
        mc.list = [MCThumbnail(frame: Rect(x: 2000, y: 100, width: 300, height: 100), title: nil, element: FakeMCNode("AXButton"))]
        openPicker(s)
        r.ax.focused = b  // what the press brought forward
        tap(s, .digit1)
        XCTAssertEqual(mc.events, ["open", "thumbnails 0.6", "press"])
        tap(s, .digit2); tap(s, .digit3); tap(s, .digit1)
        XCTAssertEqual(b.setFrameCalls, [r.expected("2.3.1")])
        XCTAssertFalse(a.touched)
    }

    func testThumbnailTimeoutFallsBackToReplica() {
        let r = Rig(); let o = FakeOverlay(); let mc = FakeMissionControl()
        let s = makeSession(r, o, mc)
        let (_, b, _) = threeWindows(r)
        mc.list = nil  // the thumbnails never settle within 0.6 s
        openPicker(s)
        XCTAssertEqual(mc.events, ["open", "thumbnails 0.6", "close"], "Mission Control closed before the replica")
        guard case .windowPicker(let cards, multi: false) = o.lastScene else { return XCTFail("\(String(describing: o.lastScene))") }
        XCTAssertEqual(cards.map(\.id), [3, 1, 2], "the Task 5 replica picker")
        tap(s, .digit3)
        XCTAssertEqual(b.focusCalls, 1, "replica pick = AX raise")
        XCTAssertFalse(mc.events.contains("press"))
        tap(s, .escape)
        // Mission Control.app cannot be opened: replica, nothing to close
        mc.events = []
        mc.openResult = false
        openPicker(s)
        XCTAssertEqual(mc.events, ["open"])
        guard case .windowPicker = o.lastScene else { return XCTFail() }
        tap(s, .escape)
        // `[look] native = false`: the replica always, Mission Control untouched
        var c = ZonepadConfiguration.defaults
        c.lookNative = false
        let mc2 = FakeMissionControl(); mc2.list = thumbnails()
        let r2 = Rig(); let o2 = FakeOverlay(); let s2 = makeSession(r2, o2, mc2, config: c)
        _ = threeWindows(r2)
        openPicker(s2)
        XCTAssertEqual(mc2.events, [])
        guard case .windowPicker = o2.lastScene else { return XCTFail() }
    }

    func testMultiSelectionMarksOnMC() {
        let r = Rig(); let o = FakeOverlay(); let mc = FakeMissionControl()
        let s = makeSession(r, o, mc)
        let (a, b, c) = threeWindows(r)
        let tx = Rect(x: 2000, y: 100, width: 300, height: 100)  // builtin: no window there → unmatched
        mc.list = thumbnails(extra: [MCThumbnail(frame: tx, title: nil, element: FakeMCNode("AXButton"))])
        tap(s, .tab, .option); tap(s, .g)
        XCTAssertEqual(mc.events, ["open", "thumbnails 0.6"])
        XCTAssertEqual(o.lastScene, .missionControl([badge(tc, "1"), badge(ta, "2"), badge(tb, "3"), badge(tx, "4", dimmed: true)],
                                                    multi: true), "an unmatched thumbnail cannot join a batch")
        tap(s, .digit3); tap(s, .digit1)
        XCTAssertEqual(o.lastScene, .missionControl([badge(tc, "1", order: 2, highlighted: true), badge(ta, "2"),
                                                     badge(tb, "3", order: 1, highlighted: true), badge(tx, "4", dimmed: true)],
                                                    multi: true), "order badge + border on the picked thumbnails")
        XCTAssertEqual(r.fb.beeps, 0)
        tap(s, .digit4)
        XCTAssertEqual(r.fb.beeps, 1, "unmatched: beep, not selected")
        guard case .missionControl(let marks, _) = o.lastScene else { return XCTFail() }
        XCTAssertEqual(marks.map(\.order), [2, nil, 1, nil])
        XCTAssertFalse(mc.events.contains("press"), "selecting presses nothing")
        tap(s, .space)
        XCTAssertEqual(mc.events, ["open", "thumbnails 0.6", "close"], "space: Mission Control closes")
        guard case .observation(ordered, _, nil, _) = o.lastScene else { return XCTFail("then the monitor numbers") }
        tap(s, .digit2); tap(s, .digit3)
        guard case .zones(_, _, _, _, _, _, _, _, let deck?, _) = o.lastScene else { return XCTFail("\(String(describing: o.lastScene))") }
        XCTAssertEqual(deck.cards.map(\.id), [2, 3], "selection order, head first")
        tap(s, .digit1)
        XCTAssertTrue(b.setFrameCalls.isEmpty, "a place only")
        tap(s, .digit2)
        XCTAssertEqual(b.setFrameCalls, [r.expected("2.3.1")])
        XCTAssertEqual(c.setFrameCalls, [r.expected("2.3.2")])
        XCTAssertTrue(s.isIdle)
        XCTAssertFalse(a.touched)
        XCTAssertEqual(b.focusCalls, 1, "the batch's first window gets the focus")
        XCTAssertEqual(r.fb.beeps, 1)
    }

    func testEscClosesMissionControl() {
        let r = Rig(); let o = FakeOverlay(); let mc = FakeMissionControl()
        let s = makeSession(r, o, mc)
        let (a, b, c) = threeWindows(r)
        mc.list = thumbnails()
        openPicker(s)
        tap(s, .escape)
        XCTAssertEqual(mc.events, ["open", "thumbnails 0.6", "close"])
        XCTAssertTrue(s.isIdle)
        XCTAssertEqual(o.events.last, .hide)
        XCTAssertFalse(a.touched || b.touched || c.touched, "esc moves and focuses nothing")
        // the multi picker too, and a timeout the same way
        mc.events = []
        tap(s, .tab, .option); tap(s, .g); tap(s, .digit1)
        tap(s, .escape)
        XCTAssertEqual(mc.events, ["open", "thumbnails 0.6", "close"])
        XCTAssertTrue(s.isIdle)
        mc.events = []
        openPicker(s)
        now += 5000
        s.tick()
        XCTAssertTrue(s.isIdle)
        XCTAssertEqual(mc.events, ["open", "thumbnails 0.6", "close"])
    }

    /// Fix round 1: two untitled halves of mid (same aspect — the normal tiled state); thumbnails left / right.
    func halves(_ r: Rig) -> (left: FakeWindow, right: FakeWindow) {
        let l = FakeWindow(frame: Rect(x: 0, y: 25, width: 960, height: 1055), pid: 100)
        let rt = FakeWindow(frame: Rect(x: 960, y: 25, width: 960, height: 1055), pid: 200)
        r.ax.add(id: 2, rt); r.ax.add(id: 1, l)  // list order: right first
        r.ax.focused = l
        return (l, rt)
    }
    let tL = Rect(x: 100, y: 200, width: 480, height: 527)
    let tR = Rect(x: 700, y: 200, width: 480, height: 527)
    func node() -> FakeMCNode { FakeMCNode("AXButton") }

    func testSinglePickTargetsFocusedWindowUnlessTitleMatched() {
        let r = Rig(); let o = FakeOverlay(); let mc = FakeMissionControl()
        let s = makeSession(r, o, mc)
        let (l, rt) = halves(r)
        mc.list = [MCThumbnail(frame: tR, title: nil, element: node()), MCThumbnail(frame: tL, title: nil, element: node())]
        openPicker(s)
        XCTAssertEqual(s.lastMissionControlMatch, [.orderAspect, .orderAspect], "tL → left half, tR → right half by position")
        // the press raised the right half although the guess says left: the window macOS focused is the target
        r.ax.focused = rt
        tap(s, .digit1)  // tL
        tap(s, .digit2); tap(s, .digit3); tap(s, .digit1)
        XCTAssertEqual(rt.setFrameCalls, [r.expected("2.3.1")], "the focused window moves")
        XCTAssertFalse(l.touched, "not the guessed one")
        // a title match is trusted over the focus
        r.ax.windows[1].snapshot.title = "Notes"  // l
        mc.list = [MCThumbnail(frame: tR, title: nil, element: node()), MCThumbnail(frame: tL, title: "Notes", element: node())]
        r.ax.focused = rt
        openPicker(s)
        XCTAssertEqual(s.lastMissionControlMatch, [.title, .orderAspect])
        tap(s, .digit1)
        tap(s, .digit2); tap(s, .digit3); tap(s, .digit2)
        XCTAssertEqual(l.setFrameCalls, [r.expected("2.3.2")])
        XCTAssertEqual(r.fb.beeps, 0)
    }

    func testMultiTiesBrokenByPositionRank() {
        let r = Rig(); let o = FakeOverlay(); let mc = FakeMissionControl()
        let s = makeSession(r, o, mc)
        let (l, rt) = halves(r)
        mc.list = [MCThumbnail(frame: tR, title: nil, element: node()), MCThumbnail(frame: tL, title: nil, element: node())]
        tap(s, .tab, .option); tap(s, .g)
        guard case .missionControl(let marks, multi: true) = o.lastScene else { return XCTFail("\(String(describing: o.lastScene))") }
        XCTAssertEqual(marks.map(\.dimmed), [false, false], "both pickable")
        tap(s, .digit2); tap(s, .digit1); tap(s, .space)  // right half, then left half
        tap(s, .digit2); tap(s, .digit3)
        tap(s, .digit1)
        tap(s, .digit2)
        XCTAssertEqual(rt.setFrameCalls, [r.expected("2.3.1")], "label 2 = the right thumbnail = the right half")
        XCTAssertEqual(l.setFrameCalls, [r.expected("2.3.2")])
        XCTAssertTrue(s.isIdle)
        XCTAssertEqual(r.fb.beeps, 0)
        // Mission Control laid the halves out crosswise to their x / y ranks: still ambiguous → not pickable
        let r2 = Rig(); let o2 = FakeOverlay(); let mc2 = FakeMissionControl()
        let s2 = makeSession(r2, o2, mc2)
        let top = FakeWindow(frame: Rect(x: 0, y: 25, width: 960, height: 527), pid: 100)
        let bottom = FakeWindow(frame: Rect(x: 960, y: 552, width: 960, height: 527), pid: 200)
        r2.ax.add(id: 1, top); r2.ax.add(id: 2, bottom)
        r2.ax.focused = top
        mc2.list = [MCThumbnail(frame: Rect(x: 100, y: 600, width: 480, height: 264), title: nil, element: node()),
                    MCThumbnail(frame: Rect(x: 700, y: 100, width: 480, height: 264), title: nil, element: node())]
        tap(s2, .tab, .option); tap(s2, .g)
        XCTAssertEqual(s2.lastMissionControlMatch, [MCMatchRule.none, .none])
        guard case .missionControl(let crossed, multi: true) = o2.lastScene else { return XCTFail() }
        XCTAssertEqual(crossed.map(\.dimmed), [true, true])
        tap(s2, .digit1)
        XCTAssertEqual(r2.fb.beeps, 1, "unselectable: beep")
        guard case .missionControl(let after, _) = o2.lastScene else { return XCTFail() }
        XCTAssertEqual(after.map(\.order), [nil, nil])
    }

    func testWindowListReadBeforeMissionControlOpens() {
        let r = Rig(); let o = FakeOverlay(); let mc = FakeMissionControl()
        let s = makeSession(r, o, mc)
        _ = threeWindows(r)
        let src = FakePickerSource(); s.pickerSource = src
        mc.list = thumbnails()
        var log: [String] = []
        r.ax.onVisibleWindows = { log.append("windows") }
        mc.onOpen = { log.append("open") }
        mc.onThumbnails = { log.append("thumbnails") }
        openPicker(s)
        XCTAssertEqual(log, ["windows", "open", "thumbnails"], "the window list (and titles) before Mission Control is up")
    }

    func testNativePickerSessionsDoNotRecordPrefixLatency() {
        let r = Rig(); let o = FakeOverlay(); let mc = FakeMissionControl()
        let s = makeSession(r, o, mc)
        _ = threeWindows(r)
        mc.list = thumbnails()
        mc.onThumbnails = { self.now += 500 }  // the wait for Mission Control
        tap(s, .tab, .option)  // a prefix session: timed
        XCTAssertEqual(s.lastPrefixLatencyMs, 0)
        tap(s, .escape)
        openPicker(s)
        guard case .missionControl = o.lastScene else { return XCTFail() }
        XCTAssertEqual(s.lastPrefixLatencyMs, 0, "a Mission Control picker session is not a prefix → overlay sample")
        tap(s, .escape)
        // the replica after a Mission Control timeout is not either
        mc.list = nil
        openPicker(s)
        guard case .windowPicker = o.lastScene else { return XCTFail() }
        XCTAssertEqual(s.lastPrefixLatencyMs, 0)
        tap(s, .escape)
        // without Mission Control (bridge absent or look off) the replica picker stays timed as before
        s.missionControl = nil
        o.onShow = { _ in self.now += 7 }  // drawing the cards takes 7 ms
        openPicker(s)
        XCTAssertEqual(s.lastPrefixLatencyMs, 7)
    }

    func testSpaceButtonsAreNeverLabelled() {
        // the real bridge over a fake Dock AX tree with large pressable Space buttons
        let r = Rig(); let o = FakeOverlay()
        var open = false
        let tree = FakeDockTree.open([(FakeDisplays.mid.frame, [FakeDockTree.thumb(tb, title: "t2"), FakeDockTree.thumb(ta, title: "t1")]),
                                      (FakeDisplays.left.frame, [FakeDockTree.thumb(tc)])])
        var t = 0.0
        let bridge = MissionControlBridge(root: { open ? tree : FakeDockTree.closed() }, toggle: { open.toggle(); return true },
                                          sleep: { t += $0 }, now: { t })
        let s = makeSession(r, o, bridge)
        _ = threeWindows(r)
        openPicker(s)
        guard case .missionControl(let marks, _) = o.lastScene else { return XCTFail("\(String(describing: o.lastScene))") }
        XCTAssertEqual(marks.map(\.frame), [tc, ta, tb])
        XCTAssertEqual(marks.compactMap(\.label), ["1", "2", "3"])
        let spaces = [FakeDisplays.mid.frame, FakeDisplays.left.frame].flatMap { d in (0..<2).map { FakeDockTree.spaceFrame(d, $0) } }
        XCTAssertTrue(marks.allSatisfy { !spaces.contains($0.frame) }, "no badge on a Space button")
        tap(s, .escape)
        XCTAssertFalse(open, "esc closed the real (fake) Mission Control")
    }

}

/// §18.8 license gate on the input thread.
final class LicenseGateSessionTests: XCTestCase {
    var now: Millis = 1_000

    @discardableResult
    func down(_ s: SessionController, _ key: PhysicalKey, _ mods: Modifiers = []) -> Bool {
        now += 10
        return s.handle(.keyDown(KeyStroke(key: key, modifiers: mods), at: now))
    }

    func up(_ s: SessionController, _ key: PhysicalKey) {
        now += 10
        s.handle(.keyUp(key, at: now))
    }

    // §18.8: trial over → the prefix, the picker and focus chords pass through to the app; the tap stays alive
    func testExpiredGatePassesChordsThroughAndNotifies() {
        let r = Rig(); let o = FakeOverlay()
        r.ax.focused = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300))
        let s = SessionController(service: r.service, overlay: o, feedback: r.fb, clock: { [unowned self] in self.now },
                                  configuration: .defaults)
        var allowed = false
        var notices = 0
        s.tilingAllowed = { allowed }
        s.onBlockedChord = { notices += 1 }
        let c = ZonepadConfiguration.defaults
        XCTAssertFalse(down(s, c.prefix.key, c.prefix.modifiers), "prefix not swallowed")
        up(s, c.prefix.key)
        XCTAssertTrue(s.isIdle)
        XCTAssertTrue(o.scenes.isEmpty, "no overlay")
        XCTAssertFalse(down(s, c.focusControlPrefix.key, c.focusControlPrefix.modifiers))
        let west = c.focus[.west]!
        XCTAssertFalse(down(s, west.key, west.modifiers))
        XCTAssertEqual(notices, 3)
        XCTAssertFalse(down(s, .a), "ordinary keys untouched")
        XCTAssertEqual(notices, 3, "only zonepad chords bring the notice")

        allowed = true  // a key entered: works again at once
        XCTAssertTrue(down(s, c.prefix.key, c.prefix.modifiers))
        XCTAssertFalse(s.isIdle)
        XCTAssertFalse(o.scenes.isEmpty)
    }
}
