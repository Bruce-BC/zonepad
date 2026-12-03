import XCTest
import ZonepadCore
@testable import ZonepadKit

/// spec §25.5 ZP-94: the scanner gathers what is on this Mac (all injected here) and keeps nothing but the
/// overlapping chords; a file it cannot read is skipped, never fatal.
final class ConflictScannerTests: XCTestCase {
    var home: URL!

    override func setUp() {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("zp-conflicts-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: home) }

    private func write(_ relative: String, _ text: String) {
        let url = home.appendingPathComponent(relative)
        try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func c(_ s: String) -> KeyChord { try! KeyChord.parse(s) }

    func testFixtureFilesKeepOnlyOverlappingChords() {
        write(".skhdrc", "alt - tab : open -a SecretApp\nalt - r : echo private-note\n")
        // the second documented place: ~/.config/aerospace/aerospace.toml
        write(".config/aerospace/aerospace.toml", "[mode.main.binding]\nalt-h = 'focus left'\nalt-1 = 'workspace Secret'\n")
        write(".config/karabiner/karabiner.json", """
        {"profiles": [{"selected": true, "complex_modifications": {"rules": [{"description": "my private rule",
          "manipulators": [{"from": {"key_code": "grave_accent_and_tilde", "modifiers": {"mandatory": ["option"]}}}]}]}}]}
        """)
        // a directory where init.lua should be: exists, cannot be read as a file
        try! FileManager.default.createDirectory(at: home.appendingPathComponent(".hammerspoon/init.lua"),
                                                 withIntermediateDirectories: true)
        var scanner = ConflictScanner(home: home)
        // the tools that read those files run (a file left behind alone is info: `testFileRiskFollowsItsTool`)
        scanner.running = { [ConflictScanner.RunningProcess(bundleID: nil, name: "skhd"),
                             ConflictScanner.RunningProcess(bundleID: "bobko.aerospace", name: "AeroSpace"),
                             ConflictScanner.RunningProcess(bundleID: nil, name: "karabiner_console_user_server")] }
        let report = scanner.scan(.defaults)
        XCTAssertEqual(report.findings.filter { $0.chord != nil && !$0.source.contains(" ") }, [
            ConflictFinding(source: ".skhdrc", kind: .k1, risk: .high, chord: c("alt+tab"), binding: "prefix", advice: .changeChord),
            ConflictFinding(source: ".aerospace.toml", kind: .k1, risk: .high, chord: c("alt+h"), binding: "focus.west",
                            advice: .changeChord),
            ConflictFinding(source: "karabiner.json", kind: .k2, risk: .high, chord: c("alt+grave"),
                            binding: "focus_control.prefix", advice: .checkRemap),
        ])
        XCTAssertEqual(report.files[.skhd], .read)
        XCTAssertEqual(report.files[.aerospace], .read)
        XCTAssertEqual(report.files[.karabiner], .read)
        XCTAssertEqual(report.files[.hammerspoon], .unreadable)
        // nothing else from those files reaches the output
        for output in [report.text, report.json()] {
            for secret in ["SecretApp", "private-note", "alt+r", "Secret", "my private rule", "alt+1", "focus left"] {
                XCTAssertFalse(output.contains(secret), "\(secret) in \(output)")
            }
        }
        XCTAssertTrue(report.text.contains("init.lua unreadable"), report.text)
    }

    func testMissingFilesAreNoneAndNothingIsFound() {
        let report = ConflictScanner(home: home).scan(.defaults)
        XCTAssertEqual(report.findings, [])
        for f in ForeignConfigFile.allCases { XCTAssertEqual(report.files[f], .notFound, f.name) }
        XCTAssertTrue(report.text.contains("conflicts: 0 (high 0, medium 0, info 0)"), report.text)
        XCTAssertTrue(report.text.contains("files: .skhdrc none · .aerospace.toml none · karabiner.json none · init.lua none"),
                      report.text)
    }

    func testRunningInstalledSystemAndTiling() {
        var s = ConflictScanner(home: home)
        s.running = { [ConflictScanner.RunningProcess(bundleID: "com.lwouis.alt-tab-macos", name: "AltTab"),
                       ConflictScanner.RunningProcess(bundleID: nil, name: "yabai"),
                       ConflictScanner.RunningProcess(bundleID: "com.apple.finder", name: "Finder")] }
        // AltTab is installed and running: reported once, as running
        s.installedBundleIDs = { ["id.arunt.magnet", "com.lwouis.alt-tab-macos", "com.apple.Safari"] }
        s.systemShortcuts = { [SystemShortcut(id: 32, chord: self.c("ctrl+up")), SystemShortcut(id: 7, chord: self.c("alt+l"))] }
        s.edgeTiling = { true }
        s.windowMode = { .magnet }
        let r = s.scan(.defaults)
        XCTAssertEqual(r.findings.map(\.source), ["AltTab", "yabai", "macOS shortcut #7", "macOS window tiling", "Magnet"])
        XCTAssertEqual(r.findings.map(\.risk), [.high, .high, .high, .medium, .info])
        XCTAssertEqual(r.systemShortcuts, 2)
        XCTAssertTrue(r.text.contains("macOS shortcuts: 2 read · edge tiling: on · window mode: magnet"), r.text)
        let json = try! JSONSerialization.jsonObject(with: Data(r.json().utf8)) as! [String: Any]
        XCTAssertEqual(json["summary"] as? String, "conflicts: 5 (high 3, medium 1, info 1)")
        let first = (json["conflicts"] as! [[String: Any]])[0]
        XCTAssertEqual(first["source"] as? String, "AltTab")
        XCTAssertEqual(first["chord"] as? String, "alt+tab")
        XCTAssertEqual(first["risk"] as? String, "high")
        XCTAssertEqual((json["files"] as? [String: String])?[".skhdrc"], "none")
    }

    func testReadFile() throws {
        XCTAssertEqual(ConflictScanner.readFile(home.appendingPathComponent("nope")), .missing)
        write("a.txt", "x")
        XCTAssertEqual(ConflictScanner.readFile(home.appendingPathComponent("a.txt")), .data(Data("x".utf8)))
        try FileManager.default.createDirectory(at: home.appendingPathComponent("dir"), withIntermediateDirectories: true)
        XCTAssertEqual(ConflictScanner.readFile(home.appendingPathComponent("dir")), .unreadable)
    }

    /// The readers never write: the files and the folder keep their contents and modification dates.
    func testScanWritesNothing() throws {
        write(".skhdrc", "alt - tab : echo\n")
        let url = home.appendingPathComponent(".skhdrc")
        let before = try FileManager.default.attributesOfItem(atPath: url.path)
        let listing = try FileManager.default.subpathsOfDirectory(atPath: home.path).sorted()
        _ = ConflictScanner(home: home).scan(.defaults)
        let after = try FileManager.default.attributesOfItem(atPath: url.path)
        XCTAssertEqual(before[.modificationDate] as? Date, after[.modificationDate] as? Date)
        XCTAssertEqual(before[.posixPermissions] as? Int, after[.posixPermissions] as? Int)
        XCTAssertEqual(try FileManager.default.subpathsOfDirectory(atPath: home.path).sorted(), listing)
    }

    /// Review M3: the window mode says where it comes from; the CLI reads the app's saved mode without touching it.
    func testWindowModeSource() throws {
        var s = ConflictScanner(home: home)
        XCTAssertTrue(s.scan(.defaults).text.hasSuffix("window mode: normal (config)"))
        s.windowMode = { .magnet }
        XCTAssertTrue(s.scan(.defaults).text.hasSuffix("window mode: magnet (saved)"))
        let url = home.appendingPathComponent("modes.json")
        XCTAssertNil(WindowModeStore.peek(url: url))
        try Data(#"{"version":2,"mode":"locked"}"#.utf8).write(to: url)
        XCTAssertEqual(WindowModeStore.peek(url: url), .locked)
        try Data("not json".utf8).write(to: url)
        XCTAssertNil(WindowModeStore.peek(url: url))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "not json", "no .corrupt move, no rewrite")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path + ".corrupt"))
    }

    /// Review M8 · M9: the app's checks run off main, keep the latest result for doctor, reuse the app list when asked,
    /// and log only a result that changed.
    func testMonitorCachesAndLogsOnlyChanges() {
        var logged: [String] = []
        let m = ConflictMonitor(log: { logged.append($0.summary) })
        var queued: [() -> Void] = []
        m.run = { queued.append($0) }
        m.deliver = { $0() }
        m.now = { Date(timeIntervalSince1970: 0) }
        var listed = 0
        var s = ConflictScanner(home: home)
        s.installedBundleIDs = { listed += 1; return ["id.arunt.magnet"] }
        XCTAssertEqual(m.doctorLine, "other tools: not checked yet — list: zonepad doctor --conflicts")
        var answered: [[ConflictFinding]] = []
        m.check(s, configuration: .defaults) { answered.append($0) }
        XCTAssertTrue(answered.isEmpty, "nothing runs on the caller's thread")
        queued.removeFirst()()
        XCTAssertEqual(answered.count, 1)
        XCTAssertEqual(logged, ["conflicts: 1 (high 0, medium 0, info 1)"])
        XCTAssertTrue(m.doctorLine.hasPrefix("other tools: conflicts: 1 (high 0, medium 0, info 1) · checked "), m.doctorLine)
        m.check(s, configuration: .defaults, rescanInstalled: false)  // doctor: the cached app list
        queued.removeFirst()()
        XCTAssertEqual(listed, 1)
        XCTAssertEqual(logged.count, 1, "the same result is not logged again")
        s.running = { [ConflictScanner.RunningProcess(bundleID: "com.knollsoft.Rectangle", name: nil)] }
        m.check(s, configuration: .defaults)
        queued.removeFirst()()
        XCTAssertEqual(listed, 2)
        XCTAssertEqual(logged.last, "conflicts: 2 (high 0, medium 1, info 1)")
    }

    /// Fix round 2 N3: checks run side by side; one that started earlier and ends later never replaces the newer result.
    func testMonitorKeepsTheNewestCheck() {
        var logged: [String] = []
        let m = ConflictMonitor(log: { logged.append($0.summary) })
        var queued: [() -> Void] = []
        m.run = { queued.append($0) }
        m.deliver = { $0() }
        m.now = { Date(timeIntervalSince1970: 0) }
        var older = ConflictScanner(home: home)
        older.installedBundleIDs = { ["id.arunt.magnet"] }
        older.running = { [ConflictScanner.RunningProcess(bundleID: "com.knollsoft.Rectangle", name: nil)] }
        var newer = older
        newer.running = { [] }
        var answers: [Int] = []
        m.check(older, configuration: .defaults) { answers.append($0.count) }
        m.check(newer, configuration: .defaults) { answers.append($0.count) }
        queued.removeLast()()  // the newer check ends first
        queued.removeLast()()  // then the older one
        XCTAssertEqual(answers, [1, 2], "each caller still gets its own answer")
        XCTAssertEqual(logged, ["conflicts: 1 (high 0, medium 0, info 1)"], "the stale result is not logged")
        XCTAssertTrue(m.doctorLine.hasPrefix("other tools: conflicts: 1 (high 0, medium 0, info 1)"), m.doctorLine)
    }

    /// The settings window's lines: a summary in the language in effect, then one line per finding.
    func testSettingsLines() {
        let f = [ConflictFinding(source: "AltTab", kind: .k1, risk: .high, chord: c("alt+tab"), binding: "prefix",
                                 advice: .changeChord)]
        XCTAssertEqual(SettingsText.conflictLines([], in: .en), ["No conflicts found."])
        let en = SettingsText.conflictLines(f, in: .en)
        XCTAssertEqual(en.first, "1 found — high 1 · medium 0 · info 0")
        XCTAssertEqual(en.last, "High · AltTab alt+tab — Change zonepad's chord in Settings → Keys, or turn it off in AltTab.")
        let ko = SettingsText.conflictLines(f, in: .ko)
        XCTAssertEqual(ko.first, "1건 — 높음 1 · 중간 0 · 정보 0")
        XCTAssertTrue(ko.last!.hasPrefix("높음 · AltTab alt+tab — "), ko.last!)
    }
}
