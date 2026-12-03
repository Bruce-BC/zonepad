import XCTest
import ZonepadCore
@testable import ZonepadKit

/// spec §23.7 ZP-101: a locked window dropped onto macOS's own half tile of another monitor. macOS applies its tile in
/// several frames after the release (0–600 ms); the lock goes back once, after they settle — never against each
/// intermediate frame. Monitors (left to right): L 1 · M 2 · B 3.
final class WindowModeNativeTileTests: XCTestCase {
    var r: Rig!
    var watcher: FakeWindowWatcher!
    var w: FakeWindow!

    override func setUp() {
        r = Rig()
        watcher = FakeWindowWatcher()
        r.service.modes.overlay = FakeOverlay()
        r.service.modes.watcher = watcher
        r.service.modes.isRunning = { _ in true }
        let m = r.service.modes
        m.mouseButtonDown = { [unowned m] in m.drag.isMouseDown }  // the OS's button = the tap's (no lost release)
        let s = r.sched
        r.service.modes.now = { Int(s.now * 1000) }
        r.ax.liveFrames = true
        w = FakeWindow(frame: Rect(x: 200, y: 200, width: 500, height: 400), pid: 42)
        r.ax.add(id: 1, w)
        r.ax.focused = w
    }

    var modes: WindowModeService { r.service.modes }

    /// The left half of `d`'s usable area (macOS's native half tile).
    func leftHalf(_ d: DisplayInfo) -> Rect {
        let v = d.visibleFrame
        return Rect(x: v.x, y: v.y, width: v.width / 2, height: v.height)
    }

    /// macOS's tile after the release: the window jumps onto the monitor, then grows into the half in steps (the window
    /// server's animation), each step an AX moved / resized notification. Delays in seconds after the release.
    func tileFrames(from start: Rect, to t: Rect) -> [(delay: Double, frame: Rect)] {
        [
            (0.05, Rect(x: t.x + 40, y: t.y + 30, width: start.width, height: start.height)),  // onto the monitor
            (0.15, Rect(x: t.x + 20, y: t.y + 10, width: (start.width + t.width) / 2, height: (start.height + t.height) / 2)),
            (0.30, Rect(x: t.x + 5, y: t.y + 2, width: t.width - 10, height: t.height - 4)),
            (0.45, Rect(x: t.x, y: t.y, width: t.width - 2, height: t.height)),
            (0.60, t),  // settled
        ]
    }

    /// `frames` applied by "the OS" (scheduled from now): each sets the window's frame and fires its AX notification.
    func schedule(_ frames: [(delay: Double, frame: Rect)]) {
        for (delay, frame) in frames {
            r.sched.schedule(delay) { [unowned self] in
                self.w.frame = frame
                self.watcher.change(self.w)
            }
        }
    }

    /// Places `w` at 2.3.1 in `mode` and lets it settle; returns the zone frame.
    @discardableResult
    func placed(_ mode: WindowMode) -> Rect {
        modes.setMode(mode)
        _ = r.service.place(ZoneAddress.parse("2.3.1")!, window: w)
        r.sched.runAll()
        return r.expected("2.3.1")
    }

    /// From now on: every AX frame request zonepad makes, in ms after now (the report's timeline).
    func startTimeline() {
        setFramesBefore = w.setFrameCalls.count
        requests = []
        let t0 = r.sched.now
        w.onSetFrame = { [unowned self] f in self.requests.append((Int(((self.r.sched.now - t0) * 1000).rounded()), f)) }
    }
    var setFramesBefore = 0
    var requests: [(ms: Int, frame: Rect)] = []
    /// AX frame requests since `startTimeline` that send the window to `frame` — each is one jump the user sees.
    func requests(to frame: Rect) -> [Int] { requests.filter { $0.frame == frame }.map(\.ms) }

    /// Presses `w` by its title bar and drags it to `cursor` (the window follows); the release is up to the caller.
    func press(to cursor: Point) {
        let f = w.frame!
        modes.drag.handle(.down(Point(x: f.midX, y: f.minY + 10), at: 0))
        w.frame = Rect(x: cursor.x - f.width / 2, y: cursor.y, width: f.width, height: f.height)
        watcher.change(w)  // the drag's own moves (mouse down: the user's)
        modes.drag.handle(.dragged(cursor, at: 50))
        modes.drag.handle(.dragged(cursor, at: 60))
    }

    func release(at cursor: Point) { modes.drag.handle(.up(cursor, shift: false, at: 100)) }

    // MARK: - locked (§23.7)

