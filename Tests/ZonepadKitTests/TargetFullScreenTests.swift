import XCTest
import ZonepadCore
@testable import ZonepadKit

/// Spec §16.22 ZP-59: mapping onto a monitor whose visible Space is a full-screen app. `exit` (default) pops the
/// full-screen app out first and places once it has left; `refuse` refuses the placement. Never behind it.
/// Monitors of `Rig` left to right: 1 = left, 2 = mid, 3 = builtin; the moving window sits on mid.
final class TargetFullScreenTests: XCTestCase {
    final class Recorder { var lines: [String] = [] }

    let builtin = FakeDisplays.builtin
    /// Where a full-screen app on builtin lands once it has left full screen (macOS's own place for it).
    let poppedOut = Rect(x: 2000, y: 100, width: 800, height: 600)

    func rig(_ mode: TargetFullScreenMode = .exit, trace: Bool = false) -> (Rig, Recorder) {
        var c = ZonepadConfiguration.defaults
        c.targetFullScreen = mode
        c.placementTrace = trace
        let r = Rig(config: c)
        r.ax.liveFrames = true  // the on-screen list follows the windows (a full-screen app that left shrinks)
        let rec = Recorder()
        r.service.trace = PlacementTrace(write: { rec.lines.append($0) }, now: { Date(timeIntervalSince1970: 0) },
                                         appName: { "app\($0)" })
        return (r, rec)
    }

    /// A full-screen app window covering `display` (pid 500, id 50); `exits` = it leaves full screen when asked.
    @discardableResult
    func fullScreenApp(_ r: Rig, on display: DisplayInfo? = nil, exits: Bool = true, id: Int = 50,
                       pid: Int32 = 500) -> FakeWindow {
        let d = display ?? builtin
        let fs = FakeWindow(frame: d.frame, pid: pid); fs.isFullScreen = true
        if exits {
            let out = poppedOut
            fs.onExitFullScreen = { [unowned fs] in fs.isFullScreen = false; fs.frame = out }
        }
        r.ax.add(id: id, app: "Safari", fs)
        return fs
    }

