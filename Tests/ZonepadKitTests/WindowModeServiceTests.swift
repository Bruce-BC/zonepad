import XCTest
import ZonepadCore
@testable import ZonepadKit

/// Records AX watches of locked windows and fires their notifications by hand.
final class FakeWindowWatcher: WindowWatchPort {
    final class Token {}
    var watched: [(window: WindowPort, change: () -> Void, destroyed: () -> Void, token: Token)] = []
    func watch(_ window: WindowPort, onChange: @escaping () -> Void, onDestroyed: @escaping () -> Void) -> AnyObject? {
        let t = Token()
        watched.append((window, onChange, onDestroyed, t))
        return t
    }
    func change(_ w: WindowPort) { watched.last { $0.window.isSameWindow(as: w) }?.change() }
    func destroy(_ w: WindowPort) { watched.last { $0.window.isSameWindow(as: w) }?.destroyed() }
}

/// spec §23 ZP-80–83 through `PlacementService.modes`: the mouse drags (magnet, locked), app-driven changes of locked
/// windows, the fight guard (ZE305), mode switches and the lock lifetime. Monitors (left to right): L 1 · M 2 · B 3.
final class WindowModeServiceTests: XCTestCase {
    var r: Rig!
    var overlay: FakeOverlay!
    var watcher: FakeWindowWatcher!
    var w: FakeWindow!

    override func setUp() {
        r = Rig()
        overlay = FakeOverlay()
        watcher = FakeWindowWatcher()
        r.service.modes.overlay = overlay
        r.service.modes.watcher = watcher
        r.service.modes.isRunning = { _ in true }
        let s = r.sched
        r.service.modes.now = { Int(s.now * 1000) }
        r.ax.liveFrames = true
        w = FakeWindow(frame: Rect(x: 200, y: 200, width: 500, height: 400), pid: 42)
        r.ax.add(id: 1, w)
        r.ax.focused = w
    }

    var modes: WindowModeService { r.service.modes }

    /// Places `w` at `address` (e.g. `2.3.1`) and lets the landing settle.
    func place(_ address: String, _ window: FakeWindow? = nil) {
        _ = r.service.place(ZoneAddress.parse(address)!, window: window ?? w)
        r.sched.runAll()
    }

    func centre(_ f: Rect) -> Point { Point(x: f.midX, y: f.midY) }

    /// A mouse drag of `window`: press at its centre, the window follows to `to` (the window server moves it), release.
    func drag(_ window: FakeWindow, to frame: Rect, cursor: Point, shift: Bool = false, at t: Millis = 0) {
        let start = window.frame!
        modes.drag.handle(.down(Point(x: start.midX, y: start.minY + 10), at: t))
        window.frame = frame
        modes.drag.handle(.dragged(cursor, at: t + 50))
        modes.drag.handle(.dragged(cursor, at: t + 60))
        modes.drag.handle(.up(cursor, shift: shift, at: t + 100))
        r.sched.runAll()
    }

    // MARK: - locked (§23.3)

    func testLockedRevertOnMouseUp() {
        modes.setMode(.locked)
        place("2.3.1")
        let z1 = r.expected("2.3.1")
        XCTAssertEqual(modes.locks.locks.map(\.frame), [z1], "a finished placement on a locked monitor is remembered")
        let moved = Rect(x: z1.x + 300, y: z1.y + 200, width: z1.width, height: z1.height)
        modes.drag.handle(.down(Point(x: z1.midX, y: z1.minY + 10), at: 0))
        w.frame = moved
        modes.drag.handle(.dragged(centre(moved), at: 50))
        XCTAssertEqual(overlay.lastScene.map { if case .hud(_, let text, let lock) = $0 { return "\(text) \(lock)" }; return "?" },
                       "Locked true", "「고정됨」 while it is dragged")
        XCTAssertEqual(w.frame, moved, "the window follows the mouse while dragged")
        modes.drag.handle(.up(centre(moved), shift: false, at: 100))
        r.sched.runAll()
        XCTAssertEqual(w.frame, z1, "back to the locked frame on release")
        XCTAssertEqual(overlay.events.last, .hide)
        XCTAssertEqual(modes.locks.locks.map(\.frame), [z1])
    }

    func testLockedRevertsShiftDropToo() {
        modes.setMode(.locked)
        place("2.3.1")
        let z1 = r.expected("2.3.1")
        drag(w, to: Rect(x: 900, y: 600, width: z1.width, height: z1.height), cursor: Point(x: 1100, y: 700), shift: true)
        XCTAssertEqual(w.frame, z1, "shift frees only a magnet drop")
    }

