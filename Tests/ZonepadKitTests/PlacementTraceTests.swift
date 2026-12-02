import XCTest
import ZonepadCore
@testable import ZonepadKit

/// §16.19 ZP-48 step 0: the placement trace (diagnosis only — no correction).
final class PlacementTraceTests: XCTestCase {
    /// Rig with the trace on, writing into `lines` instead of ~/Library/Logs.
    final class Recorder { var lines: [String] = [] }

    func tracedRig(on: Bool) -> (Rig, Recorder) {
        var config = ZonepadConfiguration.defaults
        config.placementTrace = on
        let r = Rig(config: config)
        let rec = Recorder()
        r.service.trace = PlacementTrace(write: { rec.lines.append($0) },
                                         now: { Date(timeIntervalSince1970: 1_800_000_000.25) },
                                         appName: { _ in "Brave Browser" })
        return (r, rec)
    }

    func testTraceLineFormatNoTitle() {
        let line = PlacementTrace.line(time: Date(timeIntervalSince1970: 1_800_000_000.25), pid: 4242, app: "Brave Browser",
                                       placement: 3, event: "setFrame",
                                       frame: Rect(x: -1920, y: 25.5, width: 960, height: 527), detail: "moving=no")
        let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
        // ISO 8601 time with milliseconds first
        XCTAssertNotNil(PlacementTrace.isoFormatter.date(from: parts[0]), parts[0])
        XCTAssertTrue(parts[0].contains(".250"), parts[0])
        XCTAssertEqual(parts[1], "pid=4242 app=\"Brave Browser\" placement=3 event=setFrame frame=-1920,25.5,960x527 moving=no")
        XCTAssertFalse(line.contains("\n"))
        XCTAssertEqual(PlacementTrace.line(time: Date(timeIntervalSince1970: 0), pid: 1, app: "A", placement: 1,
                                           event: "reread", frame: nil, detail: nil).split(separator: " ").dropFirst().joined(separator: " "),
                       "pid=1 app=\"A\" placement=1 event=reread frame=none")

        // a whole traced placement never carries a window title (the AX side has none to give; snapshots do)
        let (r, rec) = tracedRig(on: true)
        let w = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300))
        r.ax.add(id: 7, app: "Brave Browser", w)  // snapshot title "t7"
        _ = r.service.place(.parse("2.3.1")!, window: w)
        r.sched.runAll()
        XCTAssertFalse(rec.lines.isEmpty)
        for l in rec.lines { XCTAssertFalse(l.contains("t7"), l); XCTAssertTrue(l.contains("app=\"Brave Browser\""), l) }
    }

    func testTraceOffWritesNothing() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zonepad-trace-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("placement.log")
        func run(on: Bool) {
            var config = ZonepadConfiguration.defaults
            config.placementTrace = on
            let r = Rig(config: config)
            r.service.trace = PlacementTrace(write: PlacementTrace.fileWriter(url: url), appName: { _ in "App" })
            let w = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300)); w.isFullScreen = true
            w.onExitFullScreen = { w.isFullScreen = false; w.frame = Rect(x: 200, y: 200, width: 800, height: 600) }
            _ = r.service.place(.parse("2.3.12")!, window: w)
            r.service.spaceDidChange()
            r.sched.runAll()
            XCTAssertEqual(w.setFrameCalls.last, r.expected("2.3.12"))
        }
        run(on: false)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "off: no file")
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path), "off: no folder")
        run(on: true)
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.contains("event=start"), text)
        XCTAssertTrue(text.hasSuffix("\n"))
    }
}