    /// Step 1 evidence: on `94cc69f`…`959ed21` this sequence gave 5 restore requests (0 · 150 · 300 · 450 · 600 ms).
    func testNativeTileSequenceRestoresOnceAfterItSettles() {
        let z1 = placed(.locked)
        let cursor = Point(x: leftHalf(FakeDisplays.builtin).midX, y: FakeDisplays.builtin.frame.y + 2)
        press(to: cursor)
        startTimeline()
        release(at: cursor)
        schedule(tileFrames(from: z1, to: leftHalf(FakeDisplays.builtin)))
        r.sched.runAll()
        let back = requests(to: z1)
        print("ZP-101 replay: restore requests after the release = \(back.count) at ms \(back)")
        XCTAssertEqual(back.count, 1, "one restore, none against macOS's intermediate frames")
        XCTAssertGreaterThanOrEqual(back.first ?? 0, 600, "after the last tile frame")
        XCTAssertEqual(w.frame, z1, "back at the lock")
        XCTAssertEqual(modes.locks.locks.map(\.frame), [z1], "the lock frame is kept")
    }

    func testNoRestoreWhileTheMouseIsDown() {
        let z1 = placed(.locked)
        let cursor = Point(x: 1500, y: 400)
        press(to: cursor)
        startTimeline()
        // the user keeps dragging for 2 s (longer than the 1.5 s cap): the window server moves it every 100 ms
        schedule((1...20).map { i in (Double(i) / 10, Rect(x: 900 + Double(i) * 10, y: 300, width: z1.width, height: z1.height)) })
        r.sched.runAll()
        XCTAssertEqual(requests(to: z1), [], "never while the button is down")
        startTimeline()
        release(at: cursor)
        r.sched.runAll()
        XCTAssertEqual(requests(to: z1).count, 1, "once after the release")
        XCTAssertEqual(w.frame, z1)
    }

    /// An app that animates its window (no mouse): one burst, one restore, one count against the ZE305 budget — five
    /// such bursts are fought, the sixth releases the lock.
    func testAnAppBurstRestoresOnceAndCountsOnce() {
        let z1 = placed(.locked)
        for burst in 1...5 {
            startTimeline()
            schedule((0..<5).map { i in (0.1 * Double(i), Rect(x: 10 + Double(i) * 30, y: 30, width: 800, height: 600)) })
            r.sched.runAll()
            XCTAssertEqual(requests(to: z1).count, 1, "burst \(burst): one restore for five notifications")
            XCTAssertEqual(w.frame, z1)
        }
        XCTAssertLessThan(r.sched.now, 10, "inside the 10 s budget window")
        schedule([(0.1, Rect(x: 10, y: 30, width: 800, height: 600))])
        r.sched.runAll()
        XCTAssertTrue(modes.locks.isEmpty, "the 6th burst is not fought: 5 bursts = 5 counts, not 25")
    }

    func testALongBurstEndsAtTheCap() {
        let z1 = placed(.locked)
        startTimeline()
        schedule((0...10).map { i in (0.2 * Double(i), Rect(x: 10 + Double(i) * 10, y: 30, width: 800, height: 600)) })
        r.sched.runAll()
        XCTAssertEqual(requests.first?.ms, 1500, "1.5 s after the burst began, though it was not quiet")
        XCTAssertEqual(requests.filter { $0.ms < 1500 }.count, 0, "nothing before the cap")
        // frames while that restore lands are its verification's (§16.21 corrections), no second burst on top
        XCTAssertEqual(w.frame, z1)
    }

