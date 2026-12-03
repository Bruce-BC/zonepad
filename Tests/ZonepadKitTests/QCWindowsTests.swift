import AppKit
import XCTest
import ZonepadCore
@testable import ZonepadKit

/// spec §25.4 ZP-93 helper: `zonepad debug qc-windows` — the test windows (offscreen here, never ordered front) and
/// the runner (fakes). Running it on screen is the user's step after install.
final class QCWindowsTests: XCTestCase {
    // MARK: - the windows

    private var hits: [String] = []

    private func window(_ kind: QCKind) -> (QCTestWindow, ManualScheduler) {
        let s = ManualScheduler()
        let w = QCTestWindow.make(kind, origin: NSPoint(x: 40, y: 40), minSize: NSSize(width: 900, height: 700))
        w.after = { s.schedule($0, $1) }
        w.onHit = { [unowned self] in self.hits.append($0) }
        addTeardownBlock { w.close() }
        return (w, s)
    }

    func testEachKindStartsAtTheHostSizeWithItsTitle() {
        for kind in QCKind.allCases {
            let (w, _) = window(kind)
            XCTAssertEqual(w.frame.size, NSSize(width: QCHost.size.width, height: QCHost.size.height), kind.rawValue)
            XCTAssertEqual(w.title, "zonepad QC \(kind.rawValue)")
            XCTAssertFalse(w.isVisible, "never shown in tests")
        }
    }

    func testFixedCannotBeResized() {
        let (w, _) = window(.fixed)
        XCTAssertFalse(w.styleMask.contains(.resizable))
        XCTAssertTrue(window(.free).0.styleMask.contains(.resizable))
    }

    func testMinStopsAtItsMinimum() {
        let (w, _) = window(.minSize)
        XCTAssertEqual(w.minSize, NSSize(width: 900, height: 700))
        w.setFrame(NSRect(x: 0, y: 0, width: 720, height: 437), display: false)
        XCTAssertEqual(w.frame.size, NSSize(width: 900, height: 700))
        w.setFrame(NSRect(x: 0, y: 0, width: 1000, height: 800), display: false)
        XCTAssertEqual(w.frame.size, NSSize(width: 1000, height: 800))
    }

    func testCellsSnapToWholeCells() {
        let (w, _) = window(.cells)
        w.setFrame(NSRect(x: 10, y: 20, width: 725, height: 440), display: false)
        XCTAssertEqual(w.frame, NSRect(x: 10, y: 20, width: 720, height: 432))  // 80 × 9, 24 × 18
    }

    func testAsyncAppliesItsFrameAMomentLater() {
        let (w, s) = window(.async)
        let before = w.frame
        w.setFrame(NSRect(x: 100, y: 120, width: 640, height: 480), display: false)
        XCTAssertEqual(w.frame, before, "nothing at once")
        XCTAssertEqual(s.pending.first?.delay, QCCheck.asyncDelay)
        s.runAll()
        XCTAssertEqual(w.frame, NSRect(x: 100, y: 120, width: 640, height: 480))
        w.setFrameOrigin(NSPoint(x: 300, y: 310))
        XCTAssertEqual(w.frame.origin, NSPoint(x: 100, y: 120))
        s.runAll()
        XCTAssertEqual(w.frame.origin, NSPoint(x: 300, y: 310))
    }

    /// Review I1: every request through an override is reported (the helper prints it); setting up is not.
    func testOverridesReportEachRequest() {
        let (w, s) = window(.async)
        XCTAssertEqual(hits, [], "making the window is no request")
        w.setFrame(NSRect(x: 0, y: 0, width: 600, height: 500), display: false)
        w.setFrameOrigin(NSPoint(x: 5, y: 5))
        s.runAll()
        XCTAssertEqual(hits, ["setFrame", "setFrameOrigin"], "the delayed application itself is no new request")
        let (c, _) = window(.cells)
        c.setFrame(NSRect(x: 0, y: 0, width: 600, height: 500), display: false)
        XCTAssertEqual(hits.count, 3)
    }

