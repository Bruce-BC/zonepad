import XCTest
import ZonepadCore
@testable import ZonepadKit

final class PlacementServiceTests: XCTestCase {
    func win(_ x: Double, _ y: Double, _ w: Double = 400, _ h: Double = 300) -> FakeWindow {
        FakeWindow(frame: Rect(x: x, y: y, width: w, height: h))
    }

    func testPlaceSetsFrameOnce() {
        let r = Rig(); let w = win(100, 100)
        let expected = r.expected("2.3.1")
        XCTAssertEqual(r.service.place(.parse("2.3.1")!, window: w), .placed(expected))
        XCTAssertEqual(w.setFrameCalls, [expected])
        XCTAssertTrue(w.setOriginCalls.isEmpty)
    }

    /// §16.6: a successful placement pins the planned frame under the window's pid.
    func testPlaceRecordsPin() {
        let r = Rig(); let w = win(100, 100)
        let expected = r.expected("2.3.1")
        _ = r.service.place(.parse("2.3.1")!, window: w)
        r.ax.add(id: 1, w)
        XCTAssertEqual(r.service.pins.pinnedFrames(windows: r.ax.visibleWindows(), excludingPid: nil, excludingFrame: nil), [expected])
        let fixed = win(100, 100); fixed.isResizable = false
        let moved = r.service.place(.parse("3.e.2")!, window: fixed)
        guard case .movedOnly(let m) = moved else { return XCTFail("\(moved)") }
        XCTAssertEqual(r.service.pins.count, 2)
        r.ax.windows = []; r.ax.add(id: 2, fixed)
        XCTAssertEqual(r.service.pins.pinnedFrames(windows: r.ax.visibleWindows(), excludingPid: nil, excludingFrame: nil), [m])
        // failures pin nothing
        let before = r.service.pins.count
        _ = r.service.place(.parse("7.d.1")!, window: w)
        XCTAssertEqual(r.service.pins.count, before)
    }

    /// I1/M3: a window that clamps to a minimum size ends >4 px from the target; the pin keeps the settled frame.
    func testPinSurvivesMinSizeClampAndReleasesOnUserMove() {
        let r = Rig(); let w = win(100, 100)
        let target = r.expected("2.3.1")
        w.onSetFrame = { [unowned w] t in w.frame = Rect(x: t.x, y: t.y, width: t.width + 80, height: t.height + 60) }
        _ = r.service.place(.parse("2.3.1")!, window: w)
        let settled = w.frame!
        XCTAssertGreaterThan(settled.width - target.width, 4)
        r.ax.add(id: 1, w)
        XCTAssertEqual(r.service.pinnedFrames(excludingPid: nil, excludingFrame: nil), [settled])
        XCTAssertEqual(r.service.pinnedFrames(excludingPid: nil, excludingFrame: nil), [settled], "still there on the next check")
        let zones = ZoneLocking.locked(zoneFrames: [1: target], pinned: r.service.pinnedFrames(excludingPid: nil, excludingFrame: nil))
        XCTAssertEqual(zones, [1])
        w.frame = Rect(x: settled.x + 5, y: settled.y, width: settled.width, height: settled.height)
        r.ax.windows = []; r.ax.add(id: 1, w)
        XCTAssertEqual(r.service.pinnedFrames(excludingPid: nil, excludingFrame: nil), [], "user move releases")
    }

    /// I2: while an animation is in flight the record is not judged; it adopts the landed frame afterwards.
    func testPinNotJudgedWhileAnimatingThenAdoptsLandedFrame() {
        let r = Rig(); let w = win(100, 100)
        let motion = FakeMotion(); let ghost = FakeAnimator(), live = FakeAnimator()
        r.service.mover = AnimationCoordinator(mode: .ghost, motion: motion.settings, immediate: ImmediateMover(), ghost: ghost, live: live)
        let target = r.expected("2.3.1")
        _ = r.service.place(.parse("2.3.1")!, window: w)
        XCTAssertTrue(r.service.mover.isMoving)
        r.ax.add(id: 1, w)  // window still at its old frame
        XCTAssertEqual(r.service.pinnedFrames(excludingPid: nil, excludingFrame: nil), [target])
        XCTAssertEqual(r.service.livePinCount(), 1)
        w.onSetFrame = { [unowned w] t in w.frame = Rect(x: t.x, y: t.y, width: t.width + 80, height: t.height) }
        ghost.complete()
        r.ax.windows = []; r.ax.add(id: 1, w)
        let landed = w.frame!
        XCTAssertEqual(r.service.pinnedFrames(excludingPid: nil, excludingFrame: nil), [landed])
        XCTAssertEqual(r.service.pinnedFrames(excludingPid: nil, excludingFrame: nil), [landed])
    }

