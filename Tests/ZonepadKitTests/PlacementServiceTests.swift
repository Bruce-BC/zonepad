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
        let t = r.expected("2.3.w")
        XCTAssertEqual(r.service.place(.parse("2.3.w")!, window: w),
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
        _ = r.service.place(.parse("1.3.w")!, window: w)  // CLI place (e.g. --app) on the same window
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

    /// §25.5 step 5 (ZP-94): a landing that reached its target and is then moved off by another process logs one
    /// WARN ZE306 naming the running window tools; zonepad corrects as before. A window that is still on its way
    /// (an app applying its frame late) is no fight and logs nothing.
    func testForeignMoveAfterLandingLogsZE306() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zp-ze306-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = AppLog(directory: dir, build: "b")
        let r = Rig()
        r.service.log = log
        r.service.appName = { _ in "Notes" }
        r.service.foreignWindowTools = { ["Rectangle", "yabai"] }
        r.service.mouseButtonDown = { false }
        let w = win(100, 100)
        _ = r.service.place(.parse("2.3.1")!, window: w)
        let target = w.frame!
        // after the first read (0.15 s) found it in place, another tool moves it — twice
        r.sched.schedule(0.3) { w.frame = Rect(x: target.x + 40, y: target.y, width: target.width, height: target.height) }
        r.sched.schedule(0.6) { w.frame = Rect(x: target.x + 80, y: target.y, width: target.width, height: target.height) }
        r.sched.runAll()
        let text = (try? String(contentsOf: log.url, encoding: .utf8)) ?? ""
        let fights = text.split(separator: "\n").filter { $0.contains(" WARN ZE306 ") }
        XCTAssertEqual(fights.count, 1, text)
        XCTAssertTrue(fights[0].contains("app=Notes") && fights[0].contains("tools=Rectangle,yabai"), String(fights[0]))
        XCTAssertTrue(fights[0].contains("target=") && fights[0].contains("actual="), String(fights[0]))
        XCTAssertEqual(w.frame, target, "corrected back as before")
        XCTAssertEqual(ErrorCode.ze306.summary, "window moved by another tool after it landed")

        // late but never off after reaching: no ZE306
        let late = win(300, 300); late.applyDelay = 0.3; late.scheduler = r.sched
        r.service.foreignWindowTools = { [] }
        _ = r.service.place(.parse("2.3.2")!, window: late)
        r.sched.runAll()
        let after = (try? String(contentsOf: log.url, encoding: .utf8)) ?? ""
        XCTAssertEqual(after.components(separatedBy: " WARN ZE306 ").count - 1, 1, after)
    }

    /// Review M7: not another tool — the user dragging (a mouse button down), a frame zonepad asked for earlier coming
    /// back late, a late animation step on the way to the target. None logs ZE306; the corrections run as before.
    func testOwnEchoesAndMouseDragsAreNoFight() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zp-ze306b-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = AppLog(directory: dir, build: "b")
        let r = Rig()
        r.service.log = log
        var mouse = false
        r.service.mouseButtonDown = { mouse }
        func fights() -> Int {
            ((try? String(contentsOf: log.url, encoding: .utf8)) ?? "").components(separatedBy: " WARN ZE306 ").count - 1
        }
        // a drag: off while the button is down
        let w = win(100, 100)
        _ = r.service.place(.parse("2.3.1")!, window: w)
        let first = w.frame!
        r.sched.schedule(0.3) { mouse = true; w.frame = Rect(x: first.x + 50, y: first.y, width: first.width, height: first.height) }
        r.sched.runAll()
        XCTAssertEqual(fights(), 0)
        mouse = false
        // an earlier request applied late: 2.3.1 asked while the app had not applied it yet, re-placed at 2.3.2 at
        // once, then 2.3.1's frame comes back (within `echoWindow` of its request)
        let e = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300), pid: 299)
        let start = e.frame!
        _ = r.service.place(.parse("2.3.1")!, window: e)
        let early = e.frame!
        e.frame = start  // not applied yet
        _ = r.service.place(.parse("2.3.2")!, window: e)
        let second = e.frame!
        r.sched.schedule(0.3) { e.frame = early }
        r.sched.runAll()
        XCTAssertEqual(fights(), 0)
        XCTAssertEqual(e.frame, second, "corrected as before")
        // a late animation step: halfway from where it started to the target, every edge alike
        let v = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300), pid: 300)
        _ = r.service.place(.parse("2.3.1")!, window: v)
        let t = v.frame!
        r.sched.schedule(0.3) {
            v.frame = Rect(x: (100 + t.x) / 2, y: (100 + t.y) / 2, width: (400 + t.width) / 2, height: (300 + t.height) / 2)
        }
        r.sched.runAll()
        XCTAssertEqual(fights(), 0)
        // the same move with one edge off the line is another tool's
        let u = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300), pid: 301)
        _ = r.service.place(.parse("2.3.1")!, window: u)
        r.sched.schedule(0.3) { u.frame = Rect(x: (100 + t.x) / 2, y: t.y, width: t.width, height: t.height) }
        r.sched.runAll()
        XCTAssertEqual(fights(), 1)
    }

    /// Task 12 fix round 2 N1 (re-review r2 probes): what a tiler does is a fight, never zonepad's own echo.
    func testTilerPullingBackIsAFight() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zp-ze306c-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = AppLog(directory: dir, build: "b")
        let r = Rig()
        r.service.log = log
        r.service.mouseButtonDown = { false }
        func text() -> String { (try? String(contentsOf: log.url, encoding: .utf8)) ?? "" }
        func count(_ code: String) -> Int { text().components(separatedBy: " WARN \(code) ").count - 1 }
        // 1. back to where the placement started, after each correction (no mouse down)
        let w = win(100, 100)
        let start = w.frame!
        _ = r.service.place(.parse("2.3.1")!, window: w)
        for at in [0.3, 0.6, 1.0] { r.sched.schedule(at) { w.frame = start } }
        r.sched.runAll()
        XCTAssertEqual(count("ZE306"), 1, text())
        XCTAssertTrue(text().contains("tools=- cause=unknown"), text())
        // 2. into the zone another window of the same app was just placed in (a tiler's swap)
        let a = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300), pid: 42)
        let b = FakeWindow(frame: Rect(x: 600, y: 100, width: 400, height: 300), pid: 42)
        _ = r.service.place(.parse("2.3.2")!, window: a)
        let aZone = a.frame!
        _ = r.service.place(.parse("2.3.1")!, window: b)
        r.sched.schedule(0.3) { b.frame = aZone }
        r.sched.runAll()
        XCTAssertEqual(count("ZE306"), 2, text())
        // 3. an echo comes back once more after its correction: a fight
        let c = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300), pid: 43)
        _ = r.service.place(.parse("2.3.1")!, window: c)
        let early = c.frame!
        c.frame = Rect(x: 100, y: 100, width: 400, height: 300)
        _ = r.service.place(.parse("2.3.2")!, window: c)
        r.sched.schedule(0.3) { c.frame = early }
        r.sched.schedule(0.6) { c.frame = early }
        r.sched.runAll()
        XCTAssertEqual(count("ZE306"), 3, text())
        // our own animation step stays no fight (see testOwnEchoesAndMouseDragsAreNoFight) — and an app that quit
        // leaves no echo candidates behind
        r.service.appTerminated(pid: 43)
    }

    /// Fix round 2 N1: a request stops being an echo candidate after `echoWindow`.
    func testOldRequestIsNoEcho() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zp-ze306d-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = AppLog(directory: dir, build: "b")
        let r = Rig()
        r.service.log = log
        r.service.mouseButtonDown = { false }
        let w = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300), pid: 50)
        _ = r.service.place(.parse("2.3.1")!, window: w)
        r.sched.runAll()  // 0.8 s
        let old = w.frame!
        w.frame = Rect(x: 100, y: 100, width: 400, height: 300)  // the user moved it away meanwhile
        r.sched.schedule(0.5) { _ = r.service.place(.parse("2.3.2")!, window: w) }  // at 1.3 s
        r.sched.schedule(0.5 + 0.3) { w.frame = old }  // 1.6 s: 2.3.1 was asked 1.6 s ago
        r.sched.runAll()
        let text = (try? String(contentsOf: log.url, encoding: .utf8)) ?? ""
        XCTAssertEqual(text.components(separatedBy: " WARN ZE306 ").count - 1, 1, text)
    }

}

