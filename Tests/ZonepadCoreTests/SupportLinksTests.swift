import XCTest
@testable import ZonepadCore

/// spec §26.6 (Task 6d): one link file, `support.json`, for the app menu, the settings window's Support tab, the CLI,
/// the README badges and the public repository's `FUNDING.yml`. An empty (or wrong) value hides that entry everywhere:
/// never a broken link.
final class SupportLinksTests: XCTestCase {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    func parse(_ text: String) -> (links: SupportLinks, problems: [String]) { SupportLinks.parse(Data(text.utf8)) }

    func testEmptyValuesHideBoth() {
        let r = parse(#"{"github_sponsors": "", "ko_fi": ""}"#)
        XCTAssertEqual(r.links, SupportLinks())
        XCTAssertNil(r.links.githubSponsors); XCTAssertNil(r.links.koFi)
        XCTAssertTrue(r.links.isEmpty)
        XCTAssertEqual(r.problems, [])
    }

    func testFilledValuesGiveBothLinks() {
        let r = parse(#"{"github_sponsors": "https://github.com/sponsors/someone", "ko_fi": "https://ko-fi.com/someone"}"#)
        XCTAssertEqual(r.links.githubSponsors?.absoluteString, "https://github.com/sponsors/someone")
        XCTAssertEqual(r.links.koFi?.absoluteString, "https://ko-fi.com/someone")
        XCTAssertEqual(r.links.githubSponsorsUser, "someone"); XCTAssertEqual(r.links.koFiUser, "someone")
        XCTAssertEqual(r.problems, [])
        XCTAssertFalse(r.links.isEmpty)
    }

    func testOneSetOneEmpty() {
        let r = parse(#"{"github_sponsors": "", "ko_fi": "https://ko-fi.com/a_b1"}"#)
        XCTAssertNil(r.links.githubSponsors)
        XCTAssertEqual(r.links.koFi?.absoluteString, "https://ko-fi.com/a_b1")
    }

    /// A value that is not that service's page is dropped (hidden) and named — never opened as a broken link.
    func testWrongValuesAreHiddenAndReported() {
        for bad in ["http://github.com/sponsors/x", "https://github.com/x", "github.com/sponsors/x", "https://evil.example/sponsors/x",
                    "https://github.com/sponsors/", "https://github.com/sponsors/x/y", "https://github.com/sponsors/te_st",
                    "https://wwwgithub.com/sponsors/x"] {
            let r = parse(#"{"github_sponsors": "\#(bad)", "ko_fi": ""}"#)
            XCTAssertNil(r.links.githubSponsors, bad)
            XCTAssertEqual(r.problems.count, 1, bad)
            XCTAssertTrue(r.problems.first?.contains("github_sponsors") == true, bad)
        }
        let k = parse(#"{"github_sponsors": "", "ko_fi": "https://ko-fi.example/x"}"#)
        XCTAssertNil(k.links.koFi); XCTAssertTrue(k.problems.first?.contains("ko_fi") == true)
        // a trailing slash is the same page
        XCTAssertEqual(parse(#"{"ko_fi": "https://ko-fi.com/x/"}"#).links.koFiUser, "x")
    }

    func testBrokenOrMissingFileHidesBoth() {
        XCTAssertTrue(parse("not json").links.isEmpty)
        XCTAssertEqual(parse("not json").problems.count, 1)
        XCTAssertTrue(parse("{}").links.isEmpty, "missing keys = empty")
        XCTAssertEqual(parse("{}").problems, [])
        XCTAssertTrue(parse(#"{"github_sponsors": 3}"#).links.isEmpty)
        XCTAssertTrue(SupportLinks.load(contentsOf: nil).links.isEmpty)
        XCTAssertTrue(SupportLinks.load(contentsOf: URL(fileURLWithPath: "/nonexistent/support.json")).links.isEmpty)
    }

    /// The repository's file: the addresses the user sent (`81b71cb`), already in the canonical form — no problem, no
    /// tidying needed (the app and the README show exactly these).
    func testRepositoryFileHoldsCanonicalLinks() throws {
        let url = Self.root.appendingPathComponent("support.json")
        let r = SupportLinks.load(contentsOf: url)
        XCTAssertEqual(r.problems, [])
        let dict = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertEqual(r.links.githubSponsors?.absoluteString ?? "", (dict[SupportLinks.githubSponsorsKey] as? String) ?? "")
        XCTAssertEqual(r.links.koFi?.absoluteString ?? "", (dict[SupportLinks.koFiKey] as? String) ?? "")
    }

    // MARK: - scripts/gen-support.sh: README badges and FUNDING.yml from the same file

    /// A scratch repository: support.json, a README with the markers, the script.
    func scratch(_ json: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zp-support-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try json.write(to: dir.appendingPathComponent("support.json"), atomically: true, encoding: .utf8)
        try "# zonepad\n\n<!-- support:begin -->\nold\n<!-- support:end -->\n\n- rest\n\n<!-- copyright:begin -->\nstale text\n<!-- copyright:end -->\n"
            .write(to: dir.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        return dir
    }

    @discardableResult
    func gen(_ args: [String]) throws -> (status: Int32, out: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [Self.root.appendingPathComponent("scripts/gen-support.sh").path] + args
        let pipe = Pipe()
        p.standardOutput = pipe; p.standardError = pipe
        try p.run(); p.waitUntilExit()
        return (p.terminationStatus, String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
    }

    func read(_ dir: URL, _ path: String) throws -> String {
        try String(contentsOf: dir.appendingPathComponent(path), encoding: .utf8)
    }

    func testGeneratorEmptyHidesBadgesAndFunding() throws {
        let dir = try scratch(#"{"github_sponsors": "", "ko_fi": ""}"#)
        defer { try? FileManager.default.removeItem(at: dir) }
        let r = try gen([dir.path])
        XCTAssertEqual(r.status, 0, r.out)
        let readme = try read(dir, "README.md")
        XCTAssertFalse(readme.contains("old"))
        XCTAssertFalse(readme.contains("]("), "no badge, no link: \(readme)")
        XCTAssertTrue(readme.contains("<!-- support:begin") && readme.contains("<!-- support:end -->") && readme.contains("- rest"))
        let funding = try read(dir, "docs/public-repo/.github/FUNDING.yml")
        XCTAssertFalse(funding.contains("github:") || funding.contains("ko_fi:"), funding)
        // the same input twice: nothing changes, and --check agrees
        try gen([dir.path])
        XCTAssertEqual(try read(dir, "README.md"), readme)
        XCTAssertEqual(try gen(["--check", dir.path]).status, 0)
    }

    func testGeneratorFilledShowsBothInOrder() throws {
        let dir = try scratch(#"{"github_sponsors": "https://github.com/sponsors/someone", "ko_fi": "https://ko-fi.com/other"}"#)
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertEqual(try gen([dir.path]).status, 0)
        let readme = try read(dir, "README.md")
        let sponsors = try XCTUnwrap(readme.range(of: "](https://github.com/sponsors/someone)"))
        let kofi = try XCTUnwrap(readme.range(of: "](https://ko-fi.com/other)"))
        XCTAssertLessThan(sponsors.lowerBound, kofi.lowerBound, "Sponsors first")
        let funding = try read(dir, "docs/public-repo/.github/FUNDING.yml")
        XCTAssertTrue(funding.contains("\ngithub: someone\n") && funding.contains("\nko_fi: other\n"), funding)
        // only one filled
        try #"{"github_sponsors": "", "ko_fi": "https://ko-fi.com/other"}"#
            .write(to: dir.appendingPathComponent("support.json"), atomically: true, encoding: .utf8)
        XCTAssertEqual(try gen(["--check", dir.path]).status, 1, "README now stale")
        XCTAssertEqual(try gen([dir.path]).status, 0)
        let one = try read(dir, "README.md")
        XCTAssertFalse(one.contains("github.com/sponsors")); XCTAssertTrue(one.contains("](https://ko-fi.com/other)"))
        XCTAssertFalse(try read(dir, "docs/public-repo/.github/FUNDING.yml").contains("github:"))
    }

    /// The generator refuses the values the app would hide, so the README never links what the app does not.
    func testGeneratorRefusesAWrongValue() throws {
        let dir = try scratch(#"{"github_sponsors": "https://example.org/pay", "ko_fi": ""}"#)
        defer { try? FileManager.default.removeItem(at: dir) }
        let r = try gen([dir.path])
        XCTAssertNotEqual(r.status, 0)
        XCTAssertTrue(r.out.contains("github_sponsors"), r.out)
        XCTAssertTrue(try read(dir, "README.md").contains("old"), "nothing written")
    }

    /// The committed README block and FUNDING.yml are what support.json gives (edit support.json, then run
    /// `scripts/gen-support.sh`; `scripts/build-app.sh` runs it too).
    func testRepositoryFilesMatchSupportJSON() throws {
        let r = try gen(["--check", Self.root.path])
        XCTAssertEqual(r.status, 0, "run scripts/gen-support.sh: \(r.out)")
    }

    // MARK: - Task 6d fix round 1

    /// M2: spaces, host case, `www.`, query and fragment are tidied the same way in the app and the generator; the
    /// account name keeps its case.
    func testValuesAreNormalised() {
        let cases: [(String, String)] = [
            ("  https://github.com/sponsors/Bruce-BC  ", "https://github.com/sponsors/Bruce-BC"),
            ("https://GitHub.COM/sponsors/Bruce-BC", "https://github.com/sponsors/Bruce-BC"),
            ("https://www.github.com/sponsors/Bruce-BC", "https://github.com/sponsors/Bruce-BC"),
            ("https://github.com/sponsors/Bruce-BC?o=esb", "https://github.com/sponsors/Bruce-BC"),
            ("https://github.com/sponsors/Bruce-BC#top", "https://github.com/sponsors/Bruce-BC"),
            ("HTTPS://github.com/sponsors/Bruce-BC/", "https://github.com/sponsors/Bruce-BC"),
        ]
        for (raw, want) in cases {
            let r = parse(#"{"github_sponsors": "\#(raw)"}"#)
            XCTAssertEqual(r.links.githubSponsors?.absoluteString, want, raw); XCTAssertEqual(r.problems, [], raw)
        }
        let k = parse(#"{"ko_fi": " https://WWW.Ko-fi.com/Sentim2?ref=x "}"#)
        XCTAssertEqual(k.links.koFi?.absoluteString, "https://ko-fi.com/Sentim2", "the name keeps its case")
        XCTAssertEqual(SupportLinks.normalised("   "), "")
    }

    /// The generator normalises exactly like the app (one README for every spelling of the same address).
    func testGeneratorNormalisesLikeTheApp() throws {
        for (raw, want) in [("  https://GitHub.com/sponsors/Bruce-BC?x=1 ", "https://github.com/sponsors/Bruce-BC"),
                            ("https://www.github.com/sponsors/Bruce-BC#a", "https://github.com/sponsors/Bruce-BC")] {
            let dir = try scratch(#"{"github_sponsors": "\#(raw)", "ko_fi": " https://www.ko-fi.com/sentim2 "}"#)
            defer { try? FileManager.default.removeItem(at: dir) }
            let r = try gen([dir.path])
            XCTAssertEqual(r.status, 0, r.out)
            XCTAssertTrue(r.out.contains("warning"), "a spelling that was tidied is pointed out: \(r.out)")
            let readme = try read(dir, "README.md")
            XCTAssertTrue(readme.contains("](\(want))") && readme.contains("](https://ko-fi.com/sentim2)"), readme)
            XCTAssertEqual(SupportLinks.parse(Data(#"{"github_sponsors": "\#(raw)"}"#.utf8)).links.githubSponsors?.absoluteString, want)
        }
    }

    /// M1: anything but one begin line before one end line leaves README untouched (strict: an error; lenient: a warning).
    func testReadmeNeedsExactlyOneMarkerPairInOrder() throws {
        let bad = [
            "# zonepad\n\n<!-- support:end -->\nold\n<!-- support:begin -->\n\n- rest\n- more\n",
            "# zonepad\n<!-- support:begin -->\na\n<!-- support:end -->\n- mid\n<!-- support:begin -->\nb\n<!-- support:end -->\n- rest\n",
            "# zonepad\n\n- no markers\n",
            "# zonepad\n <!-- support:begin -->\n<!-- support:end -->\n",
        ]
        for text in bad {
            let dir = try scratch(#"{"github_sponsors": "https://github.com/sponsors/a", "ko_fi": ""}"#)
            defer { try? FileManager.default.removeItem(at: dir) }
            try text.write(to: dir.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
            XCTAssertEqual(try gen([dir.path]).status, 2, text)
            XCTAssertEqual(try read(dir, "README.md"), text, "strict: untouched")
            let lenient = try gen(["--lenient", dir.path])
            XCTAssertEqual(lenient.status, 0, lenient.out)
            XCTAssertTrue(lenient.out.contains("warning"), lenient.out)
            XCTAssertEqual(try read(dir, "README.md"), text, "lenient: untouched")
            XCTAssertTrue(try read(dir, "docs/public-repo/.github/FUNDING.yml").contains("github: a"), "FUNDING still follows")
        }
    }

    /// A scratch repository that also holds the build script (its `--support-only` step is the one the build runs).
    func scratchWithBuildScript(_ json: String, readme: String) throws -> URL {
        let dir = try scratch(json)
        try readme.write(to: dir.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        let scripts = dir.appendingPathComponent("scripts")
        try FileManager.default.createDirectory(at: scripts, withIntermediateDirectories: true)
        for name in ["build-app.sh", "gen-support.sh"] {
            try FileManager.default.copyItem(at: Self.root.appendingPathComponent("scripts/\(name)"),
                                             to: scripts.appendingPathComponent(name))
        }
        return dir
    }

    func buildSupportStep(_ dir: URL) throws -> (status: Int32, out: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [dir.appendingPathComponent("scripts/build-app.sh").path, "--support-only"]
        let pipe = Pipe()
        p.standardOutput = pipe; p.standardError = pipe
        try p.run(); p.waitUntilExit()
        return (p.terminationStatus, String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
    }

    /// I1: the build never stops on a support-link problem — markers removed, or a value that is wrong / needs tidying:
    /// exit 0, a warning, README unchanged.
    func testBuildCarriesOnWithAWarning() throws {
        let canonical = "# zonepad\n\n<!-- support:begin — generated from support.json by scripts/gen-support.sh; edit support.json, not this block -->\n"
            + "[![Sponsor on GitHub](https://img.shields.io/badge/Sponsor-GitHub-ea4aaa?logo=githubsponsors&logoColor=white)](https://github.com/sponsors/Bruce-BC)\n"
            + "<!-- support:end -->\n\n- rest\n"
        let cases: [(String, String)] = [
            // markers removed by hand
            (#"{"github_sponsors": "https://github.com/sponsors/Bruce-BC", "ko_fi": ""}"#, "# zonepad\n\n- rest, no markers\n"),
            // a www. / spaced spelling of the same address: tidied, pointed out, README already right
            (#"{"github_sponsors": " https://www.github.com/sponsors/Bruce-BC ", "ko_fi": ""}"#, canonical),
            // a wrong value: hidden with a warning (README already without it)
            (#"{"github_sponsors": "https://github.com/sponsors/Bruce-BC", "ko_fi": "https://example.org/x"}"#, canonical),
            // not JSON at all
            ("not json", canonical),
        ]
        for (json, readme) in cases {
            let dir = try scratchWithBuildScript(json, readme: readme)
            defer { try? FileManager.default.removeItem(at: dir) }
            let r = try buildSupportStep(dir)
            XCTAssertEqual(r.status, 0, "\(json): \(r.out)")
            XCTAssertTrue(r.out.contains("warning"), "\(json): \(r.out)")
            XCTAssertEqual(try read(dir, "README.md"), readme, "\(json): README unchanged")
        }
    }

    /// M3: nothing is rewritten when nothing changed (the file keeps its modification date).
    func testUnchangedFilesAreNotRewritten() throws {
        let dir = try scratch(#"{"github_sponsors": "https://github.com/sponsors/a", "ko_fi": ""}"#)
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertEqual(try gen([dir.path]).status, 0)
        let readme = dir.appendingPathComponent("README.md"), funding = dir.appendingPathComponent("docs/public-repo/.github/FUNDING.yml")
        let old = Date(timeIntervalSince1970: 1_000_000)
        for f in [readme, funding] { try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: f.path) }
        XCTAssertEqual(try gen([dir.path]).status, 0)
        for f in [readme, funding] {
            let d = try FileManager.default.attributesOfItem(atPath: f.path)[.modificationDate] as? Date
            XCTAssertEqual(d, old, f.lastPathComponent)
        }
    }
}
