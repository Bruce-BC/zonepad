import XCTest
import ZonepadCore
@testable import ZonepadKit

/// Spec §21.4 ZP-73: the report zip — files, redaction, the period, missing files; §21.5 the issue URL.
final class ReportBuilderTests: XCTestCase {
    var root: URL!
    let home = "/Users/alice"
    override func setUp() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("zonepad-report-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func env() -> ReportEnvironment {
        ReportEnvironment(build: "abc1234", appVersion: "0.1.0", macOS: "macOS 15.2.0", arch: "arm64",
                          monitors: ["1: 1920x1080 @1x (landscape)", "2: 1512x982 @2x (landscape)"], home: home,
                          now: { [now] in now })
    }

    func unzip(_ zip: URL) throws -> URL {
        let out = root.appendingPathComponent("unzipped-\(UUID().uuidString)")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-x", "-k", zip.path, out.path]
        try p.run(); p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0)
        return out
    }

    func allText(_ dir: URL) throws -> String {
        var s = ""
        for case let u as URL in FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil)! {
            if let t = try? String(contentsOf: u, encoding: .utf8) { s += t + "\n" }
        }
        return s
    }

    func testReportZipListsFilesAndRedacts() throws {
        let logs = root.appendingPathComponent("Logs", isDirectory: true)
        let old = AppLog(directory: logs, clock: { [now] in now.addingTimeInterval(-3 * 86_400) }, build: "abc1234", home: home)
        old.error(.ze302, [("note", "too-old")])
        let log = AppLog(directory: logs, clock: { [now] in now.addingTimeInterval(-60) }, build: "abc1234", home: home)
        log.error(.ze301, [("app", "Brave Browser")])
        log.error(.ze301, [("app", "Brave Browser")])
        log.warn(.ze201)
        // a raw line written by an older build, before redaction existed
        log.file.append(AppLog.isoFormatter.string(from: now.addingTimeInterval(-30))
                        + " INFO path=/Users/alice/x mail=a.b@example.org key=ZP-ABCD-EFGH-IJKL")
        let trace = root.appendingPathComponent("Logs/placement.log")
        PlacementTrace.fileWriter(url: trace)(PlacementTrace.line(time: now.addingTimeInterval(-10), pid: 1, app: "A", placement: 1,
                                                                  event: "start", frame: nil, detail: nil))
        let config = root.appendingPathComponent("config.toml")
        try Data("prefix = \"alt+tab\"\n[license]\nkey = \"ZP-SECRET-KEY1\"\n".utf8).write(to: config)
        let diag = root.appendingPathComponent("Diag", isDirectory: true)
        try FileManager.default.createDirectory(at: diag, withIntermediateDirectories: true)
        let ips = diag.appendingPathComponent("zonepad-2027-01-15.ips")
        try Data(#"{"path":"/Users/alice/Applications/Zonepad.app"}"#.utf8).write(to: ips)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-100)], ofItemAtPath: ips.path)
        let marker = RunMarker(directory: root.appendingPathComponent("AS"), diagnostics: diag)

        let builder = ReportBuilder(log: log.url, placementLog: trace, configURL: config, marker: marker,
                                    doctor: { "build: abc1234\nconfig: ok (/Users/alice/.config/zonepad/config.toml)" },
                                    environment: env())
        let out = root.appendingPathComponent("out", isDirectory: true)
        let r = try builder.build(since: 86_400, out: out)
        let name = "zonepad-report-abc1234-" + ReportBuilder.stampFormatter.string(from: now)
        XCTAssertEqual(r.zip, out.appendingPathComponent(name + ".zip"))
        XCTAssertEqual(r.files, ["summary.md", "doctor.txt", "zonepad.log", "placement.log", "config.toml",
                                 "crash/zonepad-2027-01-15.ips"].map { "\(name)/\($0)" })
        XCTAssertEqual(r.missing, [])
        XCTAssertTrue(r.text.contains(r.zip.path) && r.text.contains("\(name)/config.toml"), r.text)

        let dir = try unzip(r.zip).appendingPathComponent(name)
        let text = try allText(dir)
        XCTAssertFalse(text.contains("/Users/alice"), "home → ~")
        XCTAssertFalse(text.contains("example.org"))
        XCTAssertFalse(text.contains("ABCD-EFGH"))
        XCTAssertFalse(text.contains("SECRET"))
        XCTAssertTrue(text.contains("~/.config/zonepad/config.toml"))
        let zlog = try String(contentsOf: dir.appendingPathComponent("zonepad.log"), encoding: .utf8)
        XCTAssertFalse(zlog.contains("too-old"), "outside --since")
        XCTAssertEqual(zlog.split(separator: "\n").count, 4)
        let summary = try String(contentsOf: dir.appendingPathComponent("summary.md"), encoding: .utf8)
        XCTAssertTrue(summary.contains("- build: abc1234"))
        XCTAssertTrue(summary.contains("- ZE301 × 2"), summary)
        XCTAssertTrue(summary.contains("- ZE201 × 1"), summary)
        XCTAssertFalse(summary.contains("ZE302"), "codes from the period only")
        XCTAssertTrue(summary.contains("2: 1512x982 @2x"))
        XCTAssertTrue(summary.contains("Title: [ZE301]"), summary)
    }

    func testReportMissingFileListedNotFatal() throws {
        let builder = ReportBuilder(log: root.appendingPathComponent("none/zonepad.log"),
                                    placementLog: root.appendingPathComponent("none/placement.log"),
                                    configURL: root.appendingPathComponent("none/config.toml"), marker: nil,
                                    doctor: { "build: abc1234" }, environment: env())
        let r = try builder.build(since: 3_600, out: root.appendingPathComponent("out"))
        XCTAssertEqual(r.files.map { ($0 as NSString).lastPathComponent }, ["summary.md", "doctor.txt"])
        XCTAssertEqual(r.missing.count, 3, "\(r.missing)")
        XCTAssertTrue(r.missing.contains { $0.hasPrefix("zonepad.log") })
        XCTAssertTrue(r.text.contains("not included:"))
        let name = (r.zip.lastPathComponent as NSString).deletingPathExtension
        let summary = try String(contentsOf: try unzip(r.zip).appendingPathComponent("\(name)/summary.md"), encoding: .utf8)
        XCTAssertTrue(summary.contains("## not included"), summary)
        XCTAssertTrue(summary.contains("- config.toml (no file: defaults in use)"), summary)
        XCTAssertTrue(summary.contains("Title: [no-code]"))

        // a zip that cannot be written fails the report (exit 1 on the CLI)
        let blocked = root.appendingPathComponent("blocked")
        try Data().write(to: blocked)  // a file where the folder should be
        XCTAssertThrowsError(try builder.build(since: 3_600, out: blocked)) { XCTAssertTrue($0 is ReportError) }
    }

    /// Fix round 2: a report made while the app is not running (the marker never `begin`s in this process) still
    /// takes the crashed run's reports, even older than `--since`; one hang counts once in the top codes.
    func testLocalReportTakesTheCrashedRunsReportsAndCountsAHangOnce() throws {
        let diag = root.appendingPathComponent("Diag", isDirectory: true)
        try FileManager.default.createDirectory(at: diag, withIntermediateDirectories: true)
        let started = now.addingTimeInterval(-5 * 86_400)
        // the crashed run's marker, left on disk
        _ = RunMarker(directory: root.appendingPathComponent("AS"), diagnostics: diag).begin(build: "old", now: started)
        let ips = diag.appendingPathComponent("zonepad-crash.ips")
        try Data("{}".utf8).write(to: ips)
        try FileManager.default.setAttributes([.modificationDate: started.addingTimeInterval(10)], ofItemAtPath: ips.path)
        let local = RunMarker(directory: root.appendingPathComponent("AS"), diagnostics: diag)  // the CLI's: no begin
        XCTAssertNil(local.previous)

        let logs = root.appendingPathComponent("Logs", isDirectory: true)
        let log = AppLog(directory: logs, clock: { [now] in now.addingTimeInterval(-60) }, build: "b", home: home)
        log.error(.ze902, [("main", "unresponsive"), ("waited_ms", "3000")])
        log.error(.ze902, [("main", "recovered"), ("duration_ms", "5000")])
        log.error(.ze301)
        log.error(.ze301)
        let builder = ReportBuilder(log: log.url, placementLog: root.appendingPathComponent("none.log"),
                                    configURL: root.appendingPathComponent("none.toml"), marker: local,
                                    doctor: { "d" }, environment: env())
        let r = try builder.build(since: 3_600, out: root.appendingPathComponent("out"))
        XCTAssertTrue(r.files.contains { $0.hasSuffix("crash/zonepad-crash.ips") }, "\(r.files)")
        XCTAssertEqual(ReportBuilder.topCodes(try String(contentsOf: log.url, encoding: .utf8).split(separator: "\n").map(String.init))
                        .map { "\($0.code)×\($0.count)" }, ["ZE301×2", "ZE902×1"])
    }

    func testIssueURLEncodesFields() throws {
        let url = try XCTUnwrap(IssueURL.make(repo: "someone/zonepad-issues", build: "abc1234+dirty", macOS: "15.2 (24C101)",
                                              code: .ze301))
        let s = url.absoluteString
        XCTAssertTrue(s.hasPrefix("https://github.com/someone/zonepad-issues/issues/new?template=bug_report.yml&"), s)
        XCTAssertTrue(s.contains("build=abc1234%2Bdirty"), "+ would read as a space: \(s)")
        XCTAssertFalse(s.contains(" "))
        let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        let q = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(q["title"], "[ZE301] ")
        XCTAssertEqual(q["build"], "abc1234+dirty")
        XCTAssertEqual(q["macos"], "15.2 (24C101)")
        XCTAssertEqual(q["code"], "ZE301")
        XCTAssertEqual(URLComponents(url: try XCTUnwrap(IssueURL.make(repo: "a/b", build: "x", macOS: "y", code: nil)),
                                     resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "title" }?.value,
                       "[no-code] ")
        XCTAssertNil(IssueURL.make(repo: "", build: "x", macOS: "y", code: nil), "no repo (§21.6 undecided): no link")
        XCTAssertNil(IssueURL.make(repo: "a/b/c", build: "x", macOS: "y", code: nil))
    }
}
