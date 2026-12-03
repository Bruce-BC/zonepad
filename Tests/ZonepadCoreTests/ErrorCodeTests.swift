import Foundation
import XCTest
@testable import ZonepadCore

/// Spec §21.1 ZP-70: the `ZE` code table — the source of truth in `ErrorCode.swift`, checked against the spec table.
final class ErrorCodeTests: XCTestCase {
    static var specURL: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/superpowers/specs/2026-12-02-zonepad-design.md")
    }

    /// The codes in the §21.1 table rows (`| area | ZE1xx | ZE101 … |`).
    static func specCodes() throws -> [String] {
        let text = try String(contentsOf: specURL, encoding: .utf8)
        guard let start = text.range(of: "### 21.1 ") else { XCTFail("§21.1 not found"); return [] }
        let rest = text[start.upperBound...]
        let end = rest.range(of: "\n### ")?.lowerBound ?? rest.endIndex
        var codes: [String] = []
        for line in rest[..<end].split(separator: "\n") where line.hasPrefix("|") {
            let ns = String(line) as NSString
            let re = try NSRegularExpression(pattern: "ZE[0-9]{3}")
            for m in re.matches(in: String(line), range: NSRange(location: 0, length: ns.length)) {
                codes.append(ns.substring(with: m.range))
            }
        }
        return codes
    }

    func testCodesMatchSpecTable() throws {
        let spec = try Self.specCodes()
        XCTAssertFalse(spec.isEmpty)
        XCTAssertEqual(Set(spec).count, spec.count, "the spec table lists a code twice")
        XCTAssertEqual(Set(spec), Set(ErrorCode.allCases.map(\.rawValue)),
                       "spec §21.1 table and ErrorCode.swift differ")
        XCTAssertEqual(Set(ErrorCode.allCases.map(\.rawValue)).count, ErrorCode.allCases.count, "duplicate raw values")
    }

    func testCodePrefixMatchesArea() {
        let re = try! NSRegularExpression(pattern: "^ZE[1-79][0-9]{2}$")
        for c in ErrorCode.allCases {
            let r = c.rawValue
            XCTAssertNotNil(re.firstMatch(in: r, range: NSRange(location: 0, length: r.utf16.count)), r)
            XCTAssertEqual(Int(String(Array(r)[2])), c.area.rawValue, r)
            XCTAssertFalse(c.summary.isEmpty, r)
            XCTAssertFalse(c.summary.contains("\n"), r)
        }
        XCTAssertEqual(ErrorCode.ze701.area, .cli)
        XCTAssertEqual(ErrorCode.ze902.area, .internalError)
        XCTAssertEqual(ErrorCode.targetFullScreen, "ZE307", "Task 3h's constant keeps its value")
    }

    func testConfigErrorsCarryTheirCode() {
        XCTAssertThrowsError(try ConfigurationLoader.parse("prefix = ")) { e in
            XCTAssertEqual((e as? ConfigError)?.code, .ze401)
        }
        XCTAssertThrowsError(try ConfigurationLoader.parse("gap = -1")) { e in
            XCTAssertEqual((e as? ConfigError)?.code, .ze402)
        }
        XCTAssertThrowsError(try ConfigurationLoader.parse("prefix = \"alt+tab\"\n[focus_control]\nprefix = \"alt+tab\"")) { e in
            XCTAssertEqual((e as? ConfigError)?.code, .ze403)
        }
    }

    /// §21.2 / §21.5 options: `[debug] log_level`, `[report] issues_repo`.
    func testLogLevelAndIssuesRepoOptions() throws {
        XCTAssertEqual(ZonepadConfiguration.defaults.logLevel, .info)
        XCTAssertEqual(ZonepadConfiguration.defaults.reportIssuesRepo, "")
        let (c, _) = try ConfigurationLoader.parse("[debug]\nlog_level = \"debug\"\n[report]\nissues_repo = \"someone/zonepad-issues\"")
        XCTAssertEqual(c.logLevel, .debug)
        XCTAssertEqual(c.reportIssuesRepo, "someone/zonepad-issues")
        XCTAssertThrowsError(try ConfigurationLoader.parse("[debug]\nlog_level = \"trace\""))
        XCTAssertThrowsError(try ConfigurationLoader.parse("[report]\nissues_repo = \"https://github.com/x/y\""))
        XCTAssertTrue(LogLevel.error < LogLevel.warn && LogLevel.warn < LogLevel.info && LogLevel.info < LogLevel.debug)
    }
}