    func mover() -> FakeWindow { FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300)) }

    func lines(_ rec: Recorder, _ event: String) -> [String] { rec.lines.filter { $0.contains("event=\(event) ") } }

    // MARK: - exit (해석 A, default)

    func testExitsTheTargetFullScreenAppThenPlacesAndFocuses() {
        let (r, _) = rig()
        let fs = fullScreenApp(r)
        let w = mover()
        XCTAssertEqual(r.service.place(.parse("3.3.12")!, window: w), .exitingTargetFullScreen(monitor: 3))
        XCTAssertEqual(fs.exitFullScreenCalls, 1, "the full-screen app is asked to leave full screen")
        XCTAssertTrue(w.setFrameCalls.isEmpty, "nothing moves while the monitor still shows the full-screen app")
        XCTAssertEqual(w.focusCalls, 0)
        XCTAssertEqual(r.sched.pending.map(\.delay), [0.35], "the §16.15 first check")
        r.sched.runAll()
        XCTAssertEqual(w.setFrameCalls.last, r.expected("3.3.12"))
        XCTAssertEqual(w.focusCalls, 1, "the placed window is raised + focused over the popped-out app")
        XCTAssertFalse(fs.touched, "the popped-out app stays where macOS puts it")
        XCTAssertEqual(fs.frame, poppedOut)
        XCTAssertEqual(r.fb.beeps, 0)
    }

    /// The exit takes its time (an app's own animation): every poll waits; the placement comes after the monitor
    /// reads as windowed three times in a row — AX not full screen AND no full-bounds window on its on-screen list.
    func testLateExitIsWaitedFor() {
        let (r, _) = rig()
        let fs = fullScreenApp(r, exits: false)
        let w = mover()
        var polls = 0
        r.service.schedule = { _, work in
            polls += 1
            if polls == 4 { fs.isFullScreen = false }  // AX says windowed, the Space still shows it full-bounds
            if polls == 8 { fs.frame = Rect(x: 2000, y: 100, width: 800, height: 600) }
            r.sched.schedule(0, work)
        }
        _ = r.service.place(.parse("3.3.1")!, window: w)
        var placedAt: Int?
        w.onSetFrame = { _ in if placedAt == nil { placedAt = polls } }
        r.sched.runAll()
        XCTAssertEqual(w.setFrameCalls.last, r.expected("3.3.1"))
        XCTAssertEqual(placedAt, 10, "three windowed reads in a row (polls 8, 9, 10) before the placement")
        XCTAssertEqual(fs.exitFullScreenCalls, 1)
        XCTAssertEqual(r.fb.beeps, 0)
    }

    func testTimeoutLeavesTheWindowBeepsAndLogsZE307() {
        let (r, rec) = rig(trace: true)
        let fs = fullScreenApp(r, exits: false)
        let w = mover()
        XCTAssertEqual(r.service.place(.parse("3.3.12")!, window: w), .exitingTargetFullScreen(monitor: 3))
        r.sched.runAll()
        XCTAssertTrue(w.setFrameCalls.isEmpty, "never sent behind the full-screen app")
        XCTAssertEqual(w.focusCalls, 0)
        XCTAssertEqual(fs.exitFullScreenCalls, 1)
        XCTAssertEqual(r.fb.beeps, 1)
        XCTAssertTrue(r.sched.pending.isEmpty, "polling stops at the limit")
        XCTAssertLessThanOrEqual(r.sched.now, 3.3, "about 3 s")
        let t = lines(rec, "target-fullscreen")
        XCTAssertEqual(t.count, 1, rec.lines.joined(separator: "\n"))
        XCTAssertTrue(t[0].contains("result=timeout") && t[0].contains(ErrorCode.targetFullScreen), t[0])
        XCTAssertEqual(ErrorCode.targetFullScreen, "ZE307")
    }

    /// 판정 애매: a full-bounds window AX cannot reach, or whose AXFullScreen cannot be read → no move, beep, ZE307.
    func testAmbiguousMonitorIsNotMappedOnto() {
        for unreadable in [false, true] {
            let (r, rec) = rig(trace: true)
            let fs = fullScreenApp(r)
            if unreadable { fs.fullScreenReadable = false } else { r.ax.unreachable = [50] }
            let w = mover()
            let outcome = r.service.place(.parse("3.3.12")!, window: w)
            guard case .failed(let m) = outcome else { return XCTFail("\(outcome)") }
            XCTAssertTrue(m.contains("monitor 3"), m)
            r.sched.runAll()
            XCTAssertFalse(w.touched, "unreadable=\(unreadable)")
            XCTAssertEqual(fs.exitFullScreenCalls, 0)
            XCTAssertEqual(r.fb.beeps, 1)
            let t = lines(rec, "target-fullscreen")
            XCTAssertEqual(t.count, 1)
            XCTAssertTrue(t[0].contains("result=ambiguous") && t[0].contains("ZE307"), t[0])
        }
    }

    /// What the OS says wins: a full-bounds window whose AXFullScreen reads false is on the visible desktop Space
    /// (nothing can go behind it) → a plain placement.
    func testFullBoundsWindowThatIsNotFullScreenIsPlacedOnto() {
        let (r, rec) = rig(trace: true)
        let cover = fullScreenApp(r); cover.isFullScreen = false
        let w = mover()
        XCTAssertEqual(r.service.place(.parse("3.3.12")!, window: w), .placed(r.expected("3.3.12")))
        XCTAssertEqual(cover.exitFullScreenCalls, 0)
        XCTAssertEqual(r.fb.beeps, 0)
        XCTAssertTrue(lines(rec, "target-fullscreen").first?.contains("result=none") ?? false, rec.lines.joined(separator: "\n"))
    }

    func testMonitorWithoutFullScreenAppPlacesAtOnce() {
        let (r, rec) = rig(trace: true)
        fullScreenApp(r)  // on builtin; the placement goes to left
        let w = mover()
        XCTAssertEqual(r.service.place(.parse("1.3.12")!, window: w), .placed(r.expected("1.3.12")))
        XCTAssertTrue(lines(rec, "target-fullscreen").isEmpty, "nothing to report on a monitor without a full-bounds window")
    }

    /// The window moved is that full-screen window itself (same monitor): §16.15 unchanged.
    func testSameMonitorFullScreenWindowIsTheZP45Path() {
        let (r, _) = rig()
        let fs = fullScreenApp(r)
        XCTAssertEqual(r.service.place(.parse("3.3.1")!, window: fs), .exitingFullScreen)
        XCTAssertEqual(fs.exitFullScreenCalls, 1)
        r.sched.runAll()
        XCTAssertEqual(fs.setFrameCalls.last, r.expected("3.3.1"))
        XCTAssertEqual(r.fb.beeps, 0)
        // refuse never refuses a window's own monitor
        let (r2, _) = rig(.refuse)
        let fs2 = fullScreenApp(r2)
        XCTAssertEqual(r2.service.place(.parse("3.3.1")!, window: fs2), .exitingFullScreen)
    }

    /// The window moved is full screen (on mid) and the target monitor shows a full-screen app too: both leave,
    /// the placement waits for both.
    func testMovingWindowAndTargetMonitorBothFullScreen() {
        let (r, _) = rig()
        let fs = fullScreenApp(r, exits: false)
        let w = FakeWindow(frame: FakeDisplays.mid.frame); w.isFullScreen = true
        w.onExitFullScreen = { [unowned w] in w.isFullScreen = false; w.frame = Rect(x: 200, y: 200, width: 800, height: 600) }
        r.ax.add(id: 1, w)
        var polls = 0
        r.service.schedule = { _, work in
            polls += 1
            if polls == 6 { fs.isFullScreen = false; fs.frame = Rect(x: 2000, y: 100, width: 800, height: 600) }
            r.sched.schedule(0, work)
        }
        XCTAssertEqual(r.service.place(.parse("3.3.12")!, window: w), .exitingTargetFullScreen(monitor: 3))
        XCTAssertEqual(w.exitFullScreenCalls, 1)
        XCTAssertEqual(fs.exitFullScreenCalls, 1)
        var placedAt: Int?
        w.onSetFrame = { _ in if placedAt == nil { placedAt = polls } }
        r.sched.runAll()
        XCTAssertEqual(w.setFrameCalls.last, r.expected("3.3.12"))
        XCTAssertEqual(placedAt, 8, "the moving window settled early; the target needs three windowed reads (6, 7, 8)")
        XCTAssertEqual(w.focusCalls, 1)
        XCTAssertEqual(r.fb.beeps, 0)
    }

    /// §17.8 / CLI: windows mapped one after another onto the same full-screen monitor ask it to leave once; each
    /// is placed once it has left.
    func testSeveralPlacementsRequestTheExitOnce() {
        let (r, _) = rig()
        let fs = fullScreenApp(r, exits: false)
        let a = mover(), b = FakeWindow(frame: Rect(x: 600, y: 100, width: 400, height: 300), pid: 101)
        XCTAssertEqual(r.service.place(.parse("3.3.1")!, window: a), .exitingTargetFullScreen(monitor: 3))
        XCTAssertEqual(r.service.place(.parse("3.3.2")!, window: b), .exitingTargetFullScreen(monitor: 3))
        XCTAssertEqual(fs.exitFullScreenCalls, 1, "once per monitor")
        fs.isFullScreen = false; fs.frame = poppedOut  // it leaves
        r.sched.runAll()
        XCTAssertEqual(a.setFrameCalls.last, r.expected("3.3.1"))
        XCTAssertEqual(b.setFrameCalls.last, r.expected("3.3.2"))
        // a third window after it has left: nothing to leave, placed at once
        let c = FakeWindow(frame: Rect(x: 100, y: 500, width: 400, height: 300), pid: 102)
        XCTAssertEqual(r.service.place(.parse("3.3.q")!, window: c), .placed(r.expected("3.3.q")))
        XCTAssertEqual(fs.exitFullScreenCalls, 1)
    }

    /// Order rule (b): a newer command for the same window ends the older wait — it never moves the window later.
    func testNewerPlacementOfTheSameWindowEndsTheWait() {
        let (r, rec) = rig(trace: true)
        let fs = fullScreenApp(r, exits: false)
        let w = mover()
        _ = r.service.place(.parse("3.3.12")!, window: w)
        XCTAssertEqual(r.service.place(.parse("1.3.1")!, window: w), .placed(r.expected("1.3.1")))
        fs.isFullScreen = false; fs.frame = poppedOut
        r.sched.runAll()
        XCTAssertEqual(w.setFrameCalls, [r.expected("1.3.1")], "the old wait never places it on monitor 3")
        XCTAssertEqual(w.focusCalls, 0)
        XCTAssertEqual(r.fb.beeps, 0)
        XCTAssertEqual(lines(rec, "superseded").count, 1, rec.lines.joined(separator: "\n"))
        // the same for the §16.15 wait of a full-screen window
        let (r2, _) = rig()
        let full = FakeWindow(frame: FakeDisplays.mid.frame); full.isFullScreen = true
        _ = r2.service.place(.parse("2.3.12")!, window: full)
        full.isFullScreen = false; full.frame = Rect(x: 200, y: 200, width: 800, height: 600)
        XCTAssertEqual(r2.service.place(.parse("1.3.1")!, window: full), .placed(r2.expected("1.3.1")))
        r2.sched.runAll()
        XCTAssertEqual(full.setFrameCalls, [r2.expected("1.3.1")])
    }

    /// The trace line: monitor number, display id, the full-screen app's pid, the result; never a window title.
    func testTraceLine() {
        let (r, rec) = rig(trace: true)
        fullScreenApp(r)
        let w = mover()
        r.ax.add(id: 1, app: "Ghostty", w)  // snapshot titles "t1", "t50"
        _ = r.service.place(.parse("3.3.12")!, window: w)
        r.sched.runAll()
        let t = lines(rec, "target-fullscreen")
        XCTAssertEqual(t.count, 1, rec.lines.joined(separator: "\n"))
        XCTAssertTrue(t[0].contains("monitor=3 display=B app-pid=500 result=exited"), t[0])
        XCTAssertFalse(t[0].contains(ErrorCode.targetFullScreen))
        for l in rec.lines { XCTAssertFalse(l.contains("t1") || l.contains("t50"), l) }
        // the line comes before the placement's own frame lines
        let order = rec.lines.map { $0.components(separatedBy: "event=")[1].split(separator: " ")[0] }
        XCTAssertLessThan(order.firstIndex(of: "target-fullscreen")!, order.firstIndex(of: "setFrame")!)
    }

    // MARK: - wildcard (§16.12)

    /// A monitor showing a full-screen app is never 「빈 모니터」 — also when that window is in the batch.
    func testWildcardSkipsAFullScreenMonitor() {
        for mode in [TargetFullScreenMode.exit, .refuse] {
            let (r, _) = rig(mode)
            let ordered = r.service.orderedDisplays()
            let w = mover()
            r.ax.add(id: 1, w)
            r.ax.add(id: 2, FakeWindow(frame: Rect(x: -1900, y: -150, width: 1000, height: 800), pid: 200))  // fills left
            let fs = fullScreenApp(r)
            // left is filled, builtin shows a full-screen app: mid (holding only the target) is the one empty monitor
            XCTAssertEqual(r.service.emptyMonitorIndex(pid: w.pid, frame: w.frame, displays: ordered, currentIndex: 2), 2)
            let batch = r.ax.visibleWindows().filter { $0.id == 50 }
            XCTAssertEqual(r.service.emptyMonitorIndex(pid: w.pid, frame: w.frame, displays: ordered, currentIndex: 2,
                                                       excluding: batch), 2,
                           "a batch window left out of the test still shows full screen on builtin")
            fs.isFullScreen = false; fs.frame = poppedOut
            XCTAssertEqual(r.service.emptyMonitorIndex(pid: w.pid, frame: w.frame, displays: ordered, currentIndex: 2,
                                                       excluding: batch), 3, "once it has left, builtin is empty again")
        }
    }

    // MARK: - refuse (해석 B)

    func testRefuseKeepsEverythingAndBeeps() {
        let (r, rec) = rig(.refuse, trace: true)
        let fs = fullScreenApp(r)
        let w = mover()
        let before = w.frame
        XCTAssertEqual(r.service.place(.parse("3.3.12")!, window: w), .refusedTargetFullScreen(monitor: 3))
        r.sched.runAll()
        XCTAssertEqual(w.frame, before)
        XCTAssertTrue(w.setFrameCalls.isEmpty)
        XCTAssertEqual(fs.exitFullScreenCalls, 0, "the full-screen app stays")
        XCTAssertTrue(fs.isFullScreen)
        XCTAssertEqual(r.fb.beeps, 1)
        let t = lines(rec, "target-fullscreen")
        XCTAssertEqual(t.count, 1)
        XCTAssertTrue(t[0].contains("result=refused"), t[0])
        XCTAssertFalse(t[0].contains("ZE307"), "doing what the setting says is no error")
        // a full-screen window itself is not even asked to leave when its target refuses
        let (r2, _) = rig(.refuse)
        fullScreenApp(r2)
        let full = FakeWindow(frame: FakeDisplays.mid.frame); full.isFullScreen = true
        XCTAssertEqual(r2.service.place(.parse("3.3.12")!, window: full), .refusedTargetFullScreen(monitor: 3))
        XCTAssertEqual(full.exitFullScreenCalls, 0)
    }

    /// The refused window bounces toward the target monitor (at most 24 pt) and comes back, through the mover's
    /// animation; `[animation] mode = "none"` skips it.
    func testRefuseBouncesTowardTheTargetMonitor() {
        let (r, _) = rig(.refuse)
        fullScreenApp(r)
        let bounce = FakeAnimator()
        r.service.mover = AnimationCoordinator(mode: .ghost, motion: FakeMotion().settings, immediate: ImmediateMover(),
                                               ghost: FakeAnimator(), live: FakeAnimator(), bounce: bounce)
        let w = mover()
        let home = w.frame!
        _ = r.service.place(.parse("3.3.12")!, window: w)
        XCTAssertEqual(bounce.animations.count, 1)
        let out = bounce.animations[0]
        XCTAssertEqual(out.from, home)
        let dx = out.to.x - home.x, dy = out.to.y - home.y
        XCTAssertGreaterThan(dx, 0, "toward builtin (to the right)")
        XCTAssertEqual((dx * dx + dy * dy).squareRoot(), RefusalBounce.distance, accuracy: 0.001)
        XCTAssertEqual(RefusalBounce.distance, 24)
        XCTAssertEqual(out.to.width, home.width); XCTAssertEqual(out.to.height, home.height)
        bounce.complete()
        XCTAssertEqual(bounce.animations.count, 2)
        XCTAssertEqual(bounce.animations[1].from, out.to)
        XCTAssertEqual(bounce.animations[1].to, home)
        bounce.complete()
        XCTAssertEqual(w.frame, home, "back in place")
        XCTAssertFalse(r.service.mover.isMoving)
        // mode none: no bounce
        let (r2, _) = rig(.refuse)
        fullScreenApp(r2)
        let quiet = FakeAnimator()
        r2.service.mover = AnimationCoordinator(mode: .none, motion: FakeMotion().settings, immediate: ImmediateMover(),
                                                ghost: FakeAnimator(), live: FakeAnimator(), bounce: quiet)
        _ = r2.service.place(.parse("3.3.12")!, window: mover())
        XCTAssertTrue(quiet.animations.isEmpty)
        XCTAssertEqual(r2.fb.beeps, 1)
    }

    // MARK: - CLI `place`

    func testCLIReplies() {
        let (r, _) = rig()
        fullScreenApp(r)
        r.ax.focused = mover()
        let resp = r.handler().handle(.place(address: "3.3.12", app: nil))
        XCTAssertTrue(resp.ok)
        XCTAssertEqual(resp.message, "leaving full screen on monitor 3, then placing 3.3.12")
        let (r2, _) = rig(.refuse)
        fullScreenApp(r2)
        r2.ax.focused = mover()
        let refused = r2.handler().handle(.place(address: "3.3.12", app: nil))
        XCTAssertFalse(refused.ok)
        XCTAssertEqual(refused.message, "target monitor 3 is showing a full-screen app (target_fullscreen = refuse)")
        XCTAssertEqual(refused.processExitCode, 1)
    }
}