    /// Task 2 review M(3): the immediate path pins the reached frame only when it is the target; a transient
    /// frame (the app still resizing) is kept as the planned target and the landed frame adopted later.
    func testImmediatePathDoesNotPinTransientFrame() {
        let r = Rig(); let w = win(100, 100)
        let target = r.expected("2.3.1")
        w.onSetFrame = { [unowned w] t in w.frame = Rect(x: t.x, y: t.y, width: t.width + 50, height: t.height) }
        _ = r.service.place(.parse("2.3.1")!, window: w)
        let landed = Rect(x: target.x, y: target.y, width: target.width + 80, height: target.height + 60)
        w.frame = landed  // the app finishes its own resize after the AX call returned
        r.ax.add(id: 1, w)
        XCTAssertEqual(r.service.pinnedFrames(excludingPid: nil, excludingFrame: nil), [landed])
    }

    /// Task 2 review M(2): `isMoving` is read before the window list, so a move that lands in between is not
    /// judged against the pre-move list.
    func testPinChecksReadIsMovingBeforeWindows() {
        final class LoggingMover: WindowMover {
            var log: [String] = []
            func move(_ window: WindowPort, to target: Rect, from: Rect?, visualFrom: Rect?) { window.setFrame(target) }
            func settleAll() {}
            var isMoving: Bool { log.append("isMoving"); return false }
        }
        let r = Rig(); let mover = LoggingMover(); r.service.mover = mover
        r.ax.onVisibleWindows = { mover.log.append("windows") }
        _ = r.service.pinnedFrames(excludingPid: nil, excludingFrame: nil)
        _ = r.service.livePinCount()
        XCTAssertEqual(mover.log, ["isMoving", "windows", "isMoving", "windows"])
    }

    /// M1: a status query never removes records.
    func testLivePinCountDoesNotMutate() {
        let r = Rig(); let w = win(100, 100)
        _ = r.service.place(.parse("2.3.1")!, window: w)
        XCTAssertEqual(r.service.livePinCount(), 0, "window not in the visible list")
        XCTAssertEqual(r.service.pins.count, 1, "record kept")
        r.ax.add(id: 1, w)
        XCTAssertEqual(r.service.livePinCount(), 1)
    }

    /// §16.9: every successful placement records its preset for the display it landed on (by display id).
    func testPlaceRecordsRecentPreset() {
        let r = Rig(); let w = win(100, 100)  // on M (monitor 2 left to right)
        let order = ["L", "M", "B"]
        XCTAssertNil(r.service.recent.snapshot(orderedDisplayIDs: order).last)
        XCTAssertEqual(r.service.place(.parse("2.q.1")!, window: w), .placed(r.expected("2.q.1")))
        var s = r.service.recent.snapshot(orderedDisplayIDs: order)
        XCTAssertEqual(s.byIndex, [2: .q]); XCTAssertEqual(s.last, .q)
        // `0` records under the display the window is on
        _ = r.service.place(.parse("0.3.1")!, window: w)
        s = r.service.recent.snapshot(orderedDisplayIDs: order)
        XCTAssertEqual(s.byIndex, [2: .three]); XCTAssertEqual(s.last, .three)
        // a window that only moves (not resizable) counts as placed
        let fixed = win(100, 100); fixed.isResizable = false
        _ = r.service.place(.parse("3.e.2")!, window: fixed)
        s = r.service.recent.snapshot(orderedDisplayIDs: order)
        XCTAssertEqual(s.byIndex, [2: .three, 3: .e]); XCTAssertEqual(s.last, .e)
        // failures record nothing
        let full = win(100, 100); full.isFullScreen = true
        _ = r.service.place(.parse("1.d.1")!, window: full)
        _ = r.service.place(.parse("1.d.1")!, window: nil)
        _ = r.service.place(.parse("7.d.1")!, window: w)
        _ = r.service.place(.parse("1.d.19")!, window: w)
        XCTAssertEqual(r.service.recent.snapshot(orderedDisplayIDs: order).byIndex, [2: .three, 3: .e])
        XCTAssertEqual(r.service.recent.snapshot(orderedDisplayIDs: order).last, .e)
    }