// MARK: - §16.19 ZP-48 step 0 / §16.21 ZP-58: placement trace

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

    /// §16.21: the trace logs the landing — the order, the frame after each AX request, the verify reads, the end.
    /// The verify reads (0.15 / 0.4 / 0.8 s) replace step 0's trace-only re-reads and run with the trace off too.
    func testTraceLogsLandingStepsAndVerifyReads() {
        let (r, rec) = rig(on: true)
        let w = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300))
        let target = r.expected("2.3.1")
        XCTAssertEqual(r.service.place(.parse("2.3.1")!, window: w), .placed(target))
        XCTAssertEqual(r.sched.pending.map(\.delay), [0.15], "the first verify read")
        // the app reverts the window after the first read: the second read sees it and corrects once
        r.sched.pending.removeFirst().work()
        w.frame = Rect(x: 100, y: 100, width: 400, height: 300)
        r.sched.runAll()
        XCTAssertEqual(w.setFrameCalls, [target, target], "one correction")
        XCTAssertEqual(w.frame, target)
        XCTAssertEqual(events(rec), ["start", "setFrame", "step", "step", "step", "reread", "reread",
                                     "correct", "step", "step", "step", "reread", "settled"])
        XCTAssertTrue(rec.lines[0].contains("target=2.3.1"), rec.lines[0])
        XCTAssertTrue(rec.lines[0].contains("fullscreen=no"), rec.lines[0])
        XCTAssertTrue(rec.lines[0].contains("targetFrame="), rec.lines[0])
        XCTAssertTrue(rec.lines[0].contains("enhancedUI=n/a"), rec.lines[0])
        XCTAssertTrue(rec.lines[1].contains("order=size-position-size"), rec.lines[1])
        XCTAssertTrue(rec.lines[2].contains("request=1:size") && rec.lines[2].contains("frame=100,100,\(Int(target.width))x\(Int(target.height))"),
                      rec.lines[2])
        XCTAssertTrue(rec.lines[5].contains("after=0.15") && rec.lines[5].contains("off=no") && rec.lines[5].contains("moving=no"),
                      rec.lines[5])
        XCTAssertTrue(rec.lines[6].contains("after=0.40") && rec.lines[6].contains("off=yes")
                      && rec.lines[6].contains("frame=100,100,400x300"), rec.lines[6])
        XCTAssertTrue(rec.lines[11].contains("after=0.80"), rec.lines[11])
        XCTAssertTrue(rec.lines[12].contains("corrections=1"), rec.lines[12])
        // space changes after the landing ended are not part of any placement
        r.service.spaceDidChange()
        XCTAssertEqual(rec.lines.count, 13)

        let (off, offRec) = rig(on: false)
        let ow = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300))
        _ = off.service.place(.parse("2.3.1")!, window: ow)
        XCTAssertEqual(off.sched.pending.map(\.delay), [0.15], "off: the verify reads still run")
        off.sched.runAll()
        XCTAssertEqual(ow.setFrameCalls.count, 1)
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
                                     "setFrame", "step", "step", "step", "reread", "reread", "reread", "settled"])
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

