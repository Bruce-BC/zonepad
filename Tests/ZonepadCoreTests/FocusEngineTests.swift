import XCTest
@testable import ZonepadCore

final class FocusEngineTests: XCTestCase {
    func win(_ id: Int, _ x: Double, _ y: Double, _ w: Double = 959, _ h: Double = 1080) -> WindowSnapshot {
        WindowSnapshot(id: id, pid: 1, app: "A", title: "t", frame: Rect(x: x, y: y, width: w, height: h))
    }

    func testFocusPicksNearestInDirectionAcrossMonitors() {
        let cur = Rect(x: 0, y: 0, width: 960, height: 1080)
        let c = [win(1, 961, 0), win(2, 2000, 0), win(3, -1920, 0)]
        XCTAssertEqual(FocusEngine.best(from: cur, direction: .east, candidates: c)?.id, 1)
        XCTAssertEqual(FocusEngine.best(from: cur, direction: .west, candidates: c)?.id, 3)
        XCTAssertNil(FocusEngine.best(from: cur, direction: .north, candidates: c))
    }

    func testFocusPrefersOverlapOnPerpendicularAxis() {
        let cur = Rect(x: 0, y: 0, width: 960, height: 500)
        // near east window sits fully below (no vertical overlap); farther one overlaps the row.
        let c = [win(1, 961, 600, 400, 400), win(2, 1800, 0, 400, 500)]
        XCTAssertEqual(FocusEngine.best(from: cur, direction: .east, candidates: c)?.id, 2)
    }

    func testFocusSouthAndTieByID() {
        let cur = Rect(x: 0, y: 0, width: 500, height: 500)
        let c = [win(9, 0, 600, 500, 400), win(4, 0, 600, 500, 400)]
        XCTAssertEqual(FocusEngine.best(from: cur, direction: .south, candidates: c)?.id, 4)
    }
}