    // ZP-45 (2026-12-02 user bug): a native full-screen window leaves full screen, then is placed
    func testFullScreenExitsThenPlaces() {
        let r = Rig(); let w = win(100, 100); w.isFullScreen = true
        w.onExitFullScreen = { w.isFullScreen = false; w.frame = Rect(x: 200, y: 200, width: 800, height: 600) }
        XCTAssertEqual(r.service.place(.parse("2.3.12")!, window: w), .exitingFullScreen)
        XCTAssertEqual(w.exitFullScreenCalls, 1)
        XCTAssertTrue(w.setFrameCalls.isEmpty, "nothing moves before full screen has ended")
        r.sched.runAll()
        XCTAssertEqual(w.setFrameCalls.last, r.expected("2.3.12"))
        XCTAssertEqual(r.fb.beeps, 0)
    }

    func testFullScreenWaitsUntilTheWindowLeavesFullScreen() {
        let r = Rig(); let w = win(100, 100); w.isFullScreen = true
        var polls = 0
        r.service.schedule = { _, work in polls += 1; if polls == 4 { w.isFullScreen = false }; r.sched.schedule(0, work) }
        _ = r.service.place(.parse("2.3.1")!, window: w)
        r.sched.runAll()
        XCTAssertGreaterThanOrEqual(polls, 4)
        XCTAssertEqual(w.setFrameCalls.last, r.expected("2.3.1"))
    }

    func testFullScreenCurrentMonitorIsTheOneBeforeLeaving() {
        let r = Rig()
        let ordered = MonitorOrdering.ordered(r.disp.list, order: r.service.configuration.monitorOrder)
        let m3 = ordered[2].frame
        let w = FakeWindow(frame: m3); w.isFullScreen = true
        // leaving full screen drops the window back on monitor 1
        w.onExitFullScreen = { w.isFullScreen = false; w.frame = Rect(x: ordered[0].frame.x + 10, y: ordered[0].frame.y + 40, width: 500, height: 400) }
        _ = r.service.place(.parse("0.3.12")!, window: w)
        r.sched.runAll()
        XCTAssertEqual(w.setFrameCalls.last, r.expected("3.3.12"))
    }

    func testFullScreenThatNeverEndsBeepsWithoutMoving() {
        let r = Rig(); let w = win(100, 100); w.isFullScreen = true
        _ = r.service.place(.parse("2.3.1")!, window: w)
        r.sched.runAll()
        XCTAssertTrue(w.setFrameCalls.isEmpty)
        XCTAssertEqual(r.fb.beeps, 1)
        XCTAssertTrue(r.sched.pending.isEmpty, "polling stops at the limit")
    }

    func testNonResizableMovesOriginOnly() {
        let r = Rig(); let w = win(100, 100, 400, 300); w.isResizable = false
        let t = r.expected("2.3.4")
        XCTAssertEqual(r.service.place(.parse("2.3.4")!, window: w),
                       .movedOnly(Rect(x: t.x, y: t.y, width: 400, height: 300)))
        XCTAssertTrue(w.setFrameCalls.isEmpty)
        XCTAssertEqual(w.setOriginCalls.count, 1)
        XCTAssertEqual(w.setOriginCalls[0].0, t.x); XCTAssertEqual(w.setOriginCalls[0].1, t.y)
    }

    func testOtherWindowsUntouched() {
        let r = Rig(); let w = win(100, 100); let other = win(300, 300)
        r.ax.add(id: 1, w); r.ax.add(id: 2, other)
        _ = r.service.place(.parse("2.3.1")!, window: w)
        XCTAssertFalse(other.touched)
    }

