import XCTest
import ZonepadCore
@testable import ZonepadKit

/// Spec §21.2 ZP-71: the app log's line format, rotation, and what it never contains.
final class AppLogTests: XCTestCase {
    var dir: URL!
    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("zonepad-applog-\(UUID().uuidString)", isDirectory: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func read(_ url: URL) -> String { (try? String(contentsOf: url, encoding: .utf8)) ?? "" }

    func testLogLineFormat() throws {
        let t = Date(timeIntervalSince1970: 1_800_000_000.512)
        let line = AppLog.line(time: t, level: .error, code: .ze301,
                               fields: [("placement", "42"), ("target", "1920x1080@0,0"), ("actual", "1910x1080@5,0"),
                                        ("retries", "3")], build: "f8858bf")
        let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
        XCTAssertNotNil(AppLog.isoFormatter.date(from: parts[0]), parts[0])
        XCTAssertTrue(parts[0].contains(".512"), parts[0])
        XCTAssertEqual(parts[1], "ERROR ZE301 placement=42 target=1920x1080@0,0 actual=1910x1080@5,0 retries=3 build=f8858bf")
        XCTAssertEqual(AppLog.time(ofLine: Substring(line))?.timeIntervalSince1970 ?? 0, 1_800_000_000.512, accuracy: 0.001)
        // INFO without a code; a value with spaces is quoted, a newline never splits the line
        let info = AppLog.line(time: t, level: .info, code: nil, fields: [("event", "start"), ("message", "a b\nc")], build: "x")
        XCTAssertTrue(info.hasSuffix(" INFO event=start message=\"a b c\" build=x"), info)
        XCTAssertEqual(AppLog.frame(Rect(x: -1920, y: 25.4, width: 960, height: 527)), "960x527@-1920,25")

        // through the file: home → ~, email and key redacted; DEBUG only when the level allows it
        let log = AppLog(directory: dir, clock: { t }, build: "abc1234", home: "/Users/alice")
        log.error(.ze401, [("message", "cannot read /Users/alice/.config/zonepad/config.toml for bob@example.com ZP-ABCD-EFGH-IJKL")])
        log.log(.debug, nil, [("event", "hidden")])
        log.level = .debug
        log.log(.debug, nil, [("event", "shown")])
        let text = read(log.url)
        XCTAssertEqual(text.split(separator: "\n").count, 2, text)
        XCTAssertTrue(text.contains("ERROR ZE401 message=\"cannot read ~/.config/zonepad/config.toml for <redacted> <redacted>\" build=abc1234"), text)
        XCTAssertFalse(text.contains("hidden"))
        XCTAssertTrue(text.contains("DEBUG event=shown"))
    }

    func testLogRotatesAtLimitKeepingThree() throws {
        let log = AppLog(directory: dir, maxBytes: 300, keep: 3, clock: { Date(timeIntervalSince1970: 0) }, build: "b")
        for i in 0..<60 { log.info([("event", "line"), ("n", String(format: "%03d", i))]) }  // ~80 bytes each
        let fm = FileManager.default
        let base = log.url.path
        for suffix in ["", ".1", ".2", ".3"] {
            XCTAssertTrue(fm.fileExists(atPath: base + suffix), "missing zonepad.log\(suffix)")
            let size = try XCTUnwrap(fm.attributesOfItem(atPath: base + suffix)[.size] as? Int)
            XCTAssertLessThanOrEqual(size, 300, suffix)
        }
        XCTAssertFalse(fm.fileExists(atPath: base + ".4"), "at most 3 rotated copies")
        XCTAssertTrue(read(log.url).contains("n=059"), "the newest line is in zonepad.log")
        XCTAssertFalse((read(URL(fileURLWithPath: base + ".1")) + read(URL(fileURLWithPath: base + ".2"))
                        + read(URL(fileURLWithPath: base + ".3"))).contains("n=000"), "the oldest lines are gone")
        XCTAssertEqual(RotatingFile.generations(of: log.url).count, 4)
        // thread-safe: lines written from several threads all arrive whole
        let other = AppLog(directory: dir.appendingPathComponent("mt"), build: "b")
        DispatchQueue.concurrentPerform(iterations: 200) { i in other.warn(.ze201, [("n", String(i))]) }
        let lines = read(other.url).split(separator: "\n")
        XCTAssertEqual(lines.count, 200)
        XCTAssertTrue(lines.allSatisfy { $0.contains(" WARN ZE201 n=") && $0.hasSuffix(" build=b") })
    }

    /// A verify loop that gives up (§16.21) logs ZE301 with pid and app name — never the window's title.
    func testLogNeverContainsWindowTitle() throws {
        let r = Rig()
        let log = AppLog(directory: dir, build: "b")
        r.service.log = log
        r.service.appName = { _ in "Brave Browser" }
        let w = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300))
        w.ignoreSizeCalls = 100; w.ignorePositionCalls = 100  // the app ignores every request
        r.ax.windows.append((WindowSnapshot(id: 9, pid: w.pid, app: "Brave Browser", title: "SECRET-TITLE-42 — Inbox",
                                            frame: w.frame!), w))
        r.ax.focused = w
        _ = r.service.place(.parse("2.3.1")!, window: r.service.captureFocusedWindow())
        r.sched.runAll()
        // a failed capture logs ZE103 the same way
        r.ax.focused = nil
        XCTAssertNil(r.service.captureFocusedWindow())
        let text = read(log.url)
        XCTAssertTrue(text.contains(" ERROR ZE301 ") || text.contains(" ERROR ZE302 "), text)
        XCTAssertTrue(text.contains("app=\"Brave Browser\""), text)
        XCTAssertTrue(text.contains(" ERROR ZE103 pid=- app=- reason=no-app"), text)
        XCTAssertFalse(text.contains("SECRET-TITLE"), text)
        XCTAssertFalse(text.contains("Inbox"), text)
    }

    /// The position landed but the size did not: ZE302; a Space change with a landing in flight: ZE304 (WARN).
    func testSizeRefusalAndSpaceChangeCodes() {
        let r = Rig()
        let log = AppLog(directory: dir, build: "b")
        r.service.log = log
        let w = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300))
        w.ignoreSizeCalls = 100
        _ = r.service.place(.parse("2.3.1")!, window: w)
        r.service.spaceDidChange()
        r.sched.runAll()
        let text = read(log.url)
        XCTAssertTrue(text.contains(" ERROR ZE302 "), text)
        XCTAssertTrue(text.contains(" WARN ZE304 landings=1"), text)
        r.service.spaceDidChange()  // nothing in flight: no line
        XCTAssertEqual(read(log.url).components(separatedBy: "ZE304").count - 1, 1)
    }

    /// §21.3 멈춤 감지: one ZE902 when main has not answered for > 2 s, one more with the duration when it does.
    func testHangWatchdogLogsOncePerHang() {
        var t = 0.0
        var pending: [() -> Void] = []
        let log = AppLog(directory: dir, build: "b")
        let dog = HangWatchdog(ping: { pending.append($0) }, now: { t }, log: log)
        dog.tick()  // ping sent at 0
        t = 1; dog.tick()
        t = 2; dog.tick()  // exactly 2 s: not yet
        XCTAssertEqual(read(log.url), "")
        t = 3; dog.tick()
        t = 4; dog.tick()
        t = 5.5; pending.removeFirst()()  // main answers after 5.5 s
        let lines = read(log.url).split(separator: "\n")
        XCTAssertEqual(lines.count, 2, "\(lines)")
        XCTAssertTrue(lines[0].contains("ERROR ZE902 main=unresponsive waited_ms=3000"), String(lines[0]))
        XCTAssertTrue(lines[1].contains("ERROR ZE902 main=recovered duration_ms=5500"), String(lines[1]))
        // a quick answer logs nothing
        t = 6; dog.tick(); t = 6.2; pending.removeFirst()()
        XCTAssertEqual(read(log.url).split(separator: "\n").count, 2)
    }
}