// MARK: - §16.21 ZP-58: Chromium placement — enhanced-UI bypass, order, verify and correct

final class LandingTests: XCTestCase {
    func win(_ x: Double = 100, _ y: Double = 100) -> FakeWindow { FakeWindow(frame: Rect(x: x, y: y, width: 400, height: 300)) }
    final class Recorder { var lines: [String] = [] }
    func traced(_ r: Rig) -> Recorder {
        r.service.configuration.placementTrace = true
        let rec = Recorder()
        r.service.trace = PlacementTrace(write: { rec.lines.append($0) }, appName: { _ in "Brave Browser" })
        return rec
    }
    func events(_ rec: Recorder) -> [String] {
        rec.lines.compactMap { l in l.split(separator: " ").first { $0.hasPrefix("event=") }.map { String($0.dropFirst(6)) } }
    }

    /// Brave `1.3.1`: the size request is dropped, the position applied → the verify read corrects it.
    func testIgnoredSizeCorrected() {
        let r = Rig(); let w = win(); w.ignoreSizeCalls = 1
        let t = r.expected("1.3.1")
        XCTAssertEqual(r.service.place(.parse("1.3.1")!, window: w), .placed(t))
        XCTAssertEqual(w.frame, Rect(x: t.x, y: t.y, width: 400, height: 300), "size ignored, position applied")
        r.sched.runAll()
        XCTAssertEqual(w.frame, t)
        XCTAssertEqual(w.setFrameCalls, [t, t], "one correction")
        XCTAssertEqual(r.fb.beeps, 0)
        XCTAssertTrue(r.sched.pending.isEmpty)
    }

