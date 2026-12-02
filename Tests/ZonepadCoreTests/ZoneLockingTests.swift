import XCTest
@testable import ZonepadCore

final class ZoneLockingTests: XCTestCase {
    let zone = Rect(x: 0, y: 0, width: 100, height: 100)

    func testZoneFullyInsidePinnedIsLocked() {
        XCTAssertEqual(ZoneLocking.locked(zoneFrames: [1: zone], pinned: [Rect(x: -10, y: -10, width: 200, height: 200)]), [1])
    }
    func testOverlapExactlyTenPercentIsNotLocked() {
        XCTAssertEqual(ZoneLocking.locked(zoneFrames: [1: zone], pinned: [Rect(x: 90, y: 0, width: 50, height: 100)]), [])
    }
    func testOverlapElevenPercentIsLocked() {
        XCTAssertEqual(ZoneLocking.locked(zoneFrames: [1: zone], pinned: [Rect(x: 89, y: 0, width: 50, height: 100)]), [1])
    }
    func testDisjointIsNotLocked() {
        XCTAssertEqual(ZoneLocking.locked(zoneFrames: [1: zone], pinned: [Rect(x: 300, y: 300, width: 50, height: 50)]), [])
    }
    func testAdjacentSharingAnEdgeIsNotLocked() {
        XCTAssertEqual(ZoneLocking.locked(zoneFrames: [1: zone], pinned: [Rect(x: 100, y: 0, width: 100, height: 100)]), [])
    }
    func testEmptyPinnedLocksNothing() {
        XCTAssertEqual(ZoneLocking.locked(zoneFrames: [1: zone, 2: Rect(x: 100, y: 0, width: 100, height: 100)], pinned: []), [])
    }
    func testOnlyZonesOverlappingAPinAreLocked() {
        // quarters of a 200×200 screen; a pin over the left half locks zones 1 and 3
        let frames: [Int: Rect] = [1: Rect(x: 0, y: 0, width: 100, height: 100), 2: Rect(x: 100, y: 0, width: 100, height: 100),
                                   3: Rect(x: 0, y: 100, width: 100, height: 100), 4: Rect(x: 100, y: 100, width: 100, height: 100)]
        XCTAssertEqual(ZoneLocking.locked(zoneFrames: frames, pinned: [Rect(x: 0, y: 0, width: 101, height: 200)]), [1, 3])
    }
}
