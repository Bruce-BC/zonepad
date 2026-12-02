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

    // MARK: - §16.21 C4: capturing the session's target

    func lines(_ rec: Recorder, _ event: String) -> [String] { rec.lines.filter { $0.contains("event=\(event) ") } }

    /// AXFocusedWindow missing (or timing out) → AXMainWindow → the front-most standard window; the session
    /// places the window it found.
    func testCaptureFallsBackToMainWindow() {
        let (r, rec) = tracedRig(on: true)
        let main = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300), pid: 7699)
        let app = FakeApp(pid: 7699); app.main = .found(main)
        r.ax.focusedApp = app
        XCTAssertTrue(r.service.captureFocusedWindow() === main)
        let line = lines(rec, "capture").last ?? ""
        XCTAssertTrue(line.contains("placement=- event=capture ") && line.contains("source=main")
                      && line.contains("pid=7699") && line.contains("resizable=yes") && line.contains("enhancedUI=n/a"), line)
        app.focused = .timedOut
        XCTAssertTrue(r.service.captureFocusedWindow() === main, "a focused-window timeout falls back too")
        let frameless = FakeWindow(frame: nil, pid: 7699)
        app.focused = .found(frameless)
        XCTAssertTrue(r.service.captureFocusedWindow() === main, "a window without a readable frame is skipped")
        let standard = FakeWindow(frame: Rect(x: 300, y: 300, width: 400, height: 300), pid: 7699)
        app.focused = .absent; app.main = .absent; app.standard = .found(standard)
        XCTAssertTrue(r.service.captureFocusedWindow() === standard)
        XCTAssertTrue((lines(rec, "capture").last ?? "").contains("source=frontmost"))
        app.focused = .found(main)
        XCTAssertTrue(r.service.captureFocusedWindow() === main)
        XCTAssertTrue((lines(rec, "capture").last ?? "").contains("source=focused"))

        // the session's target comes through the fallback
        app.focused = .absent; app.main = .found(main); app.standard = .absent
        let s = SessionController(service: r.service, overlay: FakeOverlay(), feedback: r.fb, clock: { 0 },
                                  configuration: r.service.configuration)
        var t: Millis = 0
        func tap(_ k: PhysicalKey, _ m: Modifiers = []) {
            t += 10; _ = s.handle(.keyDown(KeyStroke(key: k, modifiers: m), at: t))
            t += 10; _ = s.handle(.keyUp(k, at: t))
        }
        tap(.tab, .option); tap(.digit2); tap(.digit3); tap(.digit1)
        XCTAssertEqual(main.setFrameCalls.first, r.expected("2.3.1"))
        XCTAssertEqual(r.fb.beeps, 0)
    }

    /// Nothing found → `capture-failed` with the app's pid and the reason (never a title); the one beep comes
    /// where the missing target is used (the placement), not a second one at the prefix.
    func testCaptureFailureBeepsAndTraces() {
        let (r, rec) = tracedRig(on: true)
        let app = FakeApp(pid: 7699)
        r.ax.focusedApp = app
        XCTAssertNil(r.service.captureFocusedWindow())
        var line = lines(rec, "capture-failed").last ?? ""
        XCTAssertTrue(line.contains("pid=7699") && line.contains("placement=-") && line.contains("reason=no-window")
                      && line.contains("frame=none"), line)
        app.main = .timedOut
        XCTAssertNil(r.service.captureFocusedWindow())
        XCTAssertTrue((lines(rec, "capture-failed").last ?? "").contains("reason=timeout"))
        app.main = .found(FakeWindow(frame: nil, pid: 7699))
        XCTAssertNil(r.service.captureFocusedWindow())
        XCTAssertTrue((lines(rec, "capture-failed").last ?? "").contains("reason=no-frame"))
        r.ax.focusedApp = nil; r.ax.focused = nil
        XCTAssertNil(r.service.captureFocusedWindow())
        line = lines(rec, "capture-failed").last ?? ""
        XCTAssertTrue(line.contains("reason=no-app") && line.contains("pid=0"), line)
        XCTAssertEqual(r.fb.beeps, 0, "capturing alone never beeps")

        // a session: the prefix traces the failure, the placement beeps once
        r.ax.focusedApp = FakeApp(pid: 7699)
        rec.lines.removeAll()
        let s = SessionController(service: r.service, overlay: FakeOverlay(), feedback: r.fb, clock: { 0 },
                                  configuration: r.service.configuration)
        var t: Millis = 0
        func tap(_ k: PhysicalKey, _ m: Modifiers = []) {
            t += 10; _ = s.handle(.keyDown(KeyStroke(key: k, modifiers: m), at: t))
            t += 10; _ = s.handle(.keyUp(k, at: t))
        }
        tap(.tab, .option)
        XCTAssertEqual(lines(rec, "capture-failed").count, 1)
        XCTAssertEqual(r.fb.beeps, 0)
        tap(.digit2); tap(.digit3); tap(.digit1)
        XCTAssertEqual(r.fb.beeps, 1, "one beep: nothing to place")
        XCTAssertTrue(s.isIdle)
        // `zonepad place` without --app goes through the same capture
        rec.lines.removeAll()
        XCTAssertFalse(r.handler().handle(.place(address: "2.3.1", app: nil)).ok)
        XCTAssertEqual(lines(rec, "capture-failed").count, 1)
        XCTAssertEqual(r.fb.beeps, 2)
    }
}