    func testCurrentMonitorFromWindowCenter() {
        let r = Rig(); let w = win(2200, 300)   // center on B
        XCTAssertEqual(r.service.currentMonitorIndex(of: w), 3)
        let expected = r.service.place(.parse("0.1.1")!, window: w)
        let b = FakeDisplays.builtin.visibleFrame
        guard case .placed(let rect) = expected else { return XCTFail("\(expected)") }
        XCTAssertTrue(rect.minX >= b.minX && rect.maxX <= b.maxX && rect.minY >= b.minY && rect.maxY <= b.maxY)
    }

    func testMonitorGoneAtPlacementIsRejected() {
        let r = Rig(); let w = win(100, 100)
        r.disp.list = [FakeDisplays.mid, FakeDisplays.left]
        guard case .failed(let msg) = r.service.place(.parse("3.1.1")!, window: w) else { return XCTFail() }
        XCTAssertTrue(msg.contains("monitor 3"), msg)
        XCTAssertTrue(w.setFrameCalls.isEmpty)
        XCTAssertEqual(r.fb.beeps, 1)
    }

    func testNoWindowBeeps() {
        let r = Rig()
        XCTAssertEqual(r.service.place(.parse("1.1.1")!, window: nil), .noWindow)
        XCTAssertEqual(r.fb.beeps, 1)
    }

    func testFocusDirectionCrossesMonitorAndKeepsCursor() {
        let r = Rig()
        let m = win(800, 300), l = win(-1000, 300)
        r.ax.add(id: 1, m); r.ax.add(id: 2, l); r.ax.focused = m
        XCTAssertTrue(r.service.focus(.west))
        XCTAssertEqual(l.focusCalls, 1); XCTAssertEqual(m.focusCalls, 0)
        XCTAssertTrue(r.ax.cursorMoves.isEmpty)
    }

    func testCursorFollowsFocusWhenEnabled() {
        var c = ZonepadConfiguration.defaults; c.cursorFollowsFocus = true
        let r = Rig(config: c)
        let m = win(800, 300), l = win(-1000, 300)
        r.ax.add(id: 1, m); r.ax.add(id: 2, l); r.ax.focused = m
        XCTAssertTrue(r.service.focus(.west))
        XCTAssertEqual(r.ax.cursorMoves.count, 1)
        XCTAssertEqual(r.ax.cursorMoves[0].0, -800); XCTAssertEqual(r.ax.cursorMoves[0].1, 450)
    }

    func testFocusWithNoCandidateBeeps() {
        let r = Rig(); let m = win(800, 300)
        r.ax.add(id: 1, m); r.ax.focused = m
        XCTAssertFalse(r.service.focus(.east))
        XCTAssertEqual(r.fb.beeps, 1)
    }

    func testFocusMonitorPicksFrontmostOnThatMonitor() {
        let r = Rig()
        let l1 = win(-1000, 300), l2 = win(-1500, 300), m = win(800, 300)
        r.ax.add(id: 1, m); r.ax.add(id: 2, l1); r.ax.add(id: 3, l2)
        XCTAssertTrue(r.service.focusMonitor(.index(1), from: m))
        XCTAssertEqual(l1.focusCalls, 1); XCTAssertEqual(l2.focusCalls, 0)
    }

    func testFocusMonitorWithoutWindowBeeps() {
        let r = Rig(); let m = win(800, 300)
        r.ax.add(id: 1, m)
        XCTAssertFalse(r.service.focusMonitor(.index(3), from: m))
        XCTAssertEqual(r.fb.beeps, 1)
    }

    func testListJSON() throws {
        let r = Rig()
        let mon = try JSONSerialization.jsonObject(with: Data(try r.service.listJSON(.monitors).utf8)) as! [[String: Any]]
        XCTAssertEqual(mon.map { $0["index"] as! Int }, [1, 2, 3])
        XCTAssertEqual(mon.map { $0["id"] as! String }, ["L", "M", "B"])
        let pr = try JSONSerialization.jsonObject(with: Data(try r.service.listJSON(.presets).utf8)) as! [[String: Any]]
        XCTAssertEqual(pr.map { $0["key"] as! String }, ["1", "2", "3", "q", "w", "e", "a", "s", "d"])
        XCTAssertEqual(pr[3]["name"] as? String, "sixths")
        XCTAssertEqual(pr[3]["columns"] as? Int, 3)
    }

