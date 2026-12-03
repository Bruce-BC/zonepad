import CoreGraphics
import XCTest
import ZonepadCore
@testable import ZonepadKit

/// Task 10 fix round 3 (re-review 2 I1 · m1 · m2 · m3): a lock is paired with a full-screen window only in the
/// restart scan, only on the display that window covers and only one-to-one; a display-sized window keeps a lock
/// without AX; mirrored displays are not listed. Monitors (left to right): L 1 · M 2 · B 3.
final class WindowModeRound3Tests: XCTestCase {
    var dir: URL!
    var url: URL { dir.appendingPathComponent("locks.json") }

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("zp-round3-\(UUID().uuidString)")
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    /// The zone frame of `address` on the rig's displays (L · M · B).
    func zone(_ address: String) -> Rect { Rig().expected(address) }

    /// A restarted app: `locks` saved before, the windows as given, every monitor locked; the first scan not run yet.
    /// `offScreen` (minimized, another Space) and `unreachable` (no AX window) hold from the start.
    func restart(locks: [LockStore.Lock], windows: [(id: Int, window: FakeWindow)], offScreen: Set<Int> = [],
                 unreachable: Set<Int> = []) -> (Rig, FakeWindowWatcher) {
        let saved = LockStore(url: url)
        for l in locks { saved.lock(pid: l.pid, frame: l.frame, display: l.display, visible: l.visible) }
        let r = Rig()
        let watcher = FakeWindowWatcher()
        let m = r.service.modes
        m.watcher = watcher
        m.isRunning = { _ in true }
        m.mouseButtonDown = { [unowned m] in m.drag.isMouseDown }
        let s = r.sched
        m.now = { Int(s.now * 1000) }
        r.ax.liveFrames = true
        for (id, w) in windows { r.ax.add(id: id, w) }
        r.ax.offScreen = offScreen
        r.ax.unreachable = unreachable
        m.locks = LockStore(url: url)
        m.setMode(.locked, monitor: nil)
        return (r, watcher)
    }

    func lock(_ pid: Int32, _ frame: Rect, on d: DisplayInfo = FakeDisplays.mid) -> LockStore.Lock {
        LockStore.Lock(pid: pid, frame: frame, display: d.id, visible: d.visibleFrame)
    }

    func fullScreen(_ pid: Int32, on d: DisplayInfo = FakeDisplays.mid) -> FakeWindow {
        let w = FakeWindow(frame: d.frame, pid: pid)
        w.isFullScreen = true
        return w
    }

    // MARK: - I1 the reviewer's probe

    /// App 42: window B locked and minimized, window C (never placed) in full screen. C must stay free.
    func testAFullScreenWindowNeverPlacedIsNotPairedWithAnotherWindowsLock() {
        let z1 = zone("2.3.1")
        let b = FakeWindow(frame: z1, pid: 42)
        let c = fullScreen(42)
        let (r, watcher) = restart(locks: [lock(42, z1)], windows: [(1, b), (2, c)], offScreen: [1])  // B minimized
        let modes = r.service.modes
        modes.start()
        r.sched.runAll()
        XCTAssertEqual(modes.locks.locks.map(\.frame), [z1], "B's lock stays (B still exists, minimized)")
        XCTAssertFalse(watcher.watched.contains { $0.window.isSameWindow(as: c) }, "C is not watched as B")
        // C leaves full screen to its own place; Space changes and permission refreshes come and go
        let own = Rect(x: 300, y: 300, width: 600, height: 450)
        c.isFullScreen = false
        c.frame = own
        modes.spaceChanged()
        modes.permissionChanged()
        modes.apply()
        r.sched.runAll()
        XCTAssertEqual(c.frame, own, "§23.1: a window zonepad never placed is free")
        XCTAssertFalse(watcher.watched.contains { $0.window.isSameWindow(as: c) })
    }

    func testOrdinarySyncNeverPairsAFullScreenWindow() {
        let z1 = zone("2.3.1")
        let c = fullScreen(42)
        let (r, watcher) = restart(locks: [], windows: [(2, c)])
        let modes = r.service.modes
        modes.start()
        r.sched.runAll()  // the restart scan is over
        // a lock appears later with no window at its frame (e.g. its window is on another Space now)
        modes.locks.lock(pid: 42, frame: z1, display: "M", visible: FakeDisplays.mid.visibleFrame)
        modes.spaceChanged()
        modes.permissionChanged()
        r.sched.runAll()
        XCTAssertTrue(watcher.watched.isEmpty, "full-screen pairing happens only in the restart scan")
    }

    func testPairingNeedsOneLockAndOneFullScreenWindowOnThatDisplay() {
        let z1 = zone("2.3.1"), z2 = zone("2.3.2")
        let c = fullScreen(42)
        // two locks of app 42 on M with no window at their frames, one full-screen window on M: ambiguous
        let (r, watcher) = restart(locks: [lock(42, z1), lock(42, z2)], windows: [(2, c)])
        let modes = r.service.modes
        modes.start()
        r.sched.runAll()
        XCTAssertEqual(modes.locks.locks.map(\.frame), [z1, z2], "kept: one of them may be the full-screen window")
        XCTAssertTrue(watcher.watched.isEmpty, "but neither is paired (not one-to-one)")
    }

