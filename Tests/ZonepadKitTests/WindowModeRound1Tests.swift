import XCTest
import ZonepadCore
@testable import ZonepadKit

/// Task 10 fix round 1 (review I1–I6 and minors): saved modes and locks across a restart, a lock check never over the
/// user's placement, mouse-down / grab-margin drags, locks that move with their monitor, other Spaces, the mouse tap
/// stopping mid-drag, the state files and the AX refcon registry. Monitors (left to right): L 1 · M 2 · B 3.
final class WindowModeRound1Tests: XCTestCase {
    var r: Rig!
    var overlay: FakeOverlay!
    var watcher: FakeWindowWatcher!
    var w: FakeWindow!
    var dir: URL!

    override func setUp() {
        r = Rig()
        overlay = FakeOverlay()
        watcher = FakeWindowWatcher()
        configure(r, watcher: watcher)
        r.service.modes.overlay = overlay
        w = FakeWindow(frame: Rect(x: 200, y: 200, width: 500, height: 400), pid: 42)
        r.ax.add(id: 1, w)
        r.ax.focused = w
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("zp-round1-\(UUID().uuidString)")
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func configure(_ rig: Rig, watcher: FakeWindowWatcher) {
        let m = rig.service.modes
        m.watcher = watcher
        m.isRunning = { _ in true }
        m.mouseButtonDown = { [unowned m] in m.drag.isMouseDown }  // the OS's button follows the tap's events
        let s = rig.sched
        m.now = { Int(s.now * 1000) }
        rig.ax.liveFrames = true
    }

    var modes: WindowModeService { r.service.modes }
    var locksURL: URL { dir.appendingPathComponent("locks.json") }
    var modesURL: URL { dir.appendingPathComponent("modes.json") }

    func place(_ address: String, _ window: FakeWindow? = nil) {
        _ = r.service.place(ZoneAddress.parse(address)!, window: window ?? w)
        r.sched.runAll()
    }

    func permissions(_ url: URL) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue
    }

    // MARK: - I1 saved modes · locks across a restart

    func testSavedModesAndLocksSurviveARestart() {
        modes.locks = LockStore(url: locksURL)
        modes.modeStore = WindowModeStore(url: modesURL)
        modes.setMode(.locked)
        place("2.3.1")
        let z1 = r.expected("2.3.1")
        XCTAssertEqual(modes.source, "saved")
        XCTAssertEqual(permissions(modesURL), 0o600)
        XCTAssertEqual(permissions(locksURL), 0o600)

        // restart: a new app with the same files; the window is still where it was locked
        let r2 = Rig()
        let watcher2 = FakeWindowWatcher()
        configure(r2, watcher: watcher2)
        let same = FakeWindow(frame: z1, pid: 42)
        r2.ax.add(id: 1, same)
        let m2 = r2.service.modes
        m2.locks = LockStore(url: locksURL)
        m2.modeStore = WindowModeStore(url: modesURL)
        m2.start()
        XCTAssertEqual(m2.mode, .locked, "the mode set from the CLI survives the restart")
        XCTAssertEqual(m2.source, "saved")
        XCTAssertEqual(m2.locks.locks.map(\.frame), [z1], "a restart keeps the locks")
        XCTAssertEqual(watcher2.watched.count, 1, "and watches the locked window again")
        r2.sched.runAll()  // the first window scan
        XCTAssertEqual(m2.locks.locks.map(\.frame), [z1], "its window still exists")
        // and the lock holds after the restart
        same.frame = Rect(x: 0, y: 25, width: 900, height: 700)
        watcher2.change(same)
        r2.sched.runAll()
        XCTAssertEqual(same.frame, z1)
    }

