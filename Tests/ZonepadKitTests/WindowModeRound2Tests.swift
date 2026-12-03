import XCTest
import ZonepadCore
@testable import ZonepadKit

/// Task 10 fix round 2 (re-review 1 N1 · N2 · N3 · N5): strict containment before the grab margin, a full-screen
/// locked window across a restart, live (CG) displays and the reconfiguration begin flag, no permission-bound input
/// state API. Monitors (left to right): L 1 · M 2 · B 3.
final class WindowModeRound2Tests: XCTestCase {
    var r: Rig!
    var watcher: FakeWindowWatcher!
    var w: FakeWindow!

    override func setUp() {
        r = Rig()
        watcher = FakeWindowWatcher()
        configure(r, watcher: watcher)
        w = FakeWindow(frame: Rect(x: 200, y: 200, width: 500, height: 400), pid: 42)
        r.ax.add(id: 1, w)
        r.ax.focused = w
    }

    func configure(_ rig: Rig, watcher: FakeWindowWatcher) {
        let m = rig.service.modes
        m.watcher = watcher
        m.isRunning = { _ in true }
        m.mouseButtonDown = { [unowned m] in m.drag.isMouseDown }
        let s = rig.sched
        m.now = { Int(s.now * 1000) }
        rig.ax.liveFrames = true
    }

    var modes: WindowModeService { r.service.modes }

    func place(_ address: String, _ window: FakeWindow? = nil) {
        _ = r.service.place(ZoneAddress.parse(address)!, window: window ?? w)
        r.sched.runAll()
    }

    // MARK: - N1 strict containment first

    func testStrictContainmentWinsOverAFrontWindowsMargin() {
        modes.setMode(.magnet, monitor: nil)
        let b = FakeWindow(frame: Rect(x: 0, y: 0, width: 10, height: 10), pid: 43)
        r.ax.add(id: 2, b)
        place("2.3.2", b)  // B: top-right quarter
        place("2.3.1")  // A (`w`): top-left quarter, in front (first in the list)
        let a = r.expected("2.3.1"), bz = r.expected("2.3.2")
        XCTAssertEqual(a.maxX + 2, bz.minX, accuracy: 1, "adjacent zones (gap only)")
        // a press inside B, 4 pt from A's right edge: inside A's 8 pt margin, but strictly in B
        let p = Point(x: bz.minX + 2, y: bz.minY + 10)
        XCTAssertTrue(p.x < a.maxX + WindowModeService.grabMargin)
        modes.drag.handle(.down(p, at: 0))
        XCTAssertEqual(modes.drag.pressedWindow?.window.pid, 43, "the window strictly under the point")
        modes.drag.handle(.up(p, shift: false, at: 10))
        // just outside A where no window strictly contains the point (below both): the margin still grabs A
        let edge = Point(x: a.midX, y: a.maxY + 4)
        modes.drag.handle(.down(edge, at: 100))
        XCTAssertEqual(modes.drag.pressedWindow?.window.pid, 42, "the margin applies when nothing strictly contains it")
        modes.drag.handle(.up(edge, shift: false, at: 110))
    }

    func testOverlappingWindowsFrontStrictWins() {
        modes.setMode(.magnet, monitor: nil)
        let back = FakeWindow(frame: Rect(x: 0, y: 0, width: 10, height: 10), pid: 43)
        r.ax.add(id: 2, back)
        place("2.3.12", back)  // back: the top half, behind
        place("2.3.1")  // w: top-left quarter, in front, overlapping
        let top = r.expected("2.3.12"), a = r.expected("2.3.1")
        let p = Point(x: a.maxX + 5, y: top.minY + 10)  // in back strictly, in w's margin
        modes.drag.handle(.down(p, at: 0))
        XCTAssertEqual(modes.drag.pressedWindow?.window.pid, 43)
    }

    // MARK: - N2 a full-screen locked window across a restart

