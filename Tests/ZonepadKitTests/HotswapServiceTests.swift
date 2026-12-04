import XCTest
import ZonepadCore
@testable import ZonepadKit

/// spec §30 ZP-108 on the effect side: `PlacementService.hotswap` and the chord through `SessionController`.
/// Monitors (left to right): L 1 · M 2 · B 3 (L and M are the same size, B is smaller).
final class HotswapServiceTests: XCTestCase {
    var ordered: [DisplayInfo] { [FakeDisplays.left, FakeDisplays.mid, FakeDisplays.builtin] }

    /// A live coordinator whose animators are fakes (the first is the mode's own, the others one per window).
    func groupMover(_ r: Rig) -> (primary: FakeAnimator, extras: () -> [FakeAnimator]) {
        let primary = FakeAnimator()
        var built: [FakeAnimator] = []
        r.service.mover = AnimationCoordinator(mode: .live, motion: FakeMotion().settings, immediate: ImmediateMover(),
                                               ghost: FakeAnimator(), live: primary,
                                               makeAnimator: { _ in let a = FakeAnimator(); built.append(a); return a })
        return (primary, { built })
    }

    func window(_ r: Rig, _ id: Int, _ f: Rect) -> FakeWindow {
        let w = FakeWindow(frame: f, pid: Int32(100 + id))
        r.ax.add(id: id, w)
        return w
    }

    func testAllWindowsOfBothMonitorsMoveTogether() {
        let r = Rig()
        r.ax.liveFrames = true
        let (primary, extras) = groupMover(r)
        let a = window(r, 1, r.expected("2.2.1"))                                  // a zone on M
        let b = window(r, 2, Rect(x: -1800, y: -100, width: 600, height: 400))     // a free window on L
        let c = window(r, 3, r.expected("1.3.w"))                                  // a zone on L
        let other = window(r, 4, Rect(x: 2000, y: 100, width: 400, height: 300))   // on B: not part of 1 ⇄ 2
        XCTAssertTrue(r.service.hotswap(1, 2))
        let all = [primary] + extras()
        XCTAssertEqual(all.map(\.animations.count), [1, 1, 1], "one animation per window")
        XCTAssertTrue(all.allSatisfy(\.isRunning), "all three run at the same time")
        XCTAssertTrue([a, b, c].allSatisfy { $0.setFrameCalls.isEmpty }, "the real frames are set at the end")
        all.forEach { $0.complete() }
        r.sched.runAll()
        XCTAssertEqual(a.frame, r.expected("1.2.1"))
        XCTAssertEqual(b.frame, Rect(x: 120, y: 100, width: 600, height: 400), "same-size monitors: moved along")
        XCTAssertEqual(c.frame, r.expected("2.3.w"))
        XCTAssertFalse(other.touched)
        XCTAssertEqual(r.fb.beeps, 0)
        XCTAssertEqual(a.focusCalls + b.focusCalls + c.focusCalls, 0, "focus stays (§30.7)")
    }

    func testDifferentSizeMonitorKeepsZonesAndProportions() {
        let r = Rig()
        r.ax.liveFrames = true
        let z = window(r, 1, r.expected("3.q.12"))
        let free = window(r, 2, Rect(x: 192, y: 25 + 211, width: 960, height: 422))
        XCTAssertTrue(r.service.hotswap(2, 3))
        r.sched.runAll()
        XCTAssertEqual(z.frame, r.expected("2.q.12"))
        XCTAssertEqual(free.frame, free.setFrameCalls.last)
        XCTAssertEqual(free.frame, Rect(x: 192, y: 25 + 211, width: 960, height: 422)
            .carried(from: FakeDisplays.mid.visibleFrame, to: FakeDisplays.builtin.visibleFrame), "§30.10 ②: size kept")
    }