    /// The restore's own AX notifications are its echo: they open no burst (trace: `event=echo`, no second burst-end).
    func testTheRestoresOwnEchoOpensNoBurst() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zp-tile-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = AppLog(directory: dir, build: "test")
        log.level = .debug
        r.service.log = log
        let z1 = placed(.locked)
        startTimeline()
        let base = w.onSetFrame
        w.onSetFrame = { [unowned self] f in base?(f); self.watcher.change(self.w) }  // AX echoes zonepad's own request
        schedule(tileFrames(from: z1, to: leftHalf(FakeDisplays.builtin)))
        r.sched.runAll()
        XCTAssertEqual(requests(to: z1).count, 1)
        let text = (try? String(contentsOf: log.url, encoding: .utf8)) ?? ""
        let lock = text.split(separator: "\n").filter { $0.contains("trace=lock") }
        XCTAssertEqual(lock.filter { $0.contains("event=burst-end") }.count, 1, lock.joined(separator: "\n"))
        XCTAssertTrue(lock.contains { $0.contains("event=echo") }, lock.joined(separator: "\n"))
        XCTAssertEqual(lock.filter { $0.contains("event=restore") }.count, 1)
        XCTAssertFalse(text.contains("t1"), "never a window title")
    }

    /// An app that undoes every request while the restore lands: the restore gives up off its lock, a new burst
    /// decides again — one restore per burst, and the ZE305 budget (5 bursts) releases the lock instead of fighting on.
    func testARestoreUndoneWhileItLandsIsANewBurst() {
        let log = debugLog()
        let z1 = placed(.locked)
        let off = Rect(x: 10, y: 30, width: 800, height: 600)
        w.onSetFrame = { [unowned self] _ in
            self.r.sched.schedule(0.01) { self.w.frame = off; self.watcher.change(self.w) }
        }
        w.frame = off
        watcher.change(w)
        r.sched.runAll()
        XCTAssertTrue(modes.locks.isEmpty, "released after the budget")
        let lines = lockTrace(log)
        XCTAssertEqual(lines.filter { $0.contains("event=restore") }.count, RevertBudget.maxReverts, lines.joined(separator: "\n"))
        XCTAssertNotEqual(w.frame, z1)
    }

    /// A window that refuses the frame (never moves): the restore gives up once; no new burst, the lock stays.
    func testARefusedRestoreIsNotFoughtAgain() {
        let log = debugLog()
        placed(.locked)
        w.frame = Rect(x: 10, y: 30, width: 800, height: 600)
        watcher.change(w)
        w.ignorePositionCalls = 100; w.ignoreSizeCalls = 100
        r.sched.runAll()
        let lines = lockTrace(log)
        XCTAssertEqual(lines.filter { $0.contains("event=restore") }.count, 1, lines.joined(separator: "\n"))
        XCTAssertEqual(modes.locks.locks.count, 1, "the lock stays")
    }

    func debugLog() -> AppLog {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zp-tile-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let log = AppLog(directory: dir, build: "test")
        log.level = .debug
        r.service.log = log
        return log
    }

    func lockTrace(_ log: AppLog) -> [String] {
        ((try? String(contentsOf: log.url, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
            .filter { $0.contains("trace=lock") }
    }

    /// A monitor change settling holds the check (§23.3): the restore waits for the hold's end, once.
    func testTheReconfigurationHoldComesFirst() {
        let z1 = placed(.locked)
        startTimeline()
        modes.displaysWillChange()
        schedule(tileFrames(from: z1, to: leftHalf(FakeDisplays.builtin)))
        r.sched.runAll()
        let back = requests(to: z1)
        XCTAssertEqual(back.count, 1)
        XCTAssertGreaterThanOrEqual(back.first ?? 0, 1000, "not before the hold ends")
    }

    // MARK: - magnet (§23.7: the same burst rule, one snap)

    func testMagnetSnapsOnceAfterTheTileSettles() {
        placed(.magnet)
        let zw = r.expected("2.3.w")
        let cursor = Point(x: 1440, y: 800)  // over zone w of monitor 2
        press(to: cursor)
        startTimeline()
        release(at: cursor)
        let right = Rect(x: FakeDisplays.mid.visibleFrame.midX, y: FakeDisplays.mid.visibleFrame.y,
                         width: FakeDisplays.mid.visibleFrame.width / 2, height: FakeDisplays.mid.visibleFrame.height)
        schedule(tileFrames(from: w.frame!, to: right))
        r.sched.runAll()
        let snaps = requests(to: zw)
        XCTAssertEqual(snaps.count, 1, "one snap: \(requests.map(\.ms))")
        XCTAssertGreaterThanOrEqual(snaps.first ?? 0, 600, "after the tile's last frame")
        XCTAssertEqual(w.frame, zw)
    }

    func testMagnetDropWithoutATileStillSnaps() {
        placed(.magnet)
        let zw = r.expected("2.3.w")
        let cursor = Point(x: 1440, y: 800)
        press(to: cursor)
        release(at: cursor)
        r.sched.runAll()
        XCTAssertEqual(w.frame, zw)
    }

    func testAMagnetDropWaitingIsCancelledByANewPress() {
        placed(.magnet)
        let cursor = Point(x: 1440, y: 800)
        press(to: cursor)
        startTimeline()
        release(at: cursor)
        modes.drag.handle(.down(Point(x: 10, y: 10), at: 150))  // pressed again (elsewhere) before it settled
        r.sched.runAll()
        XCTAssertEqual(requests.count, 0, "no drop: the user has the mouse again")
    }
}
