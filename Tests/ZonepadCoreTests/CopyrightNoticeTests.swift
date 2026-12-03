import XCTest
@testable import ZonepadCore

/// spec §29 (Task 14, ZP-106 · ZP-107): one copyright source (`support.json`), the year rule, the README block, the
/// bundle key, the licence file, and the third-party notices matching `Package.resolved`.
final class CopyrightNoticeTests: XCTestCase {
    static let root = SupportLinksTests.root
    func text(_ path: String) throws -> String { try String(contentsOf: Self.root.appendingPathComponent(path), encoding: .utf8) }

    // MARK: - the constant and the year rule

    func testExactStrings() {
        let c = CopyrightNotice.zonepad
        XCTAssertEqual(c.holder, "Bruce Kang"); XCTAssertEqual(c.url, "https://github.com/Bruce-BC"); XCTAssertEqual(c.since, 2026)
        XCTAssertEqual(c.longLine(buildYear: 2026), "Copyright © 2026 Bruce Kang (https://github.com/Bruce-BC). All rights reserved.")
        XCTAssertEqual(c.plistLine(buildYear: 2026), "Copyright © 2026 Bruce Kang. All rights reserved.")
        XCTAssertEqual(c.shortLine(buildYear: 2026), "© 2026 Bruce Kang")
        XCTAssertEqual(c.linkText, "github.com/Bruce-BC")
    }

    func testYearRule() {
        let c = CopyrightNotice.zonepad
        XCTAssertEqual(c.years(buildYear: 2026), "2026")
        XCTAssertEqual(c.years(buildYear: 2027), "2026–2027")
        XCTAssertEqual(c.years(buildYear: 2031), "2026–2031")
        XCTAssertEqual(c.years(buildYear: 2020), "2026", "a clock before the first year never shows a range backwards")
        XCTAssertEqual(c.shortLine(buildYear: 2027), "© 2026–2027 Bruce Kang")
        XCTAssertTrue(c.longLine(buildYear: 2027).hasPrefix("Copyright © 2026–2027 Bruce Kang ("))
    }

    func testConstantEqualsSupportJSON() throws {
        let data = try Data(contentsOf: Self.root.appendingPathComponent("support.json"))
        XCTAssertEqual(CopyrightNotice.parse(data), CopyrightNotice.zonepad)
    }

    func testParseRejectsWhatTheGeneratorRejects() {
        for bad in [#"{}"#, #"{"copyright": 3}"#,
                    #"{"copyright": {"holder": "", "url": "https://github.com/a", "since": 2026}}"#,
                    #"{"copyright": {"holder": "a@b.c", "url": "https://github.com/a", "since": 2026}}"#,
                    #"{"copyright": {"holder": "A", "url": "https://example.org/a", "since": 2026}}"#,
                    #"{"copyright": {"holder": "A", "url": "https://github.com/a", "since": "2026"}}"#,
                    "not json"] {
            XCTAssertNil(CopyrightNotice.parse(Data(bad.utf8)), bad)
        }
    }

    // MARK: - the generator: README block

    func scratch(_ json: String, readme: String? = nil) throws -> URL {
        let dir = try SupportLinksTests().scratch(json)
        if let readme { try readme.write(to: dir.appendingPathComponent("README.md"), atomically: true, encoding: .utf8) }
        return dir
    }
    let json = #"{"github_sponsors": "", "ko_fi": "", "copyright": {"holder": "Bruce Kang", "url": "https://github.com/Bruce-BC", "since": 2026}}"#