    func testStartupScanPrunesOnlyLocksWhoseWindowIsGone() {
        let store = LockStore(url: locksURL)
        let m = FakeDisplays.mid.visibleFrame
        store.lock(pid: 42, frame: r.expected("2.3.1"), display: "M", visible: m)
        store.lock(pid: 43, frame: r.expected("2.3.2"), display: "M", visible: m)  // closed while zonepad was off
        store.lock(pid: 44, frame: r.expected("2.3.3"), display: "M", visible: m)  // on another Space
        let r2 = Rig()
        configure(r2, watcher: FakeWindowWatcher())
        r2.ax.add(id: 1, FakeWindow(frame: r.expected("2.3.1"), pid: 42))
        r2.ax.add(id: 3, FakeWindow(frame: r.expected("2.3.3"), pid: 44))
        r2.ax.offScreen = [3]
        let modes2 = r2.service.modes
        modes2.locks = LockStore(url: locksURL)
        let saved = WindowModeStore(url: modesURL)
        saved.set(.locked)
        modes2.modeStore = WindowModeStore(url: modesURL)
        modes2.start()
        XCTAssertEqual(modes2.locks.locks.count, 3, "nothing pruned before the first scan settles")
        r2.sched.runAll()
        XCTAssertEqual(Set(modes2.locks.locks.map(\.pid)), [42, 44], "only the lock whose window is gone goes")
        XCTAssertEqual(LockStore(url: locksURL).locks.count, 2, "saved")
    }

    func testStartupScanWaitsForAccessibility() {
        let store = LockStore(url: locksURL)
        store.lock(pid: 42, frame: r.expected("2.3.1"), display: "M", visible: FakeDisplays.mid.visibleFrame)
        store.lock(pid: 43, frame: r.expected("2.3.2"), display: "M", visible: FakeDisplays.mid.visibleFrame)
        w.frame = r.expected("2.3.1")
        r.ax.windows = []
        r.ax.add(id: 1, w)
        r.ax.trusted = false
        modes.locks = LockStore(url: locksURL)
        WindowModeStore(url: modesURL).set(.locked)
        modes.modeStore = WindowModeStore(url: modesURL)
        modes.start()
        r.sched.runAll()
        XCTAssertEqual(modes.locks.locks.count, 2, "no scan without Accessibility (it cannot see the windows)")
        XCTAssertTrue(watcher.watched.isEmpty)
        r.ax.trusted = true
        modes.permissionChanged()
        XCTAssertEqual(modes.locks.locks.map(\.pid), [42], "the scan runs once the permission arrives")
        XCTAssertEqual(watcher.watched.count, 1, "and the lock gets its AX watch (re-attach on permission)")
    }