    // MARK: - a running window animation is settled before window state is read (§5.10)

    /// Ghost animation running on `w` (frame a → target of 1.3.1); returns the animator and the log.
    func animating(_ r: Rig, _ w: FakeWindow) -> (FakeAnimator, () -> [String]) {
        let ghost = FakeAnimator()
        var log: [String] = []
        ghost.log = { log.append($0) }
        r.ax.onFocusedWindow = { log.append("focusedWindow") }
        r.ax.onVisibleWindows = { log.append("visibleWindows") }
        r.service.mover = AnimationCoordinator(mode: .ghost, motion: FakeMotion().settings, immediate: ImmediateMover(),
                                               ghost: ghost, live: FakeAnimator())
        _ = r.service.place(.parse("1.3.1")!, window: w)
        XCTAssertTrue(ghost.isRunning)
        log.removeAll()
        return (ghost, { log })
    }

    func testPlaceSettlesBeforeReadingTheWindowFrame() {
        let r = Rig(); let w = win(100, 100)
        let (ghost, _) = animating(r, w)
        _ = r.service.place(.parse("1.3.4")!, window: w)  // CLI place (e.g. --app) on the same window
        XCTAssertEqual(ghost.animations.last?.from, r.expected("1.3.1"), "the new move starts from the settled frame")
    }

    func testFocusSettlesFirst() {
        let r = Rig(); let w = win(100, 100); r.ax.focused = w
        let (_, log) = animating(r, w)
        r.service.focus(.east)
        XCTAssertEqual(log().prefix(2), ["finishNow", "focusedWindow"])
    }

    func testFocusMonitorSettlesFirst() {
        let r = Rig(); let w = win(100, 100)
        let (_, log) = animating(r, w)
        r.service.focusMonitor(.index(2), from: w)
        XCTAssertEqual(log().prefix(2), ["finishNow", "visibleWindows"])
    }

    func testListWindowsSettlesFirst() {
        let r = Rig(); let w = win(100, 100)
        let (_, log) = animating(r, w)
        _ = try? r.service.listJSON(.windows)
        XCTAssertEqual(log(), ["finishNow", "visibleWindows"])
    }

    func testImmediateMoverSettleAllIsNoOp() {
        let m: WindowMover = ImmediateMover()
        m.settleAll()
        let w = win(100, 100)
        m.move(w, to: Rect(x: 0, y: 0, width: 10, height: 10), from: w.frame)
        XCTAssertEqual(w.setFrameCalls.count, 1)
    }
}

// MARK: - §16.19 ZP-48 step 0: placement trace (reads only, no correction)

final class PlacementTraceServiceTests: XCTestCase {
    final class Recorder { var lines: [String] = [] }

    func rig(on: Bool) -> (Rig, Recorder) {
        var config = ZonepadConfiguration.defaults
        config.placementTrace = on
        let r = Rig(config: config)
        let rec = Recorder()
        r.service.trace = PlacementTrace(write: { rec.lines.append($0) }, appName: { _ in "App" })
        return (r, rec)
    }
    func events(_ rec: Recorder) -> [String] {
        rec.lines.compactMap { l in l.split(separator: " ").first { $0.hasPrefix("event=") }.map { String($0.dropFirst(6)) } }
    }