    func testTwiceIsTheOriginal() {
        let r = Rig()
        r.ax.liveFrames = true
        let a = window(r, 1, r.expected("2.q.1"))
        let b = window(r, 2, Rect(x: 2100, y: 300, width: 500, height: 333))
        XCTAssertTrue(r.service.hotswap(2, 3)); r.sched.runAll()
        XCTAssertTrue(r.service.hotswap(3, 2)); r.sched.runAll()
        XCTAssertEqual(a.frame, r.expected("2.q.1"))
        let f = b.frame!
        for (x, y) in [(f.minX, 2100.0), (f.minY, 300.0), (f.maxX, 2600.0), (f.maxY, 633.0)] {
            XCTAssertEqual(x, y, accuracy: 1)
        }
    }

    /// §30.10 ①: a full-screen window (here one that leaves the menu bar visible, so it does not cover the display)
    /// leaves full screen, the windows are read again and swapped, and it goes full screen again on the other monitor.
    func testFullScreenWindowLeavesSwapsAndGoesFullScreenAgain() {
        let r = Rig()
        r.ax.liveFrames = true
        let full = window(r, 1, FakeDisplays.left.visibleFrame); full.isFullScreen = true
        let windowed = Rect(x: -1800, y: -100, width: 600, height: 400)
        full.onExitFullScreen = { full.isFullScreen = false; full.frame = windowed }
        let w = window(r, 2, r.expected("2.2.1"))
        XCTAssertTrue(r.service.hotswap(1, 2), "the hotswap waits for the exit")
        XCTAssertEqual(full.exitFullScreenCalls, 1)
        XCTAssertFalse(w.touched, "nothing moves before the exit settled")
        r.sched.runAll()
        XCTAssertEqual(w.frame, r.expected("1.2.1"))
        XCTAssertEqual(full.frame, Rect(x: 120, y: 100, width: 600, height: 400), "its windowed frame, carried along")
        XCTAssertEqual(full.enterFullScreenCalls, 1)
        XCTAssertEqual(full.enterFullScreenFrames, [Rect(x: 120, y: 100, width: 600, height: 400)],
                       "full screen again once it is on the other monitor")
        XCTAssertEqual(w.enterFullScreenCalls, 0)
        XCTAssertEqual(r.fb.beeps, 0)
    }

    /// §30.10 ①: a full-screen window that never leaves within the limit → beep, nothing moves.
    func testFullScreenThatNeverLeavesBeepsAndMovesNothing() {
        let r = Rig()
        let full = window(r, 1, FakeDisplays.left.frame); full.isFullScreen = true
        let w = window(r, 2, r.expected("2.2.1"))
        XCTAssertTrue(r.service.hotswap(1, 2))
        r.sched.runAll()
        XCTAssertEqual(r.fb.beeps, 1)
        XCTAssertEqual(full.exitFullScreenCalls, 1)
        XCTAssertFalse(w.touched)
        XCTAssertTrue(full.setFrameCalls.isEmpty && full.setOriginCalls.isEmpty)
    }

    /// §30.2: a full-bounds window AX cannot reach (unsure) → beep, nothing moves, no exit asked.
    func testUnsureMonitorBeepsAndMovesNothing() {
        let r = Rig()
        let cover = window(r, 1, FakeDisplays.left.frame); cover.isFullScreen = true
        r.ax.unreachable = [1]
        let w = window(r, 2, r.expected("2.2.1"))
        XCTAssertFalse(r.service.hotswap(1, 2))
        r.sched.runAll()
        XCTAssertEqual(r.fb.beeps, 1)
        XCTAssertEqual(cover.exitFullScreenCalls, 0)
        XCTAssertFalse(w.touched)
    }

    /// A newer hotswap replaces one still waiting for full screen to end: the older never moves anything later.
    func testNewerHotswapReplacesTheWait() {
        let r = Rig()
        r.ax.liveFrames = true
        let full = window(r, 1, FakeDisplays.left.frame); full.isFullScreen = true
        let w = window(r, 2, r.expected("2.2.1"))
        let other = window(r, 3, Rect(x: 2000, y: 100, width: 400, height: 300))
        XCTAssertTrue(r.service.hotswap(1, 2))
        XCTAssertTrue(r.service.hotswap(2, 3))
        r.sched.runAll()
        XCTAssertEqual(w.frame, r.expected("3.2.1"), "only 2 ⇄ 3 ran")
        XCTAssertTrue(other.touched)
        XCTAssertTrue(full.setFrameCalls.isEmpty)
    }

