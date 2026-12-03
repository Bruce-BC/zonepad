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
        let (a, b, pin) = setUpPair(r)
        XCTAssertEqual(r.service.swap(.parse("2.3.1")!, window: a, with: pin), .placed(r.expected("2.3.1")))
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
        let (a, b, pin) = setUpPair(r)
        _ = r.service.place(.parse("2.3.4")!, window: a)  // A pinned in 4
        r.sched.runAll()
        a.frame = r.expected("2.3.4").offsetBy(1, 1)      // a pixel off, within the pin tolerance
        r.service.swap(.parse("2.3.1")!, window: a, with: pin)
        r.sched.runAll()
        XCTAssertEqual(b.frame, r.expected("2.3.4"), "the two zones are traded exactly")
        XCTAssertEqual(a.frame, r.expected("2.3.1"))
    }

    func testSwapFromFullScreenFitsTheVisibleFrame() {
        let (r, _) = rig(trace: false)
        let (a, b, pin) = setUpPair(r)
        a.frame = FakeDisplays.builtin.frame
        a.isFullScreen = true
        a.onExitFullScreen = { [unowned a] in a.isFullScreen = false; a.frame = Rect(x: 2000, y: 100, width: 800, height: 600) }
        XCTAssertEqual(r.service.swap(.parse("2.3.1")!, window: a, with: pin), .exitingFullScreen)
        XCTAssertEqual(b.frame, FakeDisplays.builtin.visibleFrame, "B goes into the monitor A was full screen on")
        r.sched.runAll()
        XCTAssertEqual(a.frame, r.expected("2.3.1"))
    }

    /// The pinned window is gone or AX refuses it: the moving window stays placed (an overlap), a trace line, no beep.
    func testSwapWithAnUnreachablePinnedWindowKeepsTheMovingWindowPlaced() {
        let (r, rec) = rig()
        let (a, b, pin) = setUpPair(r)
        r.ax.unreachable = [9]
        let before = b.setFrameCalls.count
        XCTAssertEqual(r.service.swap(.parse("2.3.1")!, window: a, with: pin), .placed(r.expected("2.3.1")))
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
        let (a, b, pin) = setUpPair(r)
        b.ignoreSizeCalls = 100; b.ignorePositionCalls = 100
        r.service.swap(.parse("2.3.1")!, window: a, with: pin)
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
        _ = r.service.place(.parse("2.3.4")!, window: a)      // placement 2: verify pending
        r.ax.add(id: 1, a)
        r.ax.liveFrames = true
        XCTAssertFalse(r.sched.pending.isEmpty)
        let pin = r.service.pins(excludingPid: a.pid, excludingFrame: a.frame).first { $0.pid == 200 }!
        rec.lines.removeAll()
        r.service.swap(.parse("2.3.1")!, window: a, with: pin)
        let ev = events(rec)
        let ends = ev.prefix(2)
        XCTAssertEqual(Set(ends), ["superseded#2", "superseded#1"], "both old landings end before anything moves: \(ev)")
        XCTAssertTrue(ev.dropFirst(2).first?.hasPrefix("start#") == true, "\(ev)")
        r.sched.runAll()
        XCTAssertEqual(a.frame, r.expected("2.3.1"))
        XCTAssertEqual(b.frame, r.expected("2.3.4"), "B is not pulled back to zone 1 by its old verify")
    }

    func testSwapRefusedPlacementLeavesThePinnedWindow() {
        let (r, _) = rig(trace: false)
        let (a, b, pin) = setUpPair(r)
        let before = b.setFrameCalls.count
        XCTAssertEqual(r.service.swap(.parse("7.3.1")!, window: a, with: pin), .failed("monitor 7 is not connected"))
        XCTAssertEqual(b.setFrameCalls.count, before)
    }
}

private extension Rect {
    func offsetBy(_ dx: Double, _ dy: Double) -> Rect { Rect(x: x + dx, y: y + dy, width: width, height: height) }
}