    func testTraceSchedulesRereadsWhenOnOnly() {
        let (r, rec) = rig(on: true)
        let w = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300))
        let target = r.expected("2.3.1")
        XCTAssertEqual(r.service.place(.parse("2.3.1")!, window: w), .placed(target))
        XCTAssertEqual(r.sched.pending.map(\.delay), [0.2, 0.5, 1.0], "re-reads after the setFrame")
        // the app reverts the window between the reads: the trace records it and nothing corrects it
        let reverted = Rect(x: 100, y: 100, width: 400, height: 300)
        r.sched.pending.removeFirst().work()
        w.frame = reverted
        r.sched.runAll()
        XCTAssertEqual(w.setFrameCalls, [target], "reads only — no correction in step 0")
        XCTAssertEqual(events(rec), ["start", "setFrame", "reread", "reread", "reread"])
        XCTAssertTrue(rec.lines[0].contains("target=2.3.1"), rec.lines[0])
        XCTAssertTrue(rec.lines[0].contains("fullscreen=no"), rec.lines[0])
        XCTAssertTrue(rec.lines[0].contains("targetFrame="), rec.lines[0])
        XCTAssertTrue(rec.lines[2].contains("after=0.2"), rec.lines[2])
        XCTAssertTrue(rec.lines[2].contains("frame=\(PlacementTrace.text(target))"), rec.lines[2])
        XCTAssertTrue(rec.lines[3].contains("after=0.5") && rec.lines[3].contains("frame=100,100,400x300"), rec.lines[3])
        XCTAssertTrue(rec.lines[4].contains("after=1.0"), rec.lines[4])
        // space changes after the last re-read are not part of any placement
        r.service.spaceDidChange()
        XCTAssertEqual(rec.lines.count, 5)

        let (off, offRec) = rig(on: false)
        _ = off.service.place(.parse("2.3.1")!, window: FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300)))
        XCTAssertTrue(off.sched.pending.isEmpty, "off: nothing scheduled")
        off.service.spaceDidChange()
        XCTAssertTrue(offRec.lines.isEmpty)
    }

    func testTraceFullScreenPollsAndSpaceChange() {
        let (r, rec) = rig(on: true)
        let w = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300)); w.isFullScreen = true
        w.onExitFullScreen = { w.isFullScreen = false; w.frame = Rect(x: 200, y: 200, width: 800, height: 600) }
        _ = r.service.place(.parse("2.3.12")!, window: w)
        r.service.spaceDidChange()
        r.sched.runAll()
        XCTAssertEqual(w.setFrameCalls, [r.expected("2.3.12")])
        XCTAssertEqual(events(rec), ["start", "space-change", "fullscreen-poll", "fullscreen-poll", "fullscreen-poll",
                                     "setFrame", "reread", "reread", "reread"])
        XCTAssertTrue(rec.lines[0].contains("fullscreen=yes"), rec.lines[0])
        XCTAssertTrue(rec.lines[2].contains("fullscreen=no") && rec.lines[2].contains("frame=200,200,800x600"), rec.lines[2])
    }

    /// §17.8: the wildcard empty monitor for a batch ignores every window still in the batch (and their pins).
    func testWildcardExcludesBatchWindows() {
        let r = Rig()
        let ordered = r.service.orderedDisplays()  // left, mid, builtin
        func fill(_ d: DisplayInfo, id: Int, pid: Int32) -> FakeWindow {
            let w = FakeWindow(frame: Rect(x: d.visibleFrame.x + 10, y: d.visibleFrame.y + 10, width: 900, height: 700), pid: pid)
            r.ax.add(id: id, w)
            return w
        }
        let head = fill(ordered[1], id: 1, pid: 100)
        _ = fill(ordered[0], id: 2, pid: 200)
        let pinnedOther = FakeWindow(frame: Rect(x: 0, y: 0, width: 10, height: 10), pid: 300)
        _ = r.service.place(.parse("3.2.1")!, window: pinnedOther)  // a pinned batch window fills builtin's left half
        r.ax.add(id: 3, pinnedOther)
        let snaps = r.ax.visibleWindows()
        XCTAssertEqual(r.service.emptyMonitorIndex(pid: head.pid, frame: head.frame, displays: ordered, currentIndex: 2), 2,
                       "only the head is left out: mid (holding just the head) is the one empty monitor")
        XCTAssertEqual(r.service.emptyMonitorIndex(pid: head.pid, frame: head.frame, displays: ordered, currentIndex: 2,
                                                   excluding: snaps.filter { $0.id != 1 }), 1,
                       "the batch's other windows and their pins are left out too: left first (not the head's monitor)")
        XCTAssertEqual(r.service.emptyMonitorIndex(pid: head.pid, frame: head.frame, displays: ordered, currentIndex: 2,
                                                   excluding: snaps.filter { $0.id == 3 }), 3,
                       "excluding the pinned window frees builtin, left stays occupied by window 2")
    }
}