    func testAppDrivenChangeRevertedWithinOneSecond() {
        modes.setMode(.locked)
        place("2.3.1")
        let z1 = r.expected("2.3.1")
        XCTAssertEqual(watcher.watched.count, 1, "a locked window is watched through AX")
        var revertedAt: Double?
        let t0 = r.sched.now
        w.onSetFrame = { [unowned self] _ in if revertedAt == nil { revertedAt = self.r.sched.now } }
        w.frame = Rect(x: 0, y: 25, width: 1200, height: 900)  // the app restores its own frame
        watcher.change(w)
        r.sched.runAll()
        XCTAssertEqual(w.frame, z1)
        XCTAssertLessThanOrEqual((revertedAt ?? 99) - t0, 1.0, "within 1 s (§23.3)")
        XCTAssertEqual(r.fb.beeps, 0)
    }

    func testOwnLandingIsNotAChange() {
        modes.setMode(.locked)
        place("2.3.1")
        let before = w.setFrameCalls.count
        watcher.change(w)  // AX echo of zonepad's own frame
        r.sched.runAll()
        XCTAssertEqual(w.setFrameCalls.count, before, "nothing to revert")
    }

    func testFullScreenIsAllowed() {
        modes.setMode(.locked)
        place("2.3.1")
        let before = w.setFrameCalls.count
        w.isFullScreen = true
        w.frame = FakeDisplays.mid.frame
        watcher.change(w)
        r.sched.runAll()
        XCTAssertEqual(w.setFrameCalls.count, before, "§23.3 허용: full screen")
        XCTAssertEqual(modes.locks.locks.count, 1)
    }