    /// The `min` minimum is a share of the screen (0.6): above a quarter and a half of any monitor.
    func testMinSizeFollowsTheScreen() {
        let m = QCCheck.minSize(visibleWidth: 2560, visibleHeight: 1415)
        XCTAssertEqual(m.width, 1536); XCTAssertEqual(m.height, 849)
        XCTAssertGreaterThan(m.width, 2560 / 2); XCTAssertGreaterThan(m.height, 1415 / 2)
        let target = Rect(x: 0, y: 25, width: 1280, height: 707)
        XCTAssertEqual(QCCheck.expected(.minSize, target: target, size: (500, 400), minSize: m),
                       Rect(x: 0, y: 25, width: 1536, height: 849))
    }

    /// The helper's stdout: `min W H` once, `hit …` per request; split lines are joined.
    func testHelperOutputIsCounted() {
        let o = HelperOutput()
        o.add(Data("min 1536 849\nhit setF".utf8))
        XCTAssertEqual(o.hits, 0)
        o.add(Data("rame\nhit setFrameOrigin\nother\n".utf8))
        XCTAssertEqual(o.hits, 2)
        XCTAssertEqual(o.minSize?.width, 1536); XCTAssertEqual(o.minSize?.height, 849)
    }

    /// Fix round 2 N5: at the helper's end of output the reader stops (no handler left to be called again and again).
    func testReaderStopsAtEndOfOutput() {
        let o = HelperOutput(), pipe = Pipe()
        pipe.fileHandleForReading.readabilityHandler = o.reader
        pipe.fileHandleForWriting.write(Data("hit setFrame\n".utf8))
        try? pipe.fileHandleForWriting.close()
        let until = Date().addingTimeInterval(3)
        while pipe.fileHandleForReading.readabilityHandler != nil, Date() < until { usleep(10_000) }
        XCTAssertNil(pipe.fileHandleForReading.readabilityHandler)
        XCTAssertEqual(o.hits, 1)
    }

    // MARK: - the runner

    final class RunRig {
        let sched = ManualScheduler()
        var windows: [Int32: FakeWindow] = [:]
        var launched: [QCKind] = []
        var kindOf: [Int32: QCKind] = [:]
        var terminated: [Int32] = []
        var placed: [ZoneAddress] = []
        var missing: Set<QCKind> = []
        /// Requests through each helper window's override (a fake place counts one unless `bypassed`).
        var hits: [Int32: Int] = [:]
        var bypassed: Set<QCKind> = []
        var gone: [Int32] = []
        /// What a placement does to a window of each kind (the target is 0,25 720x437 for every address here).
        let target = Rect(x: 0, y: 25, width: 720, height: 437)

        func runner() -> QCRunner {
            let r = QCRunner()
            var nextPid: Int32 = 500
            r.launch = { kind in
                self.launched.append(kind)
                nextPid += 1
                let pid = nextPid
                self.kindOf[pid] = kind
                if !self.missing.contains(kind) {
                    let w = FakeWindow(frame: Rect(x: 40, y: 40, width: QCHost.size.width, height: QCHost.size.height), pid: pid)
                    w.isResizable = kind != .fixed
                    self.windows[pid] = w
                }
                return QCRunner.Helper(pid: pid, kind: kind, hits: { self.hits[pid] ?? 0 }, minSize: { (300, 200) },
                                       terminate: { self.terminated.append(pid) })
            }
            r.findWindow = { self.windows[$0] }
            r.place = { address, window in
                let w = window as! FakeWindow
                self.placed.append(address)
                if let kind = self.kindOf[w.pid], !self.bypassed.contains(kind) { self.hits[w.pid, default: 0] += 1 }
                guard w.isResizable else {
                    w.frame = Rect(x: self.target.x, y: self.target.y, width: w.frame!.width, height: w.frame!.height)
                    return .movedOnly(w.frame!)
                }
                w.frame = self.target
                return .placed(self.target)
            }
            r.schedule = { self.sched.schedule($0, $1) }
            r.helperGone = { self.gone.append($0) }
            return r
        }
    }