    /// §23.6 ZP-99: a version-1 `modes.json` (a default + per-monitor modes) reads as its default mode alone and is
    /// rewritten at once as version 2 — the per-monitor values are gone from the file, not only ignored.
    func testVersion1ModesFileKeepsItsDefaultAndDropsThePerMonitorModes() throws {
        try FileManager.default.createDirectory(at: modesURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try #"{"version":1,"default":"magnet","per_monitor":{"M":"locked","B":"normal"}}"#
            .write(to: modesURL, atomically: true, encoding: .utf8)
        let store = WindowModeStore(url: modesURL)
        XCTAssertEqual(store.mode, .magnet)
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: modesURL)) as? [String: Any]
        XCTAssertEqual(json?["version"] as? Int, 2)
        XCTAssertEqual(json?["mode"] as? String, "magnet")
        XCTAssertNil(json?["per_monitor"], "rewritten without the per-monitor modes")
        XCTAssertNil(json?["default"])
        XCTAssertEqual(permissions(modesURL), 0o600)
        XCTAssertEqual(WindowModeStore(url: modesURL).mode, .magnet, "the rewritten file reads back")
        modes.modeStore = WindowModeStore(url: modesURL)
        XCTAssertEqual(modes.mode, .magnet)
        XCTAssertEqual(modes.source, "saved")
    }

    func testVersion2ModesFileRoundTrips() throws {
        WindowModeStore(url: modesURL).set(.locked)
        XCTAssertEqual(try String(contentsOf: modesURL, encoding: .utf8).filter { !$0.isWhitespace },
                       #"{"mode":"locked","version":2}"#)
        XCTAssertEqual(WindowModeStore(url: modesURL).mode, .locked)
        WindowModeStore(url: modesURL).set(nil)
        XCTAssertFalse(FileManager.default.fileExists(atPath: modesURL.path))
    }

    func testResetAndSettingBackToTheConfigurationForgetTheSavedModes() {
        modes.modeStore = WindowModeStore(url: modesURL)
        modes.setMode(.magnet)
        XCTAssertEqual(modes.source, "saved")
        XCTAssertTrue(FileManager.default.fileExists(atPath: modesURL.path))
        modes.resetModes()
        XCTAssertEqual(modes.source, "config")
        XCTAssertEqual(modes.mode, .normal)
        XCTAssertFalse(FileManager.default.fileExists(atPath: modesURL.path))
        modes.setMode(.locked)
        XCTAssertEqual(modes.source, "saved")
        modes.setMode(.normal)  // = config.toml's own modes
        XCTAssertEqual(modes.source, "config", "set back to the configuration's: config.toml rules again")
        XCTAssertFalse(FileManager.default.fileExists(atPath: modesURL.path))
    }

    func testModeResetCommand() {
        let h = r.handler()
        modes.setMode(.locked)
        XCTAssertEqual(h.handle(.modeReset).message, "Mode: Normal (config)\nlocked windows: 0")
    }

    // MARK: - I2 a lock check never cancels the user's own placement

    func testLockCheckNeverCancelsTheUsersFullScreenPlacement() {
        modes.setMode(.locked)
        place("2.3.1")
        // a full-screen app on monitor 3 (builtin) that leaves full screen when asked
        let fs = FakeWindow(frame: FakeDisplays.builtin.frame, pid: 500)
        fs.isFullScreen = true
        fs.onExitFullScreen = { [unowned fs] in fs.isFullScreen = false; fs.frame = Rect(x: 2000, y: 100, width: 800, height: 600) }
        r.ax.add(id: 50, app: "Safari", fs)
        // the app moves the locked window; 0.1 s later the user places it onto monitor 3 (a full-screen wait)
        w.frame = Rect(x: 300, y: 300, width: 700, height: 500)
        watcher.change(w)
        var outcome: PlacementOutcome?
        r.sched.schedule(0.1) { [unowned self] in outcome = self.r.service.place(.parse("3.3.12")!, window: self.w) }
        r.sched.runAll()
        XCTAssertEqual(outcome, .exitingTargetFullScreen(monitor: 3))
        XCTAssertEqual(w.frame, r.expected("3.3.12"), "the user's placement lands; the lock check did not cancel its wait")
        XCTAssertEqual(modes.locks.locks.map(\.frame), [r.expected("3.3.12")], "the lock moved with the placement")
    }

    func testRestoreSettlesOnlyThisWindowsAnimation() {
        let live = FakeAnimator()
        r.service.mover = AnimationCoordinator(mode: .live, motion: FakeMotion().settings, immediate: ImmediateMover(),
                                               ghost: FakeAnimator(), live: live)
        modes.setMode(.locked)
        place("2.3.1")
        live.complete()
        r.sched.runAll()
        let z1 = r.expected("2.3.1")
        XCTAssertEqual(w.frame, z1)
        // another window starts an animated placement; meanwhile the app moves the locked window
        let other = FakeWindow(frame: Rect(x: 1000, y: 500, width: 300, height: 300), pid: 43)
        r.ax.add(id: 2, other)
        _ = r.service.place(.parse("2.3.4")!, window: other)
        XCTAssertTrue(live.isRunning)
        let finishes = live.finishNowCalls
        w.frame = Rect(x: 0, y: 25, width: 900, height: 700)
        watcher.change(w)
        r.sched.runAll()  // the lock check (the other window's animation never ends by itself)
        XCTAssertEqual(w.frame, z1, "the locked window went back")
        XCTAssertTrue(live.isRunning, "the other window's animation runs on (only this window's work settles)")
        XCTAssertEqual(live.finishNowCalls, finishes)
    }

    // MARK: - I3 grab margin · mouse down · budget

    func testPressInTheResizeMarginIsAUserDrag() {
        modes.setMode(.locked)
        place("2.3.1")
        let z1 = r.expected("2.3.1")
        modes.drag.handle(.down(Point(x: z1.maxX + 4, y: z1.midY), at: 0))  // just outside the right edge
        XCTAssertNotNil(modes.drag.pressedWindow, "the resize grab area counts as the window")
        let resized = Rect(x: z1.x, y: z1.y, width: z1.width + 200, height: z1.height)
        w.frame = resized
        watcher.change(w)
        modes.drag.handle(.dragged(Point(x: resized.maxX, y: z1.midY), at: 50))
        r.sched.runAll()
        XCTAssertEqual(w.frame, resized, "never reverted while the mouse is down")
        modes.drag.handle(.up(Point(x: resized.maxX, y: z1.midY), shift: false, at: 100))
        r.sched.runAll()
        XCTAssertEqual(w.frame, z1, "back at the release")
    }

    func testChangesWhileTheMouseIsDownWaitForTheReleaseAndAreNeverCharged() {
        modes.setMode(.locked)
        place("2.3.1")
        let z1 = r.expected("2.3.1")
        for i in 1...7 {  // more than the fight budget (5 in 10 s), all the user's
            modes.drag.handle(.down(Point(x: 1800, y: 1000), at: 0))  // a press the hit test does not see as on the window
            XCTAssertNil(modes.drag.pressedWindow)
            w.frame = Rect(x: 400, y: 300, width: z1.width, height: z1.height)
            watcher.change(w)
            r.sched.runAll()
            XCTAssertNotEqual(w.frame, z1, "round \(i): not while the mouse is down")
            modes.drag.handle(.up(Point(x: 1800, y: 1000), shift: false, at: 100))
            r.sched.runAll()
            XCTAssertEqual(w.frame, z1, "round \(i): back at the release")
        }
        XCTAssertEqual(modes.locks.locks.count, 1, "user actions never use up the budget (no ZE305 release)")
    }

    func testOSButtonStateDefersTooAndALostReleaseIsRecovered() {
        modes.setMode(.locked)
        place("2.3.1")
        let z1 = r.expected("2.3.1")
        var down = true
        modes.mouseButtonDown = { down }  // pressed before the tap saw it
        let t0 = r.sched.now
        var revertedAt: Double?
        w.onSetFrame = { [unowned self] _ in if revertedAt == nil { revertedAt = self.r.sched.now - t0 } }
        w.frame = Rect(x: 400, y: 300, width: z1.width, height: z1.height)
        watcher.change(w)
        r.sched.schedule(2) { down = false }
        r.sched.runAll()
        XCTAssertEqual(w.frame, z1, "checked once the OS says the button is up")
        XCTAssertGreaterThanOrEqual(revertedAt ?? 0, 2, "not while it is down")
        XCTAssertLessThanOrEqual(revertedAt ?? 99, 2.31, "soon after it is up")
    }

    // MARK: - I4 locks move with their monitor

    func testMonitorThatMovesCarriesItsLocks() {
        modes.setMode(.locked)
        place("2.3.1")
        let z1 = r.expected("2.3.1")
        XCTAssertEqual(modes.locks.locks.first?.visible, FakeDisplays.mid.visibleFrame)
        // M moves down 100 pt in the arrangement (same UUID); macOS moves the window along — the AX change comes
        // before the app hears about the screens
        let moved = DisplayInfo(id: "M", frame: Rect(x: 0, y: 100, width: 1920, height: 1080),
                                visibleFrame: Rect(x: 0, y: 125, width: 1920, height: 1055))
        r.disp.list = [FakeDisplays.builtin, moved, FakeDisplays.left]
        let along = Rect(x: z1.x, y: z1.y + 100, width: z1.width, height: z1.height)
        let before = w.setFrameCalls.count
        w.frame = along
        watcher.change(w)
        r.sched.runAll()
        XCTAssertEqual(w.frame, along, "never pulled back to the old coordinates")
        XCTAssertEqual(w.setFrameCalls.count, before)
        XCTAssertEqual(modes.locks.locks.map(\.frame), [along], "the lock moved with its monitor")
        modes.displaysChanged()
        r.sched.runAll()
        XCTAssertEqual(w.frame, along)
        XCTAssertEqual(modes.locks.locks.map(\.frame), [along])
    }

    func testResolutionChangeScalesTheLockAndAClampedFrameIsNotAdopted() {
        modes.setMode(.locked)
        place("2.3.2")  // top-right quarter of M (1920 wide)
        let z2 = r.expected("2.3.2")
        let smaller = DisplayInfo(id: "M", frame: Rect(x: 0, y: 0, width: 1440, height: 900),
                                  visibleFrame: Rect(x: 0, y: 25, width: 1440, height: 875))
        r.disp.list = [FakeDisplays.builtin, smaller, FakeDisplays.left]
        modes.displaysChanged()
        let projected = LockStore.project(z2, from: FakeDisplays.mid.visibleFrame, to: smaller.visibleFrame)
        XCTAssertEqual(modes.locks.locks.map(\.frame), [projected])
        XCTAssertEqual(projected.maxX, 1440 - 1, accuracy: 1, "still the right quarter, with the gap")
        // the window cannot go narrower than 900 pt: macOS clamps it; the restore gives up
        w.frame = Rect(x: 540, y: 25, width: 900, height: 875)
        w.ignoreSizeCalls = 10
        watcher.change(w)
        r.sched.runAll()
        XCTAssertEqual(modes.locks.locks.map(\.frame), [projected], "a clamped frame is never adopted as the lock")
    }

    func testDetachedMonitorDropsItsLocksBeforeAnyCheck() {
        modes.setMode(.locked)
        place("2.3.1")
        r.disp.list = [FakeDisplays.builtin, FakeDisplays.left]  // M detached; the screens notification comes later
        let rescued = Rect(x: 2000, y: 100, width: 500, height: 400)  // macOS moved the window to B
        let before = w.setFrameCalls.count
        w.frame = rescued
        watcher.change(w)
        r.sched.runAll()
        XCTAssertEqual(w.frame, rescued, "not pulled back onto a monitor that is gone")
        XCTAssertEqual(w.setFrameCalls.count, before)
        XCTAssertTrue(modes.locks.isEmpty)
    }

    func testMonitorChangeHoldsChecksAndChargesNothing() {
        modes.setMode(.locked)
        place("2.3.1")
        let z1 = r.expected("2.3.1")
        for _ in 1...7 {  // a monitor that keeps reconnecting: each settles, none counts as the app fighting
            modes.displaysChanged()
            w.frame = Rect(x: 50, y: 50, width: 600, height: 400)
            watcher.change(w)
            r.sched.runAll()
            XCTAssertEqual(w.frame, z1, "checked once the monitors settle")
        }
        XCTAssertEqual(modes.locks.locks.count, 1)
    }

    // MARK: - I5 other Spaces

    func testAnotherSpaceIsAllowedAndCheckedOnReturnAtNoBudget() {
        modes.setMode(.locked)
        place("2.3.1")
        let z1 = r.expected("2.3.1")
        for i in 1...7 {
            // the user sends the window to another Space (Mission Control): it leaves the screen
            r.ax.offScreen = [1]
            w.frame = Rect(x: 100, y: 100, width: z1.width, height: z1.height)
            watcher.change(w)
            r.sched.runAll()
            XCTAssertNotEqual(w.frame, z1, "round \(i): allowed while it is on another Space")
            modes.spaceChanged()
            r.sched.runAll()
            XCTAssertNotEqual(w.frame, z1, "still away")
            // back on this Space
            r.ax.offScreen = []
            modes.spaceChanged()
            r.sched.runAll()
            XCTAssertEqual(w.frame, z1, "round \(i): checked against its lock on return")
        }
        XCTAssertEqual(modes.locks.locks.count, 1, "returns never count as app moves")
    }

    // MARK: - I6 the mouse tap stops mid-drag

    func testMouseTapStoppingMidDragClearsTheHUD() {
        modes.setMode(.locked)
        place("2.3.1")
        let z1 = r.expected("2.3.1")
        modes.drag.handle(.down(Point(x: z1.midX, y: z1.minY + 10), at: 0))
        w.frame = Rect(x: z1.x + 300, y: z1.y + 200, width: z1.width, height: z1.height)
        modes.drag.handle(.dragged(Point(x: 900, y: 500), at: 50))
        XCTAssertEqual(overlay.events.last.map { if case .show = $0 { return true }; return false }, true)
        modes.mouseStopped()
        XCTAssertEqual(overlay.events.last, .hide, "the 「Locked」 HUD goes")
        XCTAssertFalse(modes.drag.isMouseDown)
        r.sched.runAll()
        // the next drag works
        w.frame = z1
        modes.drag.handle(.down(Point(x: z1.midX, y: z1.minY + 10), at: 1000))
        XCTAssertNotNil(modes.drag.pressedWindow, "a new press is seen (no drag left active)")
    }

    func testModeChangeMidDragCancelsThePreview() {
        modes.setMode(.magnet)
        place("2.3.1")
        let z1 = r.expected("2.3.1")
        modes.drag.handle(.down(Point(x: z1.midX, y: z1.minY + 10), at: 0))
        w.frame = Rect(x: 1000, y: 600, width: z1.width, height: z1.height)
        modes.drag.handle(.dragged(Point(x: 1400, y: 800), at: 50))
        XCTAssertNotNil(overlay.lastScene, "zone preview shown")
        modes.setMode(.normal)
        XCTAssertEqual(overlay.events.last, .hide, "the preview goes with the magnet mode")
        modes.drag.handle(.up(Point(x: 1400, y: 800), shift: false, at: 100))
        r.sched.runAll()
        XCTAssertEqual(w.frame, Rect(x: 1000, y: 600, width: z1.width, height: z1.height), "no drop in normal mode")
        modes.setMode(.magnet)
        place("2.3.1")
        modes.drag.handle(.down(Point(x: z1.midX, y: z1.minY + 10), at: 2000))
        XCTAssertNotNil(modes.drag.pressedWindow, "the next drag works")
    }

    // MARK: - minors: state files · AX refcon

    func testCorruptLockFileIsKeptAsideAndLogged() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("{not json".utf8).write(to: locksURL)
        let store = LockStore(url: locksURL)
        XCTAssertTrue(store.isEmpty)
        XCTAssertNotNil(store.loadProblem)
        let aside = locksURL.appendingPathExtension("corrupt")
        XCTAssertEqual(try String(contentsOf: aside, encoding: .utf8), "{not json", "the unreadable file is kept as .corrupt")
        XCTAssertFalse(FileManager.default.fileExists(atPath: locksURL.path))
        let logDir = dir.appendingPathComponent("log")
        let log = AppLog(directory: logDir, build: "test")
        r.service.log = log
        modes.locks = store
        modes.apply()
        modes.apply()
        let text = try String(contentsOf: log.url, encoding: .utf8)
        XCTAssertEqual(text.components(separatedBy: "ZE404").count - 1, 1, "logged once: \(text)")
        XCTAssertFalse(text.contains(dir.path), "no path in the log line")
    }

    func testSaveErrorIsLoggedOnce() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let blocker = dir.appendingPathComponent("blocker")
        try Data().write(to: blocker)  // a file where the folder should be
        let log = AppLog(directory: dir.appendingPathComponent("log"), build: "test")
        r.service.log = log
        modes.locks = LockStore(url: blocker.appendingPathComponent("locks.json"))
        modes.setMode(.locked)
        place("2.3.1")
        place("2.3.4")
        XCTAssertNotNil(modes.locks.saveError)
        let text = try String(contentsOf: log.url, encoding: .utf8)
        XCTAssertEqual(text.components(separatedBy: "ZE405").count - 1, 1, text)
    }

    func testRefconOfAnEndedWatchFindsNothing() {
        let registry = AXWindowWatcher.Registry()
        var changes = 0, destroyed = 0
        let id = registry.add(change: { changes += 1 }, destroyed: { destroyed += 1 })
        let refcon = AXWindowWatcher.Registry.refcon(id)
        XCTAssertEqual(AXWindowWatcher.Registry.id(refcon), id, "the refcon is the number, not an object pointer")
        XCTAssertTrue(registry.deliver(id, destroyed: false))
        XCTAssertTrue(registry.deliver(id, destroyed: true))
        registry.remove(id)
        XCTAssertFalse(registry.deliver(id, destroyed: false), "a notification queued after the watch ended is ignored")
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(destroyed, 1)
        XCTAssertEqual(registry.count, 0)
    }
}