/// §16.22 through the key session's multi-mapping batch (§17.8).
extension MultiMappingSessionTests {
    func fullScreenOnBuiltin(_ r: Rig) -> FakeWindow {
        let fs = FakeWindow(frame: FakeDisplays.builtin.frame, pid: 500); fs.isFullScreen = true
        r.ax.add(id: 50, app: "Safari", fs)
        return fs
    }

    /// exit: two heads mapped onto the full-screen monitor ask it to leave once; both land once it has left.
    func testBatchOntoFullScreenMonitorExitsOnce() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        r.ax.liveFrames = true
        let w = windows(r, 2)
        let fs = fullScreenOnBuiltin(r)
        pick(s, [.digit1, .digit2])
        tap(s, .digit3); tap(s, .digit3)
        tap(s, .digit1)
        XCTAssertEqual(deck(o)?.cards.map(\.id), [2], "the deck does not wait for the exit")
        tap(s, .digit2)
        XCTAssertTrue(s.isIdle)
        XCTAssertEqual(fs.exitFullScreenCalls, 1, "once per monitor")
        XCTAssertTrue(w[0].setFrameCalls.isEmpty && w[1].setFrameCalls.isEmpty)
        fs.isFullScreen = false; fs.frame = Rect(x: 2000, y: 100, width: 800, height: 600)
        r.sched.runAll()
        XCTAssertEqual(w[0].setFrameCalls.last, r.expected("3.3.1"))
        XCTAssertEqual(w[1].setFrameCalls.last, r.expected("3.3.2"))
        XCTAssertEqual(r.fb.beeps, 0)
    }

    /// refuse: the head aimed at the full-screen monitor is refused and stays in the deck; another monitor takes it.
    func testBatchRefusedHeadStaysInDeck() {
        var c = ZonepadConfiguration.defaults
        c.targetFullScreen = .refuse
        let r = Rig(config: c); let o = FakeOverlay(); let s = makeSession(r, o, config: c)
        let w = windows(r, 2)
        let fs = fullScreenOnBuiltin(r)
        pick(s, [.digit1, .digit2])
        tap(s, .digit3); tap(s, .digit3)
        tap(s, .digit1)
        XCTAssertEqual(r.fb.beeps, 1)
        XCTAssertFalse(w[0].touched)
        XCTAssertEqual(fs.exitFullScreenCalls, 0)
        XCTAssertEqual(deck(o)?.cards.map(\.id), [1, 2], "the refused head is still the head")
        XCTAssertFalse(s.isIdle)
        tap(s, .escape); tap(s, .escape)
        tap(s, .digit1); tap(s, .digit3); tap(s, .digit1)
        XCTAssertTrue(w[0].setFrameCalls.isEmpty, "§17.8 (2026-12-03): a place only")
        XCTAssertEqual(deck(o)?.cards.map(\.id), [2])
        tap(s, .f)  // the finish key: the windows with a place move now
        XCTAssertEqual(w[0].setFrameCalls, [r.expected("1.3.1")])
        XCTAssertTrue(s.isIdle)
        r.sched.runAll()
        XCTAssertEqual(fs.exitFullScreenCalls, 0)
    }
}

