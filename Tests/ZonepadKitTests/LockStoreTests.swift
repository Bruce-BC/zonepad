import XCTest
import ZonepadCore
@testable import ZonepadKit

/// spec §23.3 ZP-82: `locks.json` — kept over a restart, no titles, pid + frame identity.
final class LockStoreTests: XCTestCase {
    var dir: URL!
    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("zp-locks-\(UUID().uuidString)")
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    let f1 = Rect(x: 0, y: 25, width: 960, height: 528)
    let f2 = Rect(x: 960, y: 25, width: 960, height: 528)

    func testKeptOverRestart() throws {
        let url = dir.appendingPathComponent("locks.json")
        let a = LockStore(url: url)
        a.lock(pid: 42, frame: f1, display: "M")
        a.lock(pid: 43, frame: f2, display: "B")
        let b = LockStore(url: url)
        XCTAssertEqual(b.locks, a.locks)
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        XCTAssertEqual((attrs[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(text.contains("title"), "never a window title")
    }

    func testNearMatchAndReplace() {
        let s = LockStore()
        s.lock(pid: 42, frame: f1, display: "M")
        XCTAssertNotNil(s.lock(pid: 42, near: Rect(x: 2, y: 27, width: 958, height: 526)), "within the pin tolerance")
        XCTAssertNil(s.lock(pid: 43, near: f1), "another app")
        s.lock(pid: 42, frame: f2, display: "M", replacing: f1)
        XCTAssertEqual(s.locks.map(\.frame), [f2], "moved, not added")
        XCTAssertTrue(s.remove(pid: 42, near: f2))
        XCTAssertFalse(s.remove(pid: 42, near: f2))
    }

    func testPruneDropsDetachedMonitorsAndQuitApps() {
        let s = LockStore()
        s.lock(pid: 42, frame: f1, display: "M")
        s.lock(pid: 43, frame: f2, display: "B")
        s.lock(pid: 44, frame: f1, display: "B")
        s.prune(connected: ["B"], isRunning: { $0 != 44 })
        XCTAssertEqual(s.locks.map(\.pid), [43])
        s.removeAll(displays: ["B"])
        XCTAssertTrue(s.isEmpty)
    }

    func testUnreadableFileStartsEmpty() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("locks.json")
        try Data("not json".utf8).write(to: url)
        XCTAssertTrue(LockStore(url: url).isEmpty)
    }
}
