import XCTest
import ZonepadCore
@testable import ZonepadKit

final class PinStoreTests: XCTestCase {
    let f = Rect(x: 100, y: 100, width: 400, height: 300)
    func snap(_ pid: Int32, _ r: Rect) -> WindowSnapshot { WindowSnapshot(id: 1, pid: pid, app: "A", title: "t", frame: r) }
    func shifted(_ r: Rect, _ dx: Double) -> Rect { Rect(x: r.x + dx, y: r.y, width: r.width, height: r.height) }

    func testPinnedFramesDropClosedOrMovedWindows() {
        let p = PinStore(); p.record(pid: 1, frame: f)
        XCTAssertEqual(p.pinnedFrames(windows: [snap(1, shifted(f, 3))], excludingPid: nil, excludingFrame: nil), [f], "3 px kept")
        XCTAssertEqual(p.pinnedFrames(windows: [snap(1, shifted(f, 5))], excludingPid: nil, excludingFrame: nil), [], "5 px dropped")
        XCTAssertEqual(p.pinnedFrames(windows: [snap(1, f)], excludingPid: nil, excludingFrame: nil), [], "stays dropped")
        p.record(pid: 2, frame: f)
        XCTAssertEqual(p.pinnedFrames(windows: [snap(1, f)], excludingPid: nil, excludingFrame: nil), [], "closed window")
    }

    func testExcludesTargetOwnPin() {
        let p = PinStore(); p.record(pid: 1, frame: f)
        let other = Rect(x: 600, y: 100, width: 300, height: 300); p.record(pid: 2, frame: other)
        let w = [snap(1, f), snap(2, other)]
        XCTAssertEqual(p.pinnedFrames(windows: w, excludingPid: 1, excludingFrame: shifted(f, 2)), [other])
        XCTAssertEqual(p.pinnedFrames(windows: w, excludingPid: 3, excludingFrame: f).count, 2)
    }

    func testRecordReplacesSameWindow() {
        let p = PinStore(); p.record(pid: 1, frame: f); p.record(pid: 1, frame: shifted(f, 2))
        XCTAssertEqual(p.count, 1)
        p.record(pid: 1, frame: shifted(f, 300)); XCTAssertEqual(p.count, 2)
    }

    func testOverrideBeatsConfig() {
        let p = PinStore(); var c = ZonepadConfiguration.defaults
        XCTAssertTrue(p.isEnabled(c))
        c.pinningEnabled = false
        XCTAssertFalse(p.isEnabled(c))
        p.enabledOverride = true; XCTAssertTrue(p.isEnabled(c))
        c.pinningEnabled = true; p.enabledOverride = false; XCTAssertFalse(p.isEnabled(c))
    }

    func testClear() {
        let p = PinStore(); p.record(pid: 1, frame: f); p.clear()
        XCTAssertEqual(p.pinnedFrames(windows: [snap(1, f)], excludingPid: nil, excludingFrame: nil), [])
    }

    /// Task 2 review M(1): an unsettled record adopts only a same-pid window near its planned frame.
    func testUnsettledAdoptsOnlyWithinRadius() {
        let p = PinStore(); p.record(pid: 1, frame: f, settled: false)
        let clamped = Rect(x: 100, y: 100, width: 480, height: 360)  // min-size clamp: centre moves 40/30 px
        XCTAssertEqual(p.pinnedFrames(windows: [snap(1, clamped)], excludingPid: nil, excludingFrame: nil), [clamped])
        let q = PinStore(); q.record(pid: 1, frame: f, settled: false)
        let far = Rect(x: 1200, y: 700, width: 400, height: 300)  // another window of the same app
        XCTAssertEqual(q.pinnedFrames(windows: [snap(1, far)], excludingPid: nil, excludingFrame: nil), [], "not adopted")
        XCTAssertEqual(q.count, 0)
    }

    /// Task 2 review M(4): two records that resolve to the same window count once.
    func testDuplicateRecordsCountOnce() {
        let p = PinStore()
        p.record(pid: 1, frame: f, settled: false)
        p.record(pid: 1, frame: shifted(f, 20), settled: false)  // 20 px apart: both kept as planned
        XCTAssertEqual(p.count, 2)
        let w = [snap(1, shifted(f, 10))]
        XCTAssertEqual(p.liveCount(windows: w), 1)
        XCTAssertEqual(p.pinnedFrames(windows: w, excludingPid: nil, excludingFrame: nil), [shifted(f, 10)])
        XCTAssertEqual(p.count, 1)
    }
}
