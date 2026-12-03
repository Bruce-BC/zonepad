import AppKit
import XCTest
import ZonepadCore
@testable import ZonepadKit

/// spec §25.4 ZP-93 helper: `zonepad debug qc-windows` — the test windows (offscreen here, never ordered front) and
/// the runner (fakes). Running it on screen is the user's step after install.
final class QCWindowsTests: XCTestCase {
    // MARK: - the windows

    private func window(_ kind: QCKind) -> (QCTestWindow, ManualScheduler) {
        let s = ManualScheduler()
        let w = QCTestWindow.make(kind, origin: NSPoint(x: 40, y: 40))
        w.after = { s.schedule($0, $1) }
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
        XCTAssertEqual(w.minSize, NSSize(width: QCCheck.minSize.width, height: QCCheck.minSize.height))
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

    // MARK: - the runner

    final class RunRig {
        let sched = ManualScheduler()
        var windows: [Int32: FakeWindow] = [:]
        var launched: [QCKind] = []
        var terminated: [Int32] = []
        var placed: [ZoneAddress] = []
        var missing: Set<QCKind> = []
        /// What a placement does to a window of each kind (the target is 0,25 720x437 for every address here).
        let target = Rect(x: 0, y: 25, width: 720, height: 437)

        func runner() -> QCRunner {
            let r = QCRunner()
            var nextPid: Int32 = 500
            r.launch = { kind in
                self.launched.append(kind)
                nextPid += 1
                let pid = nextPid
                if !self.missing.contains(kind) {
                    let w = FakeWindow(frame: Rect(x: 40, y: 40, width: QCHost.size.width, height: QCHost.size.height), pid: pid)
                    w.isResizable = kind != .fixed
                    self.windows[pid] = w
                }
                return QCRunner.Helper(pid: pid, kind: kind, terminate: { self.terminated.append(pid) })
            }
            r.findWindow = { self.windows[$0] }
            r.place = { address, window in
                let w = window as! FakeWindow
                self.placed.append(address)
                guard w.isResizable else {
                    w.frame = Rect(x: self.target.x, y: self.target.y, width: w.frame!.width, height: w.frame!.height)
                    return .movedOnly(w.frame!)
                }
                w.frame = self.target
                return .placed(self.target)
            }
            r.schedule = { self.sched.schedule($0, $1) }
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