    func testRunsEveryAddressForEachKindAndClosesEachHelper() {
        let rig = RunRig()
        var results: [QCResult]?
        rig.runner().run([.free, .fixed]) { results = $0 }
        rig.sched.runAll()
        let r = try! XCTUnwrap(results)
        XCTAssertEqual(r.count, 2 * QCCheck.addresses.count)
        XCTAssertTrue(r.allSatisfy(\.passed), QCCheck.report(r))
        XCTAssertEqual(rig.launched, [.free, .fixed])
        XCTAssertEqual(rig.terminated, [501, 502], "each helper closes before the next starts")
        XCTAssertEqual(rig.gone, [501, 502], "its locks and pins go with it")
        XCTAssertEqual(rig.placed, (QCCheck.addresses + QCCheck.addresses).map { ZoneAddress.parse($0)! })
        // the fixed window keeps its size: expected = the target's origin with its own size
        let fixed = r.first { $0.kind == .fixed }!
        XCTAssertEqual(fixed.actual?.width, QCHost.size.width)
    }

    func testAWindowThatNeverShowsFailsItsRowsAndTheRunGoesOn() {
        let rig = RunRig()
        rig.missing = [.free]
        var results: [QCResult]?
        rig.runner().run([.free, .cells]) { results = $0 }
        rig.sched.runAll()
        let r = try! XCTUnwrap(results)
        XCTAssertEqual(r.filter { $0.kind == .free }.map(\.note), Array(repeating: "test window not found", count: QCCheck.addresses.count))
        XCTAssertTrue(r.filter { $0.kind == .cells }.allSatisfy(\.passed))
        XCTAssertEqual(rig.terminated.count, 2)
    }

    func testAFrameReadAfterTheSettleTimeCountsAndADriftFails() {
        let rig = RunRig()
        var results: [QCResult]?
        let runner = rig.runner()
        var reads = 0
        let place = runner.place
        runner.place = { address, window in
            let outcome = place(address, window)
            reads += 1
            if reads == 2 {  // something else moves the second placement's window before the read
                rig.sched.schedule(QCCheck.settle / 2) { (window as! FakeWindow).frame = Rect(x: 9, y: 25, width: 720, height: 437) }
            }
            return outcome
        }
        runner.run([.free]) { results = $0 }
        rig.sched.runAll()
        let r = try! XCTUnwrap(results)
        XCTAssertEqual(r.map(\.passed), [true, false, true, true])
        XCTAssertEqual(r[1].note, "off: origin")
    }

    /// Review I1: an imitating kind whose override no request went through has no verdict — FAIL, never a pass.
    func testAnImitationThatNeverRanFails() {
        let rig = RunRig()
        rig.bypassed = [.cells]
        var results: [QCResult]?
        rig.runner().run([.free, .cells]) { results = $0 }
        rig.sched.runAll()
        let r = try! XCTUnwrap(results)
        XCTAssertTrue(r.filter { $0.kind == .free }.allSatisfy(\.passed), "free imitates nothing")
        XCTAssertEqual(r.filter { $0.kind == .cells }.map(\.note), Array(repeating: QCCheck.notExercised, count: 4))
        XCTAssertTrue(r.filter { $0.kind == .cells }.allSatisfy { !$0.passed })
        XCTAssertTrue(QCCheck.report(r).contains("FAIL cells 0.3.1   target 0,25 720x437 actual 0,25 720x437 not exercised"))
    }