    /// Brave `1.3.2`: the size applied, the position dropped → corrected.
    func testIgnoredPositionCorrected() {
        let r = Rig(); let w = win(); w.ignorePositionCalls = 1
        let t = r.expected("1.3.2")
        _ = r.service.place(.parse("1.3.2")!, window: w)
        XCTAssertEqual(w.frame, Rect(x: 100, y: 100, width: t.width, height: t.height), "position ignored, size applied")
        r.sched.runAll()
        XCTAssertEqual(w.frame, t)
        XCTAssertEqual(w.setFrameCalls.count, 2)
        XCTAssertEqual(r.fb.beeps, 0)
    }

    /// C1: size and position take effect 0.3 s after the requests → the window ends on the target.
    func testDelayedApplyCorrected() {
        let r = Rig(); let w = win(); w.applyDelay = 0.3; w.scheduler = r.sched
        let t = r.expected("1.3.1")
        _ = r.service.place(.parse("1.3.1")!, window: w)
        XCTAssertEqual(w.frame, Rect(x: 100, y: 100, width: 400, height: 300), "nothing applied yet")
        r.sched.runAll()
        XCTAssertEqual(w.frame, t)
        XCTAssertEqual(w.setFrameCalls.count, 2, "re-applied once at 0.15 s; on target at 0.4 and 0.8 s")
        XCTAssertTrue(r.sched.pending.isEmpty)
    }

    /// C2: enhanced UI on → off while the frame is applied and verified → back on at the end; never touched
    /// when off or absent; windows of one app placed together share one bypass.
    func testEnhancedUIToggledAndRestored() {
        let r = Rig(); let w = win(); w.app = FakeAppState(enhancedUI: true)
        var duringSetFrame: [Bool?] = []
        w.onSetFrame = { [unowned w] _ in duringSetFrame.append(w.app.enhancedUI) }
        w.ignoreSizeCalls = 1
        _ = r.service.place(.parse("1.3.1")!, window: w)
        XCTAssertEqual(w.app.enhancedUI, false, "still off while the verify reads run")
        r.sched.runAll()
        XCTAssertEqual(duringSetFrame, [false, false], "off for the first application and the correction")
        XCTAssertEqual(w.app.enhancedUISets, [false, true])
        XCTAssertEqual(w.app.enhancedUI, true)

        for value in [false, nil] as [Bool?] {
            let r2 = Rig(); let w2 = win(); w2.app = FakeAppState(enhancedUI: value)
            _ = r2.service.place(.parse("1.3.1")!, window: w2)
            r2.sched.runAll()
            XCTAssertEqual(w2.app.enhancedUISets, [], "\(String(describing: value)): never changed")
            XCTAssertEqual(w2.app.enhancedUI, value)
        }

        // two windows of one app (a batch): one bypass, restored after the last landing ends
        let r3 = Rig(); let shared = FakeAppState(enhancedUI: true)
        let a = win(), b = win(150, 150); a.app = shared; b.app = shared
        _ = r3.service.place(.parse("1.3.1")!, window: a)
        _ = r3.service.place(.parse("3.3.1")!, window: b)
        r3.sched.runAll()
        XCTAssertEqual(shared.enhancedUISets, [false, true])
        XCTAssertEqual(a.frame, r3.expected("1.3.1")); XCTAssertEqual(b.frame, r3.expected("3.3.1"))
    }

    /// Enhanced UI comes back on however the landing ends: the window closes mid-verify, zonepad quits, a new
    /// placement of the same window takes over, or the corrections give up (see `testGiveUpAfterThreeCorrections`).
    func testEnhancedUIRestoredOnFailure() {
        let r = Rig(); let w = win(); w.app = FakeAppState(enhancedUI: true)
        _ = r.service.place(.parse("1.3.1")!, window: w)
        w.frame = nil  // closed before the first verify read
        r.sched.runAll()
        XCTAssertEqual(w.app.enhancedUISets, [false, true])
        XCTAssertEqual(w.setFrameCalls.count, 1, "nothing to correct")

        let q = Rig(); let w2 = win(); w2.app = FakeAppState(enhancedUI: true)
        _ = q.service.place(.parse("1.3.1")!, window: w2)
        q.service.endLandings()
        XCTAssertEqual(w2.app.enhancedUISets, [false, true], "quit: restored at once")
        q.sched.runAll()
        XCTAssertEqual(w2.setFrameCalls.count, 1, "no correction after the landing stopped")

        let s = Rig(); let w3 = win(); w3.app = FakeAppState(enhancedUI: true)
        _ = s.service.place(.parse("1.3.1")!, window: w3)
        _ = s.service.place(.parse("3.3.2")!, window: w3)  // re-placed before the first landing ended
        XCTAssertEqual(w3.app.enhancedUISets, [false], "the bypass carries over to the new landing")
        s.sched.runAll()
        XCTAssertEqual(w3.app.enhancedUISets, [false, true])
        XCTAssertEqual(w3.frame, s.expected("3.3.2"), "the superseded landing never pulls the window back")
    }