    func testStartupScanKeepsTheLockOfAFullScreenWindowAndRechecksWhenItLeaves() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zp-round2-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("locks.json")
        let z1 = r.expected("2.3.1")
        LockStore(url: url).lock(pid: 42, frame: z1, display: "M", visible: FakeDisplays.mid.visibleFrame)
        let r2 = Rig()
        let watcher2 = FakeWindowWatcher()
        configure(r2, watcher: watcher2)
        let fs = FakeWindow(frame: FakeDisplays.mid.frame, pid: 42)  // in native full screen at the restart
        fs.isFullScreen = true
        r2.ax.add(id: 1, fs)
        let m2 = r2.service.modes
        m2.locks = LockStore(url: url)
        m2.setMode(.locked, monitor: nil)
        m2.start()
        r2.sched.runAll()  // the first scan
        XCTAssertEqual(m2.locks.locks.map(\.frame), [z1], "a full-screen window still exists: its lock stays")
        XCTAssertEqual(watcher2.watched.count, 1, "watched, so leaving full screen is checked")
        // it leaves full screen back to its pre-full-screen frame (= the lock): the watch becomes a normal one
        fs.isFullScreen = false
        fs.frame = z1
        watcher2.change(fs)
        r2.sched.runAll()
        XCTAssertEqual(m2.locks.locks.map(\.frame), [z1])
        // and the lock holds from then on
        fs.frame = Rect(x: 100, y: 100, width: 700, height: 500)
        watcher2.change(fs)
        r2.sched.runAll()
        XCTAssertEqual(fs.frame, z1, "back to its lock (fix round 4: a pairing confirmed by the OS frame)")
    }

    func testStartupScanKeepsMinimisedOrHiddenWindowsLocks() {
        let z1 = r.expected("2.3.1")
        let store = LockStore()
        store.lock(pid: 42, frame: z1, display: "M", visible: FakeDisplays.mid.visibleFrame)
        w.frame = z1
        r.ax.offScreen = [1]  // minimised / hidden: off the on-screen list, still in the full list
        modes.locks = store
        modes.setMode(.locked, monitor: nil)
        modes.start()
        r.sched.runAll()
        XCTAssertEqual(modes.locks.locks.count, 1)
    }

    // MARK: - N3 live displays · the begin flag

    func testConfirmDisplayReadsLiveDisplaysNotTheCachedList() {
        modes.setMode(.locked, monitor: nil)
        place("2.3.1")
        let z1 = r.expected("2.3.1")
        // CG already has M 100 pt lower; the cached (NSScreen) list is still the old one
        let moved = DisplayInfo(id: "M", frame: Rect(x: 0, y: 100, width: 1920, height: 1080),
                                visibleFrame: Rect(x: 0, y: 125, width: 1920, height: 1055))
        modes.liveDisplays = { [FakeDisplays.builtin, moved, FakeDisplays.left] }
        let along = Rect(x: z1.x, y: z1.y + 100, width: z1.width, height: z1.height)
        w.frame = along
        watcher.change(w)
        r.sched.runAll()
        XCTAssertEqual(w.frame, along, "the live display list moved the lock; no pull back to the old coordinates")
        XCTAssertEqual(modes.locks.locks.map(\.frame), [along])
        // CG says M is gone while the cached list still has it
        modes.liveDisplays = { [FakeDisplays.builtin, FakeDisplays.left] }
        w.frame = Rect(x: 2000, y: 100, width: 500, height: 400)
        watcher.change(w)
        r.sched.runAll()
        XCTAssertTrue(modes.locks.isEmpty, "detached per CG: the lock goes before any revert")
        XCTAssertEqual(w.frame, Rect(x: 2000, y: 100, width: 500, height: 400))
    }

    func testReconfigurationBeginFlagHoldsChecks() {
        modes.setMode(.locked, monitor: nil)
        place("2.3.1")
        let z1 = r.expected("2.3.1")
        let t0 = r.sched.now
        var revertedAt: Double?
        w.onSetFrame = { [unowned self] _ in if revertedAt == nil { revertedAt = self.r.sched.now - t0 } }
        modes.displaysWillChange()  // CGDisplayRegisterReconfigurationCallback: begin
        w.frame = Rect(x: 50, y: 50, width: 600, height: 400)  // the system moves the window first
        watcher.change(w)
        r.sched.runAll()
        XCTAssertEqual(w.frame, z1, "checked once the change settled")
        XCTAssertGreaterThanOrEqual(revertedAt ?? 0, WindowModeService.reconfigureHold, "not inside the hold")
        XCTAssertEqual(modes.locks.locks.count, 1)
        // more begin flags than the fight budget: none counts
        for _ in 1...6 {
            modes.displaysWillChange()
            w.frame = Rect(x: 50, y: 50, width: 600, height: 400)
            watcher.change(w)
            r.sched.runAll()
        }
        XCTAssertEqual(modes.locks.locks.count, 1)
    }

    func testLiveDisplaysFromCGKeepTheCachedInsets() {
        let cached = [FakeDisplays.mid, FakeDisplays.builtin]
        // CG: M moved down 100 pt; B unchanged; a new display N with no cached screen yet
        let live = SystemDisplays.live(cg: [("M", Rect(x: 0, y: 100, width: 1920, height: 1080)),
                                            ("B", FakeDisplays.builtin.frame),
                                            ("N", Rect(x: 0, y: 2000, width: 800, height: 600))], cached: cached)
        XCTAssertEqual(live.map(\.id), ["M", "B", "N"])
        XCTAssertEqual(live[0].visibleFrame, Rect(x: 0, y: 125, width: 1920, height: 1055), "the menu-bar inset carried over")
        XCTAssertEqual(live[1].visibleFrame, FakeDisplays.builtin.visibleFrame)
        XCTAssertEqual(live[2].visibleFrame, live[2].frame, "no cached screen: the whole frame")
    }

    // MARK: - N5 no permission-bound input state API (DIRECTIVES §2)

    func testNoEventSourceStateCallsInSources() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sources = root.appendingPathComponent("Sources")
        let files = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        XCTAssertFalse(files.isEmpty)
        let banned = ["CGEventSource.buttonState", "CGEventSource.keyState", "CGEventSourceButtonState", "CGEventSourceKeyState"]
        for f in files {
            let text = try String(contentsOf: f, encoding: .utf8)
            for b in banned { XCTAssertFalse(text.contains(b), "\(f.lastPathComponent) calls \(b) (may need Input Monitoring)") }
        }
    }
}
