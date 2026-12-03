import XCTest
import ZonepadCore
@testable import ZonepadKit

/// §16.23 ZP-69: `PlacementService.swap` — the moving window takes the pinned zone, the pinned window takes the moving
/// window's previous frame.
final class OccupiedSwapTests: XCTestCase {
    final class Recorder { var lines: [String] = [] }

    func rig(trace: Bool = true) -> (Rig, Recorder) {
        var config = ZonepadConfiguration.defaults
        config.placementTrace = trace
        let r = Rig(config: config)
        let rec = Recorder()
        r.service.trace = PlacementTrace(write: { rec.lines.append($0) }, appName: { _ in "App" })
        return (r, rec)
    }

    /// `event=… placement=…` of each trace line.
    func events(_ rec: Recorder) -> [String] {
        rec.lines.map { l in
            let parts = l.split(separator: " ")
            let event = parts.first { $0.hasPrefix("event=") }.map { String($0.dropFirst(6)) } ?? "?"
            let serial = parts.first { $0.hasPrefix("placement=") }.map { String($0.dropFirst(10)) } ?? "?"
            return "\(event)#\(serial)"
        }
    }

    /// A pinned window B (pid 200) in 2.3.1, listed as visible, and the moving window A (pid 100) elsewhere.
    func setUpPair(_ r: Rig) -> (a: FakeWindow, b: FakeWindow, pin: PinStore.Pin) {
        let b = FakeWindow(frame: Rect(x: 10, y: 10, width: 300, height: 200), pid: 200)
        _ = r.service.place(.parse("2.3.1")!, window: b)
        r.sched.runAll()
        r.ax.add(id: 9, b)
        let a = FakeWindow(frame: Rect(x: 1000, y: 600, width: 400, height: 300), pid: 100)
        r.ax.add(id: 1, a)
        r.ax.liveFrames = true
        let pins = r.service.pins(excludingPid: a.pid, excludingFrame: a.frame)
        XCTAssertEqual(pins, [PinStore.Pin(pid: 200, frame: r.expected("2.3.1"))])
        return (a, b, pins[0])
    }

    func testSwapTradesPlacesAndUpdatesBothPins() {
        let (r, rec) = rig(trace: false)
        let (a, b, _) = setUpPair(r)
        XCTAssertEqual(r.service.swap(.parse("2.3.1")!, window: a), .placed(r.expected("2.3.1")))
        r.sched.runAll()
        XCTAssertEqual(a.frame, r.expected("2.3.1"))
        XCTAssertEqual(b.frame, Rect(x: 1000, y: 600, width: 400, height: 300), "B takes A's previous frame")
        XCTAssertEqual(r.fb.beeps, 0)
        let live = r.service.pins.pinnedFrames(windows: r.ax.visibleWindows(), excludingPid: nil, excludingFrame: nil)
        XCTAssertEqual(Set(live.map(PlacementTrace.text)),
                       [PlacementTrace.text(r.expected("2.3.1")), PlacementTrace.text(Rect(x: 1000, y: 600, width: 400, height: 300))],
                       "both pin records follow their windows")
        XCTAssertTrue(rec.lines.isEmpty, "nothing is written with the trace off")
    }

    func testSwapFromAPinnedZoneUsesThatPinFrame() {
        let (r, _) = rig(trace: false)
        let (a, b, _) = setUpPair(r)
        _ = r.service.place(.parse("2.3.w")!, window: a)  // A pinned in w
        r.sched.runAll()
        a.frame = r.expected("2.3.w").offsetBy(1, 1)      // a pixel off, within the pin tolerance
        r.service.swap(.parse("2.3.1")!, window: a)
        r.sched.runAll()
        XCTAssertEqual(b.frame, r.expected("2.3.w"), "the two zones are traded exactly")
        XCTAssertEqual(a.frame, r.expected("2.3.1"))
    }