    /// C3: to another monitor the position goes first (position → size → position) — also when a ghost
    /// animation ends (the coordinator's final frame lands through the same path).
    func testCrossMonitorOrderPositionFirst() {
        let r = Rig(); let w = win()  // on monitor 2
        _ = r.service.place(.parse("1.3.1")!, window: w)
        XCTAssertEqual(w.setFrameOrders, [.positionFirst])
        XCTAssertEqual(w.requests, [.position, .size, .position])

        let g = Rig(); let gw = win(); let ghost = FakeAnimator()
        g.service.mover = AnimationCoordinator(mode: .ghost, motion: FakeMotion().settings, immediate: ImmediateMover(),
                                               ghost: ghost, live: FakeAnimator())
        gw.ignoreSizeCalls = 1
        _ = g.service.place(.parse("3.3.1")!, window: gw)
        XCTAssertTrue(gw.setFrameCalls.isEmpty, "nothing applied while the ghost travels")
        ghost.complete()
        XCTAssertEqual(gw.setFrameOrders, [.positionFirst])
        g.sched.runAll()
        XCTAssertEqual(gw.frame, g.expected("3.3.1"), "the ghost's final frame is verified and corrected too")
        XCTAssertEqual(gw.setFrameOrders, [.positionFirst, .positionFirst])
    }

    /// Within the monitor the window is on: size → position → size (as before).
    func testSameMonitorOrderSizeFirst() {
        let r = Rig(); let w = win()
        _ = r.service.place(.parse("2.3.1")!, window: w)
        _ = r.service.place(.parse("0.3.w")!, window: w)
        XCTAssertEqual(w.setFrameOrders, [.sizeFirst, .sizeFirst])
        XCTAssertEqual(w.requests, [.size, .position, .size, .size, .position, .size])
    }

    /// A window that never takes the size: 3 corrections, then it stays where it is — `gave-up`, no beep,
    /// enhanced UI back on, and the pin holds the frame it ended on (§16.19 fix 4), not the planned one.
    func testGiveUpAfterThreeCorrections() {
        let r = Rig(); let rec = traced(r)
        let w = win(); w.app = FakeAppState(enhancedUI: true)
        // each application lands somewhere new but never on the target (a correction always has an effect)
        var applied = 0
        w.onSetFrame = { [unowned w] r in applied += 1; w.frame = Rect(x: r.x, y: r.y, width: 400 + Double(applied) * 20, height: 300) }
        let t = r.expected("1.3.1")
        _ = r.service.place(.parse("1.3.1")!, window: w)
        r.sched.runAll()
        XCTAssertEqual(w.setFrameCalls.count, 1 + PlacementService.maxCorrections)
        XCTAssertEqual(PlacementService.maxCorrections, 3)
        XCTAssertEqual(events(rec).filter { $0 == "correct" }.count, 3)
        XCTAssertEqual(events(rec).suffix(2), ["enhancedUI", "gave-up"])
        XCTAssertTrue(rec.lines.last!.contains("corrections=3") && rec.lines.last!.contains("reason=max-corrections"),
                      rec.lines.last!)
        XCTAssertTrue(rec.lines.contains { $0.contains("event=reread") && $0.contains("after=1.20") }, "one read after the last correction")
        XCTAssertEqual(r.fb.beeps, 0)
        XCTAssertTrue(r.sched.pending.isEmpty)
        XCTAssertEqual(w.app.enhancedUISets, [false, true])
        let ended = Rect(x: t.x, y: t.y, width: 480, height: 300)
        XCTAssertEqual(w.frame, ended)
        r.ax.add(id: 1, w)
        XCTAssertEqual(r.service.pinnedFrames(excludingPid: nil, excludingFrame: nil), [ended])
    }

