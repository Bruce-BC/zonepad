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
                    "https://github.com/sponsors/", "https://github.com/sponsors/x/y", "https://github.com/sponsors/x?y=1", " "] {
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

    /// The repository's file: both values empty until the user sends the addresses (spec §26.4).
    func testRepositoryFileIsEmptyForNow() throws {
        let r = SupportLinks.load(contentsOf: Self.root.appendingPathComponent("support.json"))
        XCTAssertEqual(r.problems, [])
        XCTAssertTrue(r.links.isEmpty, "fill support.json only with the addresses the user sent")
    }

    // MARK: - scripts/gen-support.sh: README badges and FUNDING.yml from the same file

    /// A scratch repository: support.json, a README with the markers, the script.
    func scratch(_ json: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zp-support-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try json.write(to: dir.appendingPathComponent("support.json"), atomically: true, encoding: .utf8)
        try "# zonepad\n\n<!-- support:begin -->\nold\n<!-- support:end -->\n\n- rest\n"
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
}