    /// Review I2: the run goes through the real placement path, then puts the user's recent splits back (`tab`, the
    /// magnet base split); the helper's pins and locks go when it closes.
    func testRunKeepsTheRecentSplitsAndLeavesNoPinOrLock() {
        let r = Rig()
        r.service.modes.isRunning = { _ in true }
        r.service.modes.setMode(.locked)
        let user = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300), pid: 42)
        r.ax.add(id: 1, user)
        _ = r.service.place(.parse("1.q.1")!, window: user)  // the user's own last split: sixths on monitor 1
        r.sched.runAll()
        let before = r.service.recent.state()
        let locksBefore = r.service.modes.locks.locks.count
        let helperWindow = FakeWindow(frame: Rect(x: 40, y: 40, width: 500, height: 400), pid: 777)
        r.ax.add(id: 2, helperWindow)
        let runner = QCRunner()
        runner.launch = { kind in QCRunner.Helper(pid: 777, kind: kind, terminate: { r.ax.windows.removeAll { $0.window === helperWindow } }) }
        runner.findWindow = { pid in pid == 777 ? helperWindow : nil }
        runner.place = { address, window in r.service.place(address, window: window) }
        runner.schedule = { r.sched.schedule($0, $1) }
        var lockedWhileOpen = false
        runner.helperStarted = { pid in r.service.unrecordedPIDs.insert(pid) }  // as the app wires it
        runner.helperGone = { pid in
            lockedWhileOpen = r.service.modes.locks.locks.contains { $0.pid == pid }
            r.service.unrecordedPIDs.remove(pid)
            r.service.appTerminated(pid: pid)
        }
        runner.addresses = ["1.3.1", "1.2.2"]
        var results: [QCResult]?
        runner.run([.free]) { results = $0 }
        r.sched.runAll()
        XCTAssertEqual(results?.map(\.passed), [true, true])
        XCTAssertNotEqual(before, RecentPresets().state(), "there was something to keep")
        XCTAssertEqual(r.service.recent.state(), before, "tab and the magnet base split as before the run")
        XCTAssertTrue(r.service.unrecordedPIDs.isEmpty)
        XCTAssertTrue(lockedWhileOpen, "locked mode locked the test window while it was open")
        XCTAssertEqual(r.service.modes.locks.locks.count, locksBefore, "the helper's locks went with it")
        XCTAssertFalse(r.service.modes.locks.locks.contains { $0.pid == 777 })
        XCTAssertFalse(r.service.pinnedFrames(excludingPid: nil, excludingFrame: nil).contains(helperWindow.frame!),
                       "its pin is not alive without its window")
    }

    /// Fix round 2 N2: a placement the user makes while the run goes on stays the recent split (only the test
    /// window's placements are left out).
    func testUserPlacementDuringTheRunIsKept() {
        let r = Rig()
        let user = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300), pid: 42)
        r.ax.add(id: 1, user)
        let helperWindow = FakeWindow(frame: Rect(x: 40, y: 40, width: 500, height: 400), pid: 777)
        r.ax.add(id: 2, helperWindow)
        let runner = QCRunner()
        runner.launch = { kind in QCRunner.Helper(pid: 777, kind: kind, terminate: {}) }
        runner.findWindow = { pid in pid == 777 ? helperWindow : nil }
        runner.place = { address, window in r.service.place(address, window: window) }
        runner.schedule = { r.sched.schedule($0, $1) }
        runner.helperStarted = { pid in r.service.unrecordedPIDs.insert(pid) }
        runner.helperGone = { pid in r.service.unrecordedPIDs.remove(pid) }
        runner.addresses = ["1.3.1", "1.2.2"]
        runner.run([.free]) { _ in }
        r.sched.schedule(0.5) { _ = r.service.place(.parse("1.q.1")!, window: user) }  // mid-run
        r.sched.runAll()
        let ids = r.service.orderedDisplays().map(\.id)
        XCTAssertEqual(r.service.recent.snapshot(orderedDisplayIDs: ids).last, .q, "the user's split, not the run's")
        XCTAssertEqual(r.service.recent.snapshot(orderedDisplayIDs: ids).byIndex[1], .q)
    }

    func testHandlerRoutesQCWindowsAndRepliesLater() {
        let r = Rig()
        var finish: ((ZonepadResponse) -> Void)?
        var asked: [QCKind] = []
        let h = r.handler()
        h.qcWindows = { kinds, done in asked = kinds; finish = done }
        var replies: [ZonepadResponse] = []
        XCTAssertTrue(CommandHandler.repliesLater(.debugQCWindows([.free])))
        h.handle(.debugQCWindows([.cells, .async]), reply: { replies.append($0) })
        XCTAssertEqual(asked, [.cells, .async])
        XCTAssertTrue(replies.isEmpty)
        finish?(ZonepadResponse(ok: true, message: "qc-windows: 8/8 passed"))
        XCTAssertEqual(replies.map(\.message), ["qc-windows: 8/8 passed"])
        // not wired (another process), or no Accessibility permission: an answer, never a hang
        h.qcWindows = nil
        h.handle(.debugQCWindows([.free]), reply: { replies.append($0) })
        XCTAssertEqual(replies.last?.message, "qc-windows needs the running app")
        XCTAssertFalse(h.handle(.debugQCWindows([.free])).ok)
        h.qcWindows = { _, _ in XCTFail("not without permission") }
        r.ax.trusted = false
        h.handle(.debugQCWindows([.free]), reply: { replies.append($0) })
        XCTAssertEqual(replies.last?.code, ErrorCode.ze101.rawValue)
    }
}