    func testOneToOnePairingOnTheCoveredDisplayIsWatched() {
        let z1 = zone("2.3.1")
        let c = fullScreen(42)
        let (r, watcher) = restart(locks: [lock(42, z1)], windows: [(2, c)])
        let modes = r.service.modes
        modes.start()
        r.sched.runAll()
        XCTAssertEqual(modes.locks.locks.map(\.frame), [z1])
        XCTAssertEqual(watcher.watched.count, 1)
    }

    // MARK: - fix round 4 (re-review 3 r1): an inferred pairing is confirmed by the OS frame

    /// Locked B was closed while zonepad was off; C of the same app (never placed) is in full screen on that monitor.
    /// The restart scan can only guess C = B: when C leaves full screen somewhere else, the guess was wrong — the lock
    /// goes, C stays free (DIRECTIVES §7 ①, §23.1).
    func testAWrongInferredPairingDropsTheLockInsteadOfMovingTheWindow() {
        let z1 = zone("2.3.1")
        let c = fullScreen(42)
        let (r, watcher) = restart(locks: [lock(42, z1)], windows: [(2, c)])
        let modes = r.service.modes
        modes.start()
        r.sched.runAll()
        XCTAssertEqual(watcher.watched.count, 1, "paired by inference")
        let own = Rect(x: 300, y: 300, width: 600, height: 450)
        c.isFullScreen = false
        c.frame = own
        let before = c.setFrameCalls.count
        watcher.change(c)
        r.sched.runAll()
        XCTAssertEqual(c.frame, own, "never dragged into B's lock")
        XCTAssertEqual(c.setFrameCalls.count, before)
        XCTAssertTrue(modes.locks.isEmpty, "the guessed lock goes")
        XCTAssertTrue(modes.watches.isEmpty, "and its watch")
        // and C stays free afterwards
        c.frame = Rect(x: 400, y: 400, width: 600, height: 450)
        watcher.change(c)
        r.sched.runAll()
        XCTAssertEqual(c.frame, Rect(x: 400, y: 400, width: 600, height: 450))
    }

    /// The genuine case: B itself was in full screen and comes back to its lock frame — the lock stays and the watch
    /// becomes a normal one (app moves are reverted from then on).
    func testAGenuineInferredPairingIsConfirmedWhenTheWindowReturnsToItsLock() {
        let z1 = zone("2.3.1")
        let b = fullScreen(42)
        let (r, watcher) = restart(locks: [lock(42, z1)], windows: [(1, b)])
        let modes = r.service.modes
        modes.start()
        r.sched.runAll()
        b.isFullScreen = false
        b.frame = Rect(x: z1.x + 2, y: z1.y + 1, width: z1.width - 2, height: z1.height)  // within the pin tolerance
        watcher.change(b)
        r.sched.runAll()
        XCTAssertEqual(modes.locks.locks.map(\.frame), [z1], "confirmed: the lock stays")
        XCTAssertEqual(modes.watches.count, 1)
        b.frame = Rect(x: 300, y: 300, width: 600, height: 450)  // the app moves it now
        watcher.change(b)
        r.sched.runAll()
        XCTAssertEqual(b.frame, z1, "a normal lock: reverted")
    }

    /// While it stays in full screen nothing is decided (a full-screen frame never confirms or rejects the pairing).
    func testAnInferredPairingWaitsWhileTheWindowStaysInFullScreen() {
        let z1 = zone("2.3.1")
        let c = fullScreen(42)
        let (r, watcher) = restart(locks: [lock(42, z1)], windows: [(2, c)])
        let modes = r.service.modes
        modes.start()
        r.sched.runAll()
        watcher.change(c)  // e.g. the full-screen app resizes its content
        r.sched.runAll()
        XCTAssertEqual(modes.locks.locks.count, 1)
        XCTAssertEqual(modes.watches.count, 1)
    }

    // MARK: - m1 the display decides

    func testALockOnAnotherDisplayIsNotKeptByAFullScreenWindow() {
        let onB = zone("3.3.1")
        let c = fullScreen(42)  // full screen on M
        let (r, watcher) = restart(locks: [lock(42, onB, on: FakeDisplays.builtin)], windows: [(2, c)])
        let modes = r.service.modes
        modes.start()
        r.sched.runAll()
        XCTAssertTrue(modes.locks.isEmpty, "closed while zonepad was off: a full-screen window elsewhere does not keep it")
        XCTAssertTrue(watcher.watched.isEmpty)
    }

    // MARK: - m2 kept without AX

    func testADisplaySizedWindowOnAnotherSpaceKeepsTheLockWithoutAX() {
        let z1 = zone("2.3.1")
        let c = FakeWindow(frame: FakeDisplays.mid.frame, pid: 42)  // AX cannot reach it (its own Space)
        let (r, watcher) = restart(locks: [lock(42, z1)], windows: [(2, c)], offScreen: [2], unreachable: [2])
        let modes = r.service.modes
        modes.start()
        r.sched.runAll()
        XCTAssertEqual(modes.locks.locks.map(\.frame), [z1], "kept on the window list alone")
        XCTAssertTrue(watcher.watched.isEmpty, "no AX window: no watch (it gets one on screen at its lock)")
    }

    // MARK: - m3 mirrored displays

    func testMirroredDisplaysAreNotListed() {
        let ids: [CGDirectDisplayID] = [1, 2, 3]
        let kept = SystemDisplays.unmirrored(ids) { $0 == 3 ? 1 : 0 }  // 3 mirrors 1
        XCTAssertEqual(kept, [1, 2], "a mirror is not a display of its own; the display it mirrors stays")
    }
}