    /// Ghostty: applied at once → one `setFrame`, three reads, no correction, enhanced UI untouched.
    func testImmediateWindowNoCorrection() {
        let r = Rig(); let rec = traced(r); let w = win()
        let t = r.expected("1.3.1")
        _ = r.service.place(.parse("1.3.1")!, window: w)
        r.sched.runAll()
        XCTAssertEqual(w.setFrameCalls, [t])
        XCTAssertEqual(w.frame, t)
        XCTAssertEqual(events(rec).filter { $0 == "reread" }.count, 3)
        XCTAssertEqual(events(rec).last, "settled")
        XCTAssertFalse(events(rec).contains("correct"))
        XCTAssertEqual(w.app.enhancedUISets, [])
        // a window that cannot be resized is judged by its origin: no correction for its own size
        let fixed = win(); fixed.isResizable = false
        _ = r.service.place(.parse("1.3.1")!, window: fixed)
        r.sched.runAll()
        XCTAssertEqual(fixed.setOriginCalls.count, 1)
        XCTAssertTrue(fixed.setFrameCalls.isEmpty)
    }

    // MARK: - fix round 1

    /// A window re-placed while its previous landing still verifies: the old landing ends when the new placement
    /// starts — before a `live` move writes in-between frames — so it never pulls the moving window back to the old
    /// target; the enhanced-UI bypass passes to the new placement and never flips on in between.
    func testLiveMoveSupersedesVerifyingLanding() {
        let r = Rig(); let w = win(); w.app = FakeAppState(enhancedUI: true)
        var now: TimeInterval = 0
        let frames = FakeFrames()
        let live = LiveWindowAnimator(durationMs: 250, clock: { now }, frames: frames, after: { _, _ in })
        r.service.mover = AnimationCoordinator(mode: .live, motion: FakeMotion().settings, immediate: ImmediateMover(),
                                               ghost: FakeAnimator(), live: live)
        let first = r.expected("1.3.1"), second = r.expected("3.3.1")
        _ = r.service.place(.parse("1.3.1")!, window: w)
        r.service.mover.settleAll()  // the first move lands: its verify reads are pending
        XCTAssertEqual(w.frame, first)
        XCTAssertFalse(r.sched.pending.isEmpty)
        _ = r.service.place(.parse("3.3.1")!, window: w)  // re-placed within the first landing's verify window
        XCTAssertTrue(r.service.mover.isMoving)
        now = 0.05; frames.fire()  // `live` writes an in-between frame to the real window
        let mid = w.frame!
        XCTAssertNotEqual(mid, first); XCTAssertNotEqual(mid, second)
        let calls = w.setFrameCalls.count
        r.sched.runAll()  // the first landing's reads come due mid-animation
        XCTAssertEqual(w.setFrameCalls.count, calls, "the old landing does not re-apply its target")
        XCTAssertEqual(w.frame, mid)
        XCTAssertEqual(w.app.enhancedUISets, [false], "the bypass carries over: never back on in between")
        r.service.mover.settleAll()  // the second move lands
        r.sched.runAll()
        XCTAssertEqual(w.frame, second)
        XCTAssertEqual(w.app.enhancedUISets, [false, true])
    }

    /// A correction that changes nothing (cell-snapping terminal, minimum-size window, an app ignoring the size):
    /// the next read sees the same frame → `gave-up reason=no-effect` instead of spending the other corrections.
    func testCorrectionWithoutEffectStops() {
        let r = Rig(); let rec = traced(r)
        let w = win(); w.ignoreSizeCalls = 100; w.app = FakeAppState(enhancedUI: true)
        let t = r.expected("1.3.1")
        _ = r.service.place(.parse("1.3.1")!, window: w)
        r.sched.runAll()
        XCTAssertEqual(w.setFrameCalls.count, 2, "the first application and one correction")
        XCTAssertEqual(events(rec).last, "gave-up")
        XCTAssertTrue(rec.lines.last!.contains("reason=no-effect") && rec.lines.last!.contains("corrections=1"), rec.lines.last!)
        XCTAssertEqual(w.frame, Rect(x: t.x, y: t.y, width: 400, height: 300))
        XCTAssertEqual(w.app.enhancedUISets, [false, true])
        XCTAssertEqual(r.fb.beeps, 0)
        XCTAssertTrue(r.sched.pending.isEmpty)
    }
}