    func testSwapFromFullScreenFitsTheVisibleFrame() {
        let (r, _) = rig(trace: false)
        let (a, b, _) = setUpPair(r)
        a.frame = FakeDisplays.builtin.frame
        a.isFullScreen = true
        a.onExitFullScreen = { [unowned a] in a.isFullScreen = false; a.frame = Rect(x: 2000, y: 100, width: 800, height: 600) }
        XCTAssertEqual(r.service.swap(.parse("2.3.1")!, window: a), .exitingFullScreen)
        XCTAssertEqual(b.frame, FakeDisplays.builtin.visibleFrame, "B goes into the monitor A was full screen on")
        r.sched.runAll()
        XCTAssertEqual(a.frame, r.expected("2.3.1"))
    }

    /// The pinned window is gone or AX refuses it: the moving window stays placed (an overlap), a trace line, no beep.
    func testSwapWithAnUnreachablePinnedWindowKeepsTheMovingWindowPlaced() {
        let (r, rec) = rig()
        let (a, b, _) = setUpPair(r)
        r.ax.unreachable = [9]
        let before = b.setFrameCalls.count
        XCTAssertEqual(r.service.swap(.parse("2.3.1")!, window: a), .placed(r.expected("2.3.1")))
        r.sched.runAll()
        XCTAssertEqual(a.frame, r.expected("2.3.1"))
        XCTAssertEqual(b.setFrameCalls.count, before, "B is not touched")
        XCTAssertEqual(r.fb.beeps, 0)
        let failed = rec.lines.filter { $0.contains("event=swap-failed") }
        XCTAssertEqual(failed.count, 1)
        XCTAssertTrue(failed[0].contains("pid=200") && failed[0].contains("reason=gone"), failed[0])
        let live = r.service.pins.pinnedFrames(windows: r.ax.visibleWindows(), excludingPid: nil, excludingFrame: nil)
        XCTAssertEqual(live.count, 2, "both pins kept, as for overlap")
    }

    /// The pinned window ignores the move (an app refusing AX frame changes): the moving window stays placed, the
    /// pinned window's landing gives up (traced), its pin stays where it is; no beep.
    func testSwapWherePinnedWindowRefusesTheMove() {
        let (r, rec) = rig()
        let (a, b, _) = setUpPair(r)
        b.ignoreSizeCalls = 100; b.ignorePositionCalls = 100
        r.service.swap(.parse("2.3.1")!, window: a)
        r.sched.runAll()
        XCTAssertEqual(a.frame, r.expected("2.3.1"))
        XCTAssertEqual(b.frame, r.expected("2.3.1"), "B did not move")
        XCTAssertEqual(r.fb.beeps, 0)
        let ev = events(rec)
        XCTAssertTrue(ev.contains { $0.hasPrefix("swap#") }, "\(ev)")
        XCTAssertTrue(rec.lines.contains { $0.contains("event=gave-up") && $0.contains("pid=200") }, "\(ev)")
        let live = r.service.pins.pinnedFrames(windows: r.ax.visibleWindows(), excludingPid: nil, excludingFrame: nil)
        XCTAssertEqual(live, [r.expected("2.3.1"), r.expected("2.3.1")], "both windows sit in zone 1, both pinned (an overlap)")
    }

    /// DIRECTIVES §7 ②: both windows' in-flight landings end before either moves, so an old verify read never pulls a
    /// swapped window back to where it was placed before.
    func testSwapEndsInFlightWorkOnBothWindowsFirst() {
        let (r, rec) = rig()
        let b = FakeWindow(frame: Rect(x: 10, y: 10, width: 300, height: 200), pid: 200)
        _ = r.service.place(.parse("2.3.1")!, window: b)      // placement 1: verify pending
        r.ax.add(id: 9, b)
        let a = FakeWindow(frame: Rect(x: 1000, y: 600, width: 400, height: 300), pid: 100)
        _ = r.service.place(.parse("2.3.w")!, window: a)      // placement 2: verify pending
        r.ax.add(id: 1, a)
        r.ax.liveFrames = true
        XCTAssertFalse(r.sched.pending.isEmpty)
        rec.lines.removeAll()
        r.service.swap(.parse("2.3.1")!, window: a)
        let ev = events(rec)
        let ends = ev.prefix(2)
        XCTAssertEqual(Set(ends), ["superseded#2", "superseded#1"], "both old landings end before anything moves: \(ev)")
        XCTAssertTrue(ev.dropFirst(2).first?.hasPrefix("start#") == true, "\(ev)")
        r.sched.runAll()
        XCTAssertEqual(a.frame, r.expected("2.3.1"))
        XCTAssertEqual(b.frame, r.expected("2.3.w"), "B is not pulled back to zone 1 by its old verify")
    }