    func testFightReleaseFiveInTenSecondsLogsZE305() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zp-modes-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = AppLog(directory: dir, build: "test")
        r.service.log = log
        r.service.appName = { _ in "Fighter" }
        modes.setMode(.locked)
        place("2.3.1")
        let z1 = r.expected("2.3.1")
        let fight = Rect(x: 10, y: 30, width: 800, height: 600)
        for i in 1...5 {
            w.frame = fight
            watcher.change(w)
            r.sched.runAll()
            XCTAssertEqual(w.frame, z1, "revert \(i)")
        }
        XCTAssertLessThan(r.sched.now, 10, "five reverts inside 10 s")
        w.frame = fight
        watcher.change(w)
        r.sched.runAll()
        XCTAssertEqual(w.frame, fight, "the 6th is not fought: the lock is released")
        XCTAssertTrue(modes.locks.isEmpty)
        let text = try String(contentsOf: log.url, encoding: .utf8)
        XCTAssertTrue(text.contains("ZE305"), text)
        XCTAssertTrue(text.contains("app=Fighter"), text)
        XCTAssertFalse(text.contains("t1"), "never a window title")
    }

    func testKeyboardPlacementMovesTheLock() {
        modes.setMode(.locked)
        place("2.3.1")
        place("2.3.w")
        XCTAssertEqual(modes.locks.locks.map(\.frame), [r.expected("2.3.w")], "a new placement replaces the old lock")
    }

    func testSwapUpdatesTheDisplacedWindowsLock() {
        modes.setMode(.locked)
        let other = FakeWindow(frame: Rect(x: 1000, y: 600, width: 400, height: 300), pid: 43)
        r.ax.add(id: 2, other)
        place("2.3.1")
        place("2.3.w", other)
        // `w` swaps into zone w (§16.24): `other` goes to `w`'s previous frame (zone 1) and stays locked there
        r.service.swap(ZoneAddress.parse("2.3.w")!, window: w)
        r.sched.runAll()
        XCTAssertEqual(w.frame, r.expected("2.3.w"))
        XCTAssertEqual(other.frame, r.expected("2.3.1"))
        XCTAssertEqual(Set(modes.locks.locks.map { "\($0.pid) \(PlacementTrace.text($0.frame))" }),
                       ["42 \(PlacementTrace.text(r.expected("2.3.w")))", "43 \(PlacementTrace.text(r.expected("2.3.1")))"])
    }

    func testModeSwitchLocksPlacedWindowsAndNormalForgets() {
        place("2.3.1")
        XCTAssertTrue(modes.locks.isEmpty, "normal: nothing locked")
        modes.setMode(.locked)
        XCTAssertEqual(modes.locks.locks.map(\.frame), [r.expected("2.3.1")], "§23.1: locked from its frame now")
        modes.setMode(.magnet)
        XCTAssertTrue(modes.locks.isEmpty, "leaving locked forgets the locks")
    }

    func testUnlock() {
        modes.setMode(.locked)
        place("2.3.1")
        XCTAssertTrue(modes.unlock(w))
        XCTAssertTrue(modes.locks.isEmpty)
        XCTAssertFalse(modes.unlock(w), "not locked any more")
        drag(w, to: Rect(x: 900, y: 600, width: 500, height: 400), cursor: Point(x: 1100, y: 700))
        XCTAssertEqual(w.frame, Rect(x: 900, y: 600, width: 500, height: 400), "free after unlocking")
    }

    func testWindowClosedAppQuitAndMonitorDetachDropLocks() {
        modes.setMode(.locked)
        place("2.3.1")
        watcher.destroy(w)
        XCTAssertTrue(modes.locks.isEmpty, "window closed")
        place("2.3.2")
        modes.appTerminated(pid: 42)
        XCTAssertTrue(modes.locks.isEmpty, "app quit")
        place("2.3.q")
        XCTAssertEqual(modes.locks.locks.count, 1)
        r.disp.list = [FakeDisplays.builtin, FakeDisplays.left]  // M detached
        modes.displaysChanged()
        XCTAssertTrue(modes.locks.isEmpty, "monitor detached")
    }

    func testLockedWindowHoldsItsZoneWithPinningOff() {
        var c = ZonepadConfiguration.defaults
        c.pinningEnabled = false
        r.service.configuration = c
        modes.setMode(.locked)
        place("2.3.1")
        XCTAssertEqual(r.service.pinnedFrames(excludingPid: nil, excludingFrame: nil), [r.expected("2.3.1")])
        XCTAssertEqual(r.service.pinnedFrames(excludingPid: 42, excludingFrame: r.expected("2.3.1")), [], "its own zone is free")
    }

    // MARK: - magnet (§23.2)

    func testMagnetDropSnapsToZoneUnderCursor() {
        modes.setMode(.magnet)
        place("2.3.1")
        let z1 = r.expected("2.3.1"), zw = r.expected("2.3.w")
        modes.drag.handle(.down(Point(x: z1.midX, y: z1.minY + 10), at: 0))
        let moved = Rect(x: 1200, y: 650, width: z1.width, height: z1.height)
        w.frame = moved
        modes.drag.handle(.dragged(Point(x: 1440, y: 800), at: 50))
        guard case .zones(let d, _, _, let lit, _, _, _, _, _, _)? = overlay.lastScene else {
            return XCTFail("the zone under the cursor is shown while dragging")
        }
        XCTAssertEqual(d.id, "M")
        XCTAssertEqual(lit, [5])  // w (§16.24: slot 5)
        modes.drag.handle(.up(Point(x: 1440, y: 800), shift: false, at: 100))
        r.sched.runAll()
        XCTAssertEqual(w.frame, zw, "dropped in zone w of the base split")
        XCTAssertEqual(overlay.events.last, .hide)
    }

    func testMagnetDropNearBorderMerges() {
        modes.setMode(.magnet)
        place("2.3.1")
        let z1 = r.expected("2.3.1")
        drag(w, to: Rect(x: 700, y: 100, width: z1.width, height: z1.height), cursor: Point(x: 940, y: 200))
        XCTAssertEqual(w.frame, r.expected("2.3.12"), "within 15 % of the border: both zones")
    }

    func testMagnetShiftDropIsFree() {
        modes.setMode(.magnet)
        place("2.3.1")
        let free = Rect(x: 1200, y: 650, width: 500, height: 400)
        drag(w, to: free, cursor: Point(x: 1440, y: 800), shift: true)
        XCTAssertEqual(w.frame, free)
        XCTAssertEqual(modes.mode, .magnet, "the mode stays")
    }

    func testMagnetAcrossMonitorsUsesThatMonitorsSplit() {
        modes.setMode(.magnet)
        let other = FakeWindow(frame: Rect(x: -1800, y: -100, width: 400, height: 300), pid: 43)
        r.ax.add(id: 2, other)
        place("1.2.1", other)  // base split of L: halves
        place("2.3.1")
        let z1 = r.expected("2.3.1")
        drag(w, to: Rect(x: -800, y: 100, width: z1.width, height: z1.height), cursor: Point(x: -500, y: 300))
        XCTAssertEqual(w.frame, r.expected("1.2.2"), "the left monitor's halves, right half")
    }

    func testMagnetNoBaseSplitIsFree() {
        modes.setMode(.magnet)
        place("2.3.1")
        let free = Rect(x: 2000, y: 100, width: 500, height: 400)
        drag(w, to: free, cursor: Point(x: 2200, y: 300))  // B: nothing placed there yet
        XCTAssertEqual(w.frame, free)
    }

    func testMagnetResizeSnapsNearEdges() {
        modes.setMode(.magnet)
        place("2.3.1")
        let z1 = r.expected("2.3.1")
        // the right edge dragged 15 pt short of zone 1's right edge, the bottom 300 pt short (stays)
        let resized = Rect(x: z1.x, y: z1.y, width: z1.width - 15, height: z1.height - 300)
        drag(w, to: resized, cursor: Point(x: resized.maxX, y: resized.maxY))
        XCTAssertEqual(w.frame, Rect(x: z1.x, y: z1.y, width: z1.width, height: z1.height - 300))
    }

    func testUnplacedWindowIsFreeInEveryMode() {
        modes.setMode(.magnet)
        place("2.3.1")
        let stranger = FakeWindow(frame: Rect(x: 1000, y: 600, width: 300, height: 200), pid: 77)
        r.ax.windows.insert((WindowSnapshot(id: 9, pid: 77, app: "S", title: "", frame: stranger.frame!), stranger), at: 0)
        let free = Rect(x: 100, y: 100, width: 300, height: 200)
        drag(stranger, to: free, cursor: Point(x: 250, y: 200))
        XCTAssertEqual(stranger.frame, free)
        XCTAssertTrue(stranger.setFrameCalls.isEmpty)
        XCTAssertTrue(overlay.events.isEmpty, "no preview for a window zonepad did not place")
    }

    func testNormalModeNeverTouchesDrags() {
        place("2.3.1")
        XCTAssertFalse(modes.needsMouse, "§23.4: no mouse while every monitor is normal")
        let free = Rect(x: 1200, y: 650, width: 500, height: 400)
        drag(w, to: free, cursor: Point(x: 1440, y: 800))
        XCTAssertEqual(w.frame, free)
        modes.setMode(.magnet)
        XCTAssertTrue(modes.needsMouse)
    }

    func testCycleShowsHUDAndChangesEveryMonitor() {
        var changes = 0
        modes.onChange = { changes += 1 }
        modes.cycle()
        XCTAssertEqual(modes.mode, .magnet)
        XCTAssertEqual(changes, 1)
        guard case .hud(let d, let text, false)? = overlay.lastScene else { return XCTFail("HUD") }
        XCTAssertEqual(text, "Mode: Magnet")
        XCTAssertEqual(d.id, "M", "where the focused window is")
        r.sched.runAll()
        XCTAssertEqual(overlay.events.last, .hide, "the HUD goes by itself")
    }

    func testNoOverlayWhileASessionOwnsIt() {
        modes.overlayAvailable = { false }
        modes.cycle()
        XCTAssertTrue(overlay.events.isEmpty)
    }

    func testSessionStartedMidDragKeepsItsOverlay() {
        modes.setMode(.magnet)
        place("2.3.1")
        let z1 = r.expected("2.3.1")
        modes.drag.handle(.down(Point(x: z1.midX, y: z1.minY + 10), at: 0))
        w.frame = Rect(x: 1200, y: 650, width: z1.width, height: z1.height)
        modes.drag.handle(.dragged(Point(x: 1440, y: 800), at: 50))
        XCTAssertEqual(overlay.scenes.count, 1, "the drag preview")
        var session = true
        modes.overlayAvailable = { !session }  // the prefix was pressed while the mouse was down
        modes.drag.handle(.up(Point(x: 1440, y: 800), shift: false, at: 100))
        XCTAssertFalse(overlay.events.contains(.hide), "the session's overlay stays")
        session = false
    }

    func testConfigurationMode() {
        var c = ZonepadConfiguration.defaults
        c.windowMode = .locked
        r.service.configuration = c
        modes.configurationChanged()
        XCTAssertEqual(modes.mode, .locked)
        XCTAssertEqual(modes.source, "config")
        place("2.3.1")
        XCTAssertEqual(modes.locks.locks.count, 1)
    }

    /// §23.6 ZP-99: one mode for every monitor — switching it locks (or frees) the placed windows on each monitor.
    func testSwitchingModeAppliesToPlacedWindowsOnEveryMonitor() {
        let left = FakeWindow(frame: Rect(x: -1800, y: -100, width: 400, height: 300), pid: 43)
        let right = FakeWindow(frame: Rect(x: 2000, y: 100, width: 400, height: 300), pid: 44)
        r.ax.add(id: 2, left)
        r.ax.add(id: 3, right)
        place("1.2.1", left)
        place("2.3.1")
        place("3.2.2", right)
        XCTAssertTrue(modes.locks.isEmpty)
        modes.setMode(.locked)
        XCTAssertEqual(Set(modes.locks.locks.map(\.pid)), [42, 43, 44], "every monitor's placed window is locked")
        for (window, address) in [(left, "1.2.1"), (w!, "2.3.1"), (right, "3.2.2")] {
            let z = r.expected(address)
            drag(window, to: Rect(x: z.x + 120, y: z.y + 80, width: z.width, height: z.height),
                 cursor: Point(x: z.midX + 120, y: z.midY + 80))
            XCTAssertEqual(window.frame, z, "\(address): back to its zone on release")
        }
        modes.setMode(.normal)
        XCTAssertTrue(modes.locks.isEmpty, "normal frees every monitor at once")
        XCTAssertFalse(modes.needsMouse)
    }
}
