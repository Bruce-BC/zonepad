import XCTest
import ZonepadCore
@testable import ZonepadKit

/// Spec §21.3 ZP-72: `running.json` left behind = the previous run ended abnormally (ZE901).
final class RunMarkerTests: XCTestCase {
    var root: URL!
    override func setUp() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("zonepad-marker-\(UUID().uuidString)", isDirectory: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    func marker() -> RunMarker {
        RunMarker(directory: root.appendingPathComponent("Application Support/Zonepad"),
                  diagnostics: root.appendingPathComponent("DiagnosticReports"))
    }

    func ips(_ name: String, modified: Date) throws -> URL {
        let dir = root.appendingPathComponent("DiagnosticReports")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let u = dir.appendingPathComponent(name)
        try Data("{}".utf8).write(to: u)
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: u.path)
        return u
    }

    func testCleanEndReportsClean() {
        let m = marker()
        XCTAssertEqual(m.begin(build: "aaa", now: Date()), .clean, "first run")
        XCTAssertTrue(FileManager.default.fileExists(atPath: m.url.path))
        m.endCleanly()
        XCTAssertFalse(FileManager.default.fileExists(atPath: m.url.path))
        let next = marker()
        XCTAssertEqual(next.begin(build: "bbb", now: Date()), .clean)
        XCTAssertEqual(next.previous?.doctorLine, "last_exit: clean")
    }

    func testLeftoverMarkerReportsAbnormalWithCrashReports() throws {
        let started = Date(timeIntervalSince1970: 1_800_000_000)
        _ = marker().begin(build: "aaa", now: started, pid: 4242)  // never ended: killed
        let older = try ips("zonepad-2027-01-14-000000.ips", modified: started.addingTimeInterval(-3_600))
        let newer = try ips("Zonepad-2027-01-15-101010.ips", modified: started.addingTimeInterval(60))
        _ = try ips("Safari-2027-01-15-101010.ips", modified: started.addingTimeInterval(60))
        _ = try ips("zonepad-notes.txt", modified: started.addingTimeInterval(60))
        let m = marker()
        XCTAssertEqual(m.peek(), m.peek(), "peek writes nothing")
        let previous = m.begin(build: "bbb", now: started.addingTimeInterval(120))
        guard case .abnormal(let s, let build, let reports) = previous else { return XCTFail("\(previous)") }
        XCTAssertEqual(s.timeIntervalSince1970, started.timeIntervalSince1970, accuracy: 1)
        XCTAssertEqual(build, "aaa")
        XCTAssertEqual(reports.map(\.lastPathComponent), [newer.lastPathComponent])
        XCTAssertFalse(reports.contains(older))
        XCTAssertTrue(previous.doctorLine.hasPrefix("last_exit: abnormal "), previous.doctorLine)
        XCTAssertTrue(previous.doctorLine.hasSuffix("(ZE901, crash report: found)"), previous.doctorLine)
        // this run wrote its own marker; a normal quit of this run makes the next one clean
        m.endCleanly()
        XCTAssertEqual(marker().begin(build: "ccc", now: Date()), .clean)
        // no crash report: `none`
        XCTAssertTrue(PreviousRun.abnormal(startedAt: started, build: "x", crashReports: []).doctorLine
                        .hasSuffix("(ZE901, crash report: none)"))
    }
}