    /// Review I2: a swap while both windows' landings still verify keeps the Chromium enhanced-UI bypass across the
    /// new landings — enhanced UI is never turned back on in between (as `place` does for one window, §16.21 fix 1).
    func testSwapCarriesTheEnhancedUIBypassForBothWindows() {
        let (r, _) = rig(trace: false)
        let b = FakeWindow(frame: Rect(x: 10, y: 10, width: 300, height: 200), pid: 200)
        b.app.enhancedUI = true
        _ = r.service.place(.parse("2.3.1")!, window: b)      // verify pending
        r.ax.add(id: 9, b)
        let a = FakeWindow(frame: Rect(x: 1000, y: 600, width: 400, height: 300), pid: 100)
        a.app.enhancedUI = true
        _ = r.service.place(.parse("2.3.w")!, window: a)      // verify pending
        r.ax.add(id: 1, a)
        r.ax.liveFrames = true
        XCTAssertEqual(a.app.enhancedUISets, [false]); XCTAssertEqual(b.app.enhancedUISets, [false])
        r.service.swap(.parse("2.3.1")!, window: a)
        XCTAssertEqual(a.app.enhancedUISets, [false], "never back on during the swap")
        XCTAssertEqual(b.app.enhancedUISets, [false], "never back on during the swap")
        XCTAssertEqual(b.frame, r.expected("2.3.w"))
        r.sched.runAll()
        XCTAssertEqual(a.app.enhancedUISets, [false, true], "restored once the new landing ends")
        XCTAssertEqual(b.app.enhancedUISets, [false, true])
        XCTAssertEqual(a.frame, r.expected("2.3.1"))
        XCTAssertEqual(b.frame, r.expected("2.3.w"))
    }

    /// A swap whose placement does not go ahead gives the carried bypass back (enhanced UI on again).
    func testRefusedSwapReleasesTheCarriedBypass() {
        let (r, _) = rig(trace: false)
        let a = FakeWindow(frame: Rect(x: 1000, y: 600, width: 400, height: 300), pid: 100)
        a.app.enhancedUI = true
        _ = r.service.place(.parse("2.3.w")!, window: a)
        r.ax.add(id: 1, a)
        XCTAssertEqual(r.service.swap(.parse("7.3.1")!, window: a), .failed("monitor 7 is not connected"))
        XCTAssertEqual(a.app.enhancedUISets, [false, true])
    }

    /// DIRECTIVES §7 ① (review minor): the partner and the previous frame come from the OS after settling, not from a
    /// planned (unsettled) pin frame.
    func testSwapPicksThePartnerAndPreviousFrameFromTheOS() {
        let (r, _) = rig(trace: false)
        let zone1 = r.expected("2.3.1"), zoneW = r.expected("2.3.w")
        // B: a planned pin at zone 1, the window itself 40 pt narrower (a minimum-size clamp), never re-read since
        let b = FakeWindow(frame: Rect(x: zone1.x, y: zone1.y, width: zone1.width - 40, height: zone1.height), pid: 200)
        r.service.pins.record(pid: 200, frame: zone1, settled: false)
        r.ax.add(id: 9, b)
        // A: a planned pin at zone w, the window 3 pt off it (within the pin tolerance)
        let real = Rect(x: zoneW.x + 3, y: zoneW.y, width: zoneW.width - 3, height: zoneW.height)
        let a = FakeWindow(frame: real, pid: 100)
        r.service.pins.record(pid: 100, frame: zoneW, settled: false)
        r.ax.add(id: 1, a)
        r.ax.liveFrames = true
        r.service.swap(.parse("2.3.1")!, window: a)
        r.sched.runAll()
        XCTAssertEqual(a.frame, zone1)
        XCTAssertEqual(b.frame, real, "B found by its real frame, sent to A's real frame (not the planned zone w)")
    }

