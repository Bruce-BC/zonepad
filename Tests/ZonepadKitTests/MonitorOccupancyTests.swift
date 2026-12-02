import XCTest
import ZonepadCore
@testable import ZonepadKit

/// Spec §16.12 빈 모니터 판정: a window (or pinned zone) covering more than 10 % of a display's visible area occupies it.
final class MonitorOccupancyTests: XCTestCase {
    let a = DisplayInfo(id: "A", frame: Rect(x: 0, y: 0, width: 1000, height: 1000),
                        visibleFrame: Rect(x: 0, y: 0, width: 1000, height: 1000))
    let b = DisplayInfo(id: "B", frame: Rect(x: 1000, y: 0, width: 1000, height: 1000),
                        visibleFrame: Rect(x: 1000, y: 0, width: 1000, height: 1000))
    let c = DisplayInfo(id: "C", frame: Rect(x: 2000, y: 0, width: 1000, height: 1000),
                        visibleFrame: Rect(x: 2000, y: 0, width: 1000, height: 1000))

    func window(_ id: Int, _ frame: Rect, pid: Int32 = 200) -> WindowSnapshot {
        WindowSnapshot(id: id, pid: pid, app: "App", title: "", frame: frame)
    }

    func testOccupancyThreshold() {
        let nine = window(1, Rect(x: 0, y: 0, width: 300, height: 300))      // 9 %
        let eleven = window(2, Rect(x: 1000, y: 0, width: 332, height: 332))  // 11.02 %
        XCTAssertEqual(MonitorOccupancy.emptyMonitors(displays: [a, b], windows: [nine, eleven], pinned: [],
                                                      target: nil), [1])
        XCTAssertEqual(MonitorOccupancy.emptyMonitor(displays: [a, b], windows: [nine, eleven], pinned: [],
                                                     target: nil, currentIndex: nil), 1)
        // a window straddling two displays counts only its overlap with each
        let straddle = window(3, Rect(x: 900, y: 0, width: 200, height: 1000))  // 10 % of each: not more than 10 %
        XCTAssertEqual(MonitorOccupancy.emptyMonitors(displays: [a, b], windows: [straddle], pinned: [], target: nil), [1, 2])
        let both = [window(4, Rect(x: 0, y: 0, width: 500, height: 500)), eleven]
        XCTAssertNil(MonitorOccupancy.emptyMonitor(displays: [a, b], windows: both, pinned: [], target: nil, currentIndex: nil))
    }

    func testOccupancyIgnoresTarget() {
        let target = window(-1, Rect(x: 100, y: 100, width: 800, height: 800), pid: 100)
        let same = window(7, Rect(x: 101, y: 100, width: 800, height: 800), pid: 100)  // the target as the window list sees it
        let other = window(8, Rect(x: 1000, y: 0, width: 800, height: 800))
        // only the target's own monitor is empty: it is chosen (placement stays on that monitor)
        XCTAssertEqual(MonitorOccupancy.emptyMonitor(displays: [a, b], windows: [same, other], pinned: [],
                                                     target: target, currentIndex: 1), 1)
        // another window of the same app elsewhere still counts
        let sibling = window(9, Rect(x: 100, y: 100, width: 400, height: 400), pid: 100)
        XCTAssertNil(MonitorOccupancy.emptyMonitor(displays: [a, b], windows: [same, sibling, other], pinned: [],
                                                   target: target, currentIndex: 1))
    }

    func testPinnedZoneOccupies() {
        let pin = Rect(x: 0, y: 0, width: 500, height: 1000)
        XCTAssertEqual(MonitorOccupancy.emptyMonitor(displays: [a, b], windows: [], pinned: [pin],
                                                     target: nil, currentIndex: nil), 2)
    }

    func testPreferOtherThanCurrent() {
        XCTAssertEqual(MonitorOccupancy.emptyMonitor(displays: [a, b], windows: [], pinned: [], target: nil, currentIndex: 1), 2)
        XCTAssertEqual(MonitorOccupancy.emptyMonitor(displays: [a, b], windows: [], pinned: [], target: nil, currentIndex: 2), 1)
        XCTAssertEqual(MonitorOccupancy.emptyMonitor(displays: [a, b], windows: [], pinned: [], target: nil, currentIndex: nil), 1)
        XCTAssertEqual(MonitorOccupancy.emptyMonitor(displays: [a, b, c], windows: [], pinned: [], target: nil, currentIndex: 1), 2)
        XCTAssertEqual(MonitorOccupancy.emptyMonitor(displays: [a, b, c], windows: [window(1, b.visibleFrame)], pinned: [],
                                                     target: nil, currentIndex: 1), 3)
    }
}
