import Foundation
import XCTest
import ZonepadCore
@testable import ZonepadKit

final class RecentPresetsTests: XCTestCase {
    func testRecentPresetsSnapshotByDisplayOrder() {
        let r = RecentPresets()
        let empty = r.snapshot(orderedDisplayIDs: ["L", "M", "B"])
        XCTAssertEqual(empty.byIndex, [:])
        XCTAssertNil(empty.last)
        r.record(preset: .q, displayID: "M")
        r.record(preset: .three, displayID: "L")
        r.record(preset: .w, displayID: "M")  // the latest placement on a display wins
        let s = r.snapshot(orderedDisplayIDs: ["L", "M", "B"])
        XCTAssertEqual(s.byIndex, [1: .three, 2: .w])
        XCTAssertEqual(s.last, .w)
        // indices follow the order given; a display not listed (unplugged) drops out, its record stays
        let unplugged = r.snapshot(orderedDisplayIDs: ["M", "B"])
        XCTAssertEqual(unplugged.byIndex, [1: .w])
        XCTAssertEqual(unplugged.last, .w)
        XCTAssertEqual(r.snapshot(orderedDisplayIDs: ["B", "L", "M"]).byIndex, [2: .three, 3: .w])
    }

    func testRecordAndSnapshotFromManyThreads() {
        let r = RecentPresets()
        let keys = PresetKey.allCases
        DispatchQueue.concurrentPerform(iterations: 2000) { i in
            if i % 2 == 0 {
                r.record(preset: keys[i % keys.count], displayID: "D\(i % 3)")
            } else {
                _ = r.snapshot(orderedDisplayIDs: ["D0", "D1", "D2"])
            }
        }
        XCTAssertEqual(r.snapshot(orderedDisplayIDs: ["D0", "D1", "D2"]).byIndex.count, 3)
    }
}