/// Review round 1.
extension MultiMappingSessionTests {
    /// Important 1, rule (b): a key session that takes over a window still waiting for a full-screen exit ends that
    /// wait — cancelling the session leaves the window where it is, even once the full-screen app has left.
    func testSessionOnAWaitingWindowEndsItsWait() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        r.ax.liveFrames = true
        let fs = fullScreenOnBuiltin(r)
        let w = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300))
        r.ax.add(id: 1, w)
        XCTAssertEqual(r.service.place(.parse("3.3.12")!, window: w), .exitingTargetFullScreen(monitor: 3))  // e.g. the CLI
        r.ax.focused = w
        tap(s, .tab, .option)  // the session captures the same window
        tap(s, .escape)
        XCTAssertTrue(s.isIdle)
        fs.isFullScreen = false; fs.frame = Rect(x: 2000, y: 100, width: 800, height: 600)
        r.sched.runAll()
        XCTAssertTrue(w.setFrameCalls.isEmpty, "the older wait never moves the window after the newer command")
        XCTAssertEqual(w.focusCalls, 0)
        XCTAssertEqual(r.fb.beeps, 0)
    }

    /// Important 2 (a): one judgement for every path — a full-bounds window whose AXFullScreen reads false is no
    /// full-screen app, so a batch head under `refuse` is placed onto that monitor like a single placement.
    func testBatchRefuseUsesTheAXJudgement() {
        var c = ZonepadConfiguration.defaults
        c.targetFullScreen = .refuse
        let r = Rig(config: c); let o = FakeOverlay(); let s = makeSession(r, o, config: c)
        let w = windows(r, 2)
        let cover = fullScreenOnBuiltin(r); cover.isFullScreen = false  // a windowed window filling builtin
        pick(s, [.digit1, .digit2])
        tap(s, .digit3); tap(s, .digit3)
        tap(s, .digit1)
        XCTAssertEqual(deck(o)?.cards.map(\.id), [2])
        tap(s, .f)
        XCTAssertEqual(w[0].setFrameCalls, [r.expected("3.3.1")])
        XCTAssertEqual(r.fb.beeps, 0)
        XCTAssertEqual(cover.exitFullScreenCalls, 0)
    }

    /// Important 2 (b), §17.8 (2026-12-03): the monitor turned full screen after the zone screen was read — the machine
    /// let the place through; when the batch lands the service refuses that window (beep, it stays where it is), the
    /// other windows of the batch still move.
    func testServiceRefusedAtLandingLeavesThatWindow() {
        var c = ZonepadConfiguration.defaults
        c.targetFullScreen = .refuse
        let r = Rig(config: c); let o = FakeOverlay(); let s = makeSession(r, o, config: c)
        let w = windows(r, 3)
        pick(s, [.digit1, .digit2, .digit3])
        tap(s, .digit2); tap(s, .digit3)
        tap(s, .digit1)                                   // window 1 → 2.3.1
        tap(s, .escape); tap(s, .escape)
        tap(s, .digit3); tap(s, .digit3)                  // builtin's zone screen: no full-screen app yet
        let fs = fullScreenOnBuiltin(r)                   // a full-screen app appears on builtin
        tap(s, .digit1)                                   // window 2 → 3.3.1 (the machine read no full screen)
        XCTAssertTrue(w.allSatisfy { !$0.touched }, "places only")
        XCTAssertEqual(r.fb.beeps, 0)
        tap(s, .f)                                        // the batch lands
        XCTAssertEqual(w[0].setFrameCalls, [r.expected("2.3.1")])
        XCTAssertFalse(w[1].touched, "refused at the landing")
        XCTAssertFalse(w[2].touched, "no place, stays")
        XCTAssertEqual(fs.exitFullScreenCalls, 0)
        XCTAssertEqual(r.fb.beeps, 1)
        XCTAssertTrue(s.isIdle)
        XCTAssertEqual(w[0].focusCalls, 1, "the batch ends on its first window")
    }
}