    /// Review I3 / §16.23 [제안]: A pinned in 1, B in 2, A placed over 1-2 — B's place would be under A: overlap.
    func testSwapWhosePreviousFrameOverlapsTheTargetOverlaps() {
        let (r, rec) = rig()
        let b = FakeWindow(frame: Rect(x: 10, y: 10, width: 300, height: 200), pid: 200)
        _ = r.service.place(.parse("2.3.2")!, window: b)
        r.ax.add(id: 9, b)
        let a = FakeWindow(frame: Rect(x: 1000, y: 600, width: 400, height: 300), pid: 100)
        _ = r.service.place(.parse("2.3.1")!, window: a)
        r.ax.add(id: 1, a)
        r.ax.liveFrames = true
        r.sched.runAll()
        let before = b.setFrameCalls.count
        r.service.swap(.parse("2.3.12")!, window: a)
        r.sched.runAll()
        XCTAssertEqual(a.frame, r.expected("2.3.12"))
        XCTAssertEqual(b.setFrameCalls.count, before, "B stays in zone 2, under A")
        XCTAssertTrue(rec.lines.contains { $0.contains("event=swap-skipped") && $0.contains("reason=previous-overlaps") })
    }

    func testSwapRefusedPlacementLeavesThePinnedWindow() {
        let (r, _) = rig(trace: false)
        let (a, b, _) = setUpPair(r)
        let before = b.setFrameCalls.count
        XCTAssertEqual(r.service.swap(.parse("7.3.1")!, window: a), .failed("monitor 7 is not connected"))
        XCTAssertEqual(b.setFrameCalls.count, before)
    }
}

/// Review I1: the zone screen's per-zone look — the lit / pending target of the lock-on is never dimmed.
final class ZoneLookTests: XCTestCase {
    func look(_ zone: Int, lit: Set<Int> = [], pending: Set<Int> = [], mark: PinMark, filled: Set<Int> = []) -> ZoneLook {
        ZoneLook.of(zone: zone, lit: lit, pending: pending, locked: [1], pinMark: mark, filled: filled)
    }

    func testPinnedZoneUnderSwapOrOverlapIsDimmedOnlyWhenNotTheTarget() {
        for mark in [PinMark.swap, .overlap] {
            XCTAssertEqual(look(1, mark: mark), .occupied(mark, dimmed: true))
            XCTAssertEqual(look(1, lit: [1], mark: mark), .occupied(mark, dimmed: false), "lit: brightest, like a free zone")
            XCTAssertEqual(look(1, lit: [1, 2], mark: mark), .occupied(mark, dimmed: false), "part of a merge preview")
            XCTAssertEqual(look(1, pending: [1], mark: mark), .occupied(mark, dimmed: false))
        }
    }

    func testOtherZoneLooks() {
        XCTAssertEqual(look(2, mark: .swap), .free)
        XCTAssertEqual(look(1, mark: .lock), .locked)
        XCTAssertEqual(look(1, lit: [1], mark: .lock), .locked, "block: never lit (the machine refuses it)")
        XCTAssertEqual(look(1, mark: .swap, filled: [1]), .filled, "§17.8 batch-filled wins")
    }

    func testSwapMarkUsesTheNumbersOpacity() {
        XCTAssertEqual(OccupiedZoneStyle.swapMarkAlpha, 1)
        XCTAssertGreaterThan(OccupiedZoneStyle.swapMarkSize(glyph: 20), 20)
    }
}

private extension Rect {
    func offsetBy(_ dx: Double, _ dy: Double) -> Rect { Rect(x: x + dx, y: y + dy, width: width, height: height) }
}