    func gen(_ args: [String], year: String? = nil) throws -> (status: Int32, out: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [Self.root.appendingPathComponent("scripts/gen-support.sh").path] + args
        if let year { p.environment = ProcessInfo.processInfo.environment.merging(["ZONEPAD_BUILD_YEAR": year]) { $1 } }
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
        try p.run(); p.waitUntilExit()
        return (p.terminationStatus, String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
    }
    func read(_ dir: URL) throws -> String { try String(contentsOf: dir.appendingPathComponent("README.md"), encoding: .utf8) }

    func testGeneratorWritesTheBlockWithTheBuildYear() throws {
        let dir = try scratch(json)
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertEqual(try gen([dir.path], year: "2026").status, 0)
        var readme = try read(dir)
        XCTAssertTrue(readme.contains("Copyright © 2026 Bruce Kang (https://github.com/Bruce-BC). All rights reserved."), readme)
        XCTAssertEqual(readme.components(separatedBy: "<!-- copyright:begin").count, 2)
        XCTAssertEqual(readme.components(separatedBy: "<!-- copyright:end -->").count, 2)
        XCTAssertTrue(readme.contains("- rest"))
        XCTAssertEqual(try gen(["--check", dir.path], year: "2026").status, 0)
        XCTAssertEqual(try gen(["--check", dir.path], year: "2027").status, 1, "next year the block is stale")
        XCTAssertEqual(try gen([dir.path], year: "2027").status, 0)
        readme = try read(dir)
        XCTAssertTrue(readme.contains("Copyright © 2026–2027 Bruce Kang (https://github.com/Bruce-BC)."), readme)
        XCTAssertFalse(readme.contains("@"))
    }

    func testNothingOutsideTheBlockChanges() throws {
        let before = "# zonepad\n\nintro © 2020 keep\n\n<!-- support:begin -->\nold\n<!-- support:end -->\n\n- rest\n\n<!-- copyright:begin -->\nold line\n<!-- copyright:end -->\n"
        let dir = try scratch(json, readme: before)
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertEqual(try gen([dir.path], year: "2026").status, 0)
        let after = try read(dir)
        func outside(_ s: String) -> [String] {
            var out: [String] = [], skip = false
            for l in s.components(separatedBy: "\n") {
                if l.hasPrefix("<!-- copyright:begin") { skip = true; continue }
                if l.hasPrefix("<!-- copyright:end") { skip = false; continue }
                if l.hasPrefix("<!-- support:begin") { skip = true; continue }
                if l.hasPrefix("<!-- support:end") { skip = false; continue }
                if !skip { out.append(l) }
            }
            return out
        }
        XCTAssertEqual(outside(after), outside(before))
        XCTAssertTrue(after.hasSuffix("<!-- copyright:end -->\n"))
    }

    func testCopyrightMarkersMustBeExactlyOnePair() throws {
        let support = "<!-- support:begin -->\n<!-- support:end -->\n"
        let bad = ["# z\n" + support, "# z\n" + support + "<!-- copyright:end -->\nx\n<!-- copyright:begin -->\n",
                   "# z\n" + support + "<!-- copyright:begin -->\n<!-- copyright:end -->\n<!-- copyright:begin -->\n<!-- copyright:end -->\n"]
        for text in bad {
            let dir = try scratch(json, readme: text)
            defer { try? FileManager.default.removeItem(at: dir) }
            XCTAssertEqual(try gen([dir.path], year: "2026").status, 2, text)
            XCTAssertEqual(try read(dir), text, "strict: untouched")
            let l = try gen(["--lenient", dir.path], year: "2026")
            XCTAssertEqual(l.status, 0, l.out); XCTAssertTrue(l.out.contains("warning"), l.out)
            XCTAssertFalse(try read(dir).contains("All rights reserved"), "lenient: no copyright line written")
        }
    }

    func testBadCopyrightValuesAreRefused() throws {
        for bad in [#"{"copyright": {"holder": "a@b.c", "url": "https://github.com/x", "since": 2026}}"#,
                    #"{"copyright": {"holder": "A", "url": "https://example.org/x", "since": 2026}}"#,
                    #"{"copyright": {"holder": "A", "url": "https://github.com/x", "since": "2026"}}"#,
                    #"{"copyright": {"holder": "", "url": "https://github.com/x", "since": 2026}}"#] {
            let dir = try scratch(bad)
            defer { try? FileManager.default.removeItem(at: dir) }
            let s = try gen([dir.path], year: "2026")
            XCTAssertEqual(s.status, 2, "\(bad): \(s.out)"); XCTAssertTrue(s.out.contains("copyright"), s.out)
            XCTAssertTrue(try read(dir).contains("old"), "strict: nothing written")
            XCTAssertEqual(try gen(["--lenient", dir.path], year: "2026").status, 0)
        }
    }

    func testRepositoryBlockMatchesSupportJSON() throws {
        let r = try gen(["--check", Self.root.path], year: "2026")  // the year is pinned: a new calendar year does not break this
        XCTAssertEqual(r.status, 0, "run scripts/gen-support.sh: \(r.out)")
        let readme = try text("README.md")
        XCTAssertEqual(readme.components(separatedBy: "<!-- copyright:begin").count, 2)
        XCTAssertTrue(readme.hasSuffix("<!-- copyright:end -->\n"), "the block is the very end of README")
    }

    // MARK: - bundle, licence, notices, no e-mail

    func testBuildScriptWritesThePlistKeys() throws {
        let build = try text("scripts/build-app.sh")
        XCTAssertTrue(build.contains("NSHumanReadableCopyright"))
        XCTAssertTrue(build.contains("ThirdPartyNotices.txt"))
        let check = try text("scripts/check-bundle.sh")
        XCTAssertTrue(check.contains("NSHumanReadableCopyright") && check.contains("ThirdPartyNotices.txt"))
    }

    func testLicenseFile() throws {
        let license = try text("LICENSE")
        XCTAssertTrue(license.hasPrefix(CopyrightNotice.zonepad.longLine(buildYear: 2026)), "starts with the long line")
        XCTAssertTrue(license.contains("All rights reserved"))
        for word in ["reverse engineer", "AS IS", "redistribut", "free"] { XCTAssertTrue(license.contains(word), word) }
        XCTAssertFalse(license.contains("MIT License") || license.contains("Apache"))
    }

    func testNoEmailAddressInTheCopyrightPlaces() throws {
        let re = /[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/
        for path in ["LICENSE", "support.json", "docs/legal/privacy.md", "Resources/ThirdPartyNotices.txt"] {
            let t = try text(path)
            XCTAssertNil(t.firstMatch(of: re), path)
        }
        XCTAssertFalse(try text("README.md").contains("Bruce Kang <"))
    }

    func testPrivacyEndsWithTheShortLine() throws {
        let t = try text("docs/legal/privacy.md").trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertTrue(t.hasSuffix(CopyrightNotice.zonepad.shortLine(buildYear: 2026)), String(t.suffix(80)))
    }

    func testEulaIsUntouched() throws {
        XCTAssertTrue(try text("docs/legal/eula.md").contains("TODO(user)"), "EULA stays on hold")
    }

    /// ZP-107: every package in Package.resolved has a notice (and nothing else does).
    func testNoticesCoverEveryResolvedPackage() throws {
        let data = try Data(contentsOf: Self.root.appendingPathComponent("Package.resolved"))
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let pins = try XCTUnwrap(object["pins"] as? [[String: Any]])
        var resolved = Set<String>()
        for pin in pins {
            let location = try XCTUnwrap(pin["location"] as? String)
            var name = URL(string: location)?.lastPathComponent ?? location
            if name.hasSuffix(".git") { name.removeLast(4) }
            resolved.insert(name.lowercased())
        }
        let notices = try text("Resources/ThirdPartyNotices.txt")
        var listed = Set<String>()
        for line in notices.components(separatedBy: "\n") where line.hasPrefix("== ") && line.hasSuffix(" ==") {
            let inner = line.dropFirst(3).dropLast(3).split(separator: " ")
            if let n = inner.first { listed.insert(n.lowercased()) }
        }
        XCTAssertFalse(resolved.isEmpty)
        XCTAssertEqual(listed, resolved)
        XCTAssertTrue(notices.contains("tomldecoder".isEmpty ? "" : "TOMLDecoder 0.4.5"))
        XCTAssertTrue(notices.contains("https://github.com/dduan/TOMLDecoder"))
        XCTAssertTrue(notices.contains("Copyright (c) 2019 TOMLDecoder contributors"))
        XCTAssertTrue(notices.contains("THE SOFTWARE IS PROVIDED \"AS IS\""), "the full licence text")
    }

    func testNoticesGeneratorIsUpToDate() throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [Self.root.appendingPathComponent("scripts/gen-notices.sh").path, "--check"]
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
        try p.run(); p.waitUntilExit()
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        // the checkout is absent on a machine that never resolved packages: the script says so with exit 3, not a mismatch
        XCTAssertTrue([0, 3].contains(p.terminationStatus), out)
    }
}