extension TargetFullScreenTests {
    /// Important 2: the monitors a batch head is refused for, and the wildcard's 「not empty」, come from the same
    /// judgement as a single placement — AX true = full screen; AX false = windowed; unreadable / unreachable =
    /// unsure (not a refusal, but never an empty monitor either).
    func testOneJudgementForBatchAndWildcard() {
        let (r, _) = rig(.refuse)
        let ordered = r.service.orderedDisplays()
        // left and mid are filled: builtin is the only monitor the wildcard could pick
        r.ax.add(id: 2, FakeWindow(frame: ordered[0].visibleFrame, pid: 200))
        r.ax.add(id: 3, FakeWindow(frame: ordered[1].visibleFrame, pid: 300))
        let fs = fullScreenApp(r)
        let batch = r.ax.visibleWindows().filter { $0.id == 50 }
        XCTAssertEqual(r.service.fullScreenMonitorIndices(pid: nil, frame: nil, displays: ordered), [3])
        XCTAssertNil(r.service.emptyMonitorIndex(pid: nil, frame: nil, displays: ordered, currentIndex: 2, excluding: batch))
        fs.isFullScreen = false
        XCTAssertEqual(r.service.fullScreenMonitorIndices(pid: nil, frame: nil, displays: ordered), [])
        XCTAssertEqual(r.service.emptyMonitorIndex(pid: nil, frame: nil, displays: ordered, currentIndex: 2,
                                                   excluding: batch), 3, "a windowed batch window does not hold builtin")
        fs.fullScreenReadable = false
        XCTAssertEqual(r.service.fullScreenMonitorIndices(pid: nil, frame: nil, displays: ordered), [],
                       "unsure is not a refusal (the service judges it: ZE307)")
        XCTAssertNil(r.service.emptyMonitorIndex(pid: nil, frame: nil, displays: ordered, currentIndex: 2,
                                                 excluding: batch), "an unsure monitor is never empty")
    }
}