    func testNoWindowSameOrMissingMonitorBeep() {
        let r = Rig()
        XCTAssertFalse(r.service.hotswap(1, 2), "no window on either")
        let w = window(r, 1, r.expected("2.2.1"))
        XCTAssertFalse(r.service.hotswap(2, 2))
        XCTAssertFalse(r.service.hotswap(2, 4))
        XCTAssertEqual(r.fb.beeps, 3)
        XCTAssertFalse(w.touched)
    }

    func testOneEmptyMonitorTakesTheOthersWindows() {
        let r = Rig()
        r.ax.liveFrames = true
        let w = window(r, 1, r.expected("2.q.e"))
        XCTAssertTrue(r.service.hotswap(1, 2))
        r.sched.runAll()
        XCTAssertEqual(w.frame, r.expected("1.q.e"))
    }

    func testPinRecordFollowsTheWindow() {
        var c = ZonepadConfiguration.defaults
        c.pinningEnabled = true
        let r = Rig(config: c)
        r.ax.liveFrames = true
        let w = window(r, 1, Rect(x: 100, y: 100, width: 400, height: 300))
        _ = r.service.place(.parse("2.2.2")!, window: w); r.sched.runAll()
        XCTAssertTrue(r.service.hotswap(2, 1)); r.sched.runAll()
        XCTAssertEqual(r.service.pins(excludingPid: nil, excludingFrame: nil).map(\.frame), [r.expected("1.2.2")])
    }

    // MARK: - the chord through the session (§30.1, §30.7)

    func testChordShowsTheSwapMarkThenSwapsOnRelease() {
        let r = Rig(); let o = FakeOverlay()
        var now: Millis = 1_000
        let s = SessionController(service: r.service, overlay: o, feedback: r.fb, clock: { now }, configuration: .defaults)
        r.ax.liveFrames = true
        let a = window(r, 1, r.expected("2.2.1"))
        r.ax.focused = a
        now += 10; s.handle(.keyDown(KeyStroke(key: .tab, modifiers: .option), at: now))
        now += 10; s.handle(.keyUp(.tab, at: now))
        now += 10; s.handle(.keyDown(KeyStroke(key: .digit1, modifiers: []), at: now))
        now += 20; s.handle(.keyDown(KeyStroke(key: .digit2, modifiers: []), at: now))
        guard case .observation(ordered, _, nil, [1, 2])? = o.lastScene else {
            return XCTFail("⇄ under 1 and 2: \(String(describing: o.lastScene))")
        }
        XCTAssertFalse(a.touched, "nothing moves while a key is held")
        now += 50; s.handle(.keyUp(.digit1, at: now))
        XCTAssertFalse(a.touched)
        now += 10; s.handle(.keyUp(.digit2, at: now))
        r.sched.runAll()
        XCTAssertTrue(s.isIdle)
        XCTAssertEqual(a.frame, r.expected("1.2.1"))
        XCTAssertEqual(r.fb.beeps, 0)
    }
}

/// §30.5: a locked window's lock moves with it — the locked mode never pulls it back to the old monitor.
extension WindowModeServiceTests {
    func testHotswapMovesTheLockAlong() {
        modes.setMode(.locked)
        place("2.3.1")
        XCTAssertTrue(r.service.hotswap(2, 1))
        r.sched.runAll()
        XCTAssertEqual(w.frame, r.expected("1.3.1"))
        XCTAssertEqual(modes.locks.locks.map(\.frame), [r.expected("1.3.1")], "the lock is the new zone")
        let before = w.setFrameCalls.count
        watcher.change(w)  // AX echo after the move
        r.sched.runAll()
        XCTAssertEqual(w.setFrameCalls.count, before, "no restore to the old monitor")
        XCTAssertEqual(w.frame, r.expected("1.3.1"))
    }
}
