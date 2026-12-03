import XCTest
@testable import ZonepadCore

/// spec §24.2 ZP-86: line-preserving `config.toml` edits.
final class ConfigEditorTests: XCTestCase {
    private let sample = """
    # my zonepad config
    prefix = "alt+tab"   # the chord
    gap = 1

    [overlay]
    dim = 0.25                 # 배경 어둡기
    unknown_thing = "kept"     # zonepad does not know this key

    # presets below
    [presets.q]
    name = "sixths"
    grid = ["123",
            "qwe"]

    [animation]
    mode = "ghost"
    """ + "\n"

    private func valid(_ text: String) throws(ConfigError) { _ = try ConfigurationLoader.parse(text) }

    func testCommentAndOrderPreservedOnChange() {
        let out = ConfigEditor.set(sample, table: "overlay", key: "dim", literal: "0.4")
        XCTAssertEqual(out, sample.replacingOccurrences(of: "dim = 0.25 ", with: "dim = 0.4 "))
        XCTAssertTrue(out.contains("dim = 0.4                 # 배경 어둡기"), out)
        let root = ConfigEditor.set(sample, table: nil, key: "prefix", literal: "\"ctrl+;\"")
        XCTAssertTrue(root.contains("prefix = \"ctrl+;\"   # the chord\n"), root)
        XCTAssertEqual(root.split(separator: "\n").count, sample.split(separator: "\n").count)
    }

    func testUnknownKeysKept() {
        var out = sample
        out = ConfigEditor.set(out, table: "overlay", key: "dim", literal: "0.5")
        out = ConfigEditor.set(out, table: "animation", key: "mode", literal: "\"live\"")
        XCTAssertTrue(out.contains("unknown_thing = \"kept\"     # zonepad does not know this key"))
        XCTAssertTrue(out.contains("# my zonepad config"))
        XCTAssertTrue(out.contains("grid = [\"123\",\n        \"qwe\"]"))
    }

    func testNewKeyAppendedToItsTable() {
        let out = ConfigEditor.set(sample, table: "overlay", key: "label_alpha", literal: "0.7")
        XCTAssertTrue(out.contains("unknown_thing = \"kept\"     # zonepad does not know this key\nlabel_alpha = 0.7\n\n# presets below"), out)
        let root = ConfigEditor.set(sample, table: nil, key: "modal_timeout_ms", literal: "2000")
        XCTAssertTrue(root.contains("gap = 1\nmodal_timeout_ms = 2000\n\n[overlay]"), root)
        // after a multi-line array, never inside it
        let p = ConfigEditor.set(sample, table: "presets.q", key: "cols", literal: "[1, 2, 1]")
        XCTAssertTrue(p.contains("\"qwe\"]\ncols = [1, 2, 1]\n"), p)
        XCTAssertNoThrow(try valid(p))
    }

    func testTableCreatedWhenMissing() throws {
        let out = ConfigEditor.set(sample, table: "pinning", key: "on_occupied", literal: "\"block\"")
        XCTAssertTrue(out.hasSuffix("mode = \"ghost\"\n\n[pinning]\non_occupied = \"block\"\n"), out)
        XCTAssertEqual(try ConfigurationLoader.parse(out).0.pinningOnOccupied, .block)
        // an empty file: just the table
        XCTAssertEqual(ConfigEditor.set("", table: "overlay", key: "dim", literal: "0.3"), "[overlay]\ndim = 0.3\n")
        XCTAssertEqual(ConfigEditor.set("", table: nil, key: "gap", literal: "2"), "gap = 2\n")
        // a root key into a file with only tables goes above the first header
        XCTAssertEqual(ConfigEditor.set("[overlay]\ndim = 0.3\n", table: nil, key: "gap", literal: "2"), "gap = 2\n\n[overlay]\ndim = 0.3\n")
        XCTAssertEqual(ConfigEditor.set("# c\n\n[overlay]\n", table: nil, key: "gap", literal: "2"), "# c\ngap = 2\n\n[overlay]\n")
        // a file without a final newline gets one
        XCTAssertEqual(ConfigEditor.set("gap = 1", table: nil, key: "gap", literal: "3"), "gap = 3\n")
    }

    func testResetDeletesTheLine() {
        let out = ConfigEditor.remove(sample, table: "overlay", key: "dim")
        XCTAssertFalse(out.contains("dim ="))
        XCTAssertTrue(out.contains("[overlay]\nunknown_thing"))
        XCTAssertEqual(ConfigEditor.remove(sample, table: "overlay", key: "absent"), sample)
        // a multi-line value goes whole
        let grid = ConfigEditor.remove(sample, table: "presets.q", key: "grid")
        XCTAssertFalse(grid.contains("qwe"), grid)
        XCTAssertTrue(grid.contains("name = \"sixths\"\n\n[animation]"), grid)
        // a root key is not a table key of the same name
        XCTAssertEqual(ConfigEditor.remove("[a]\nprefix = 1\n", table: nil, key: "prefix"), "[a]\nprefix = 1\n")
    }

    func testRemoveTableKeepsTheRest() throws {
        let out = ConfigEditor.removeTable(sample, table: "presets.q")
        XCTAssertFalse(out.contains("[presets.q]")); XCTAssertFalse(out.contains("sixths"))
        XCTAssertTrue(out.contains("# presets below\n[animation]") || out.contains("# presets below\n\n[animation]"), out)
        XCTAssertNoThrow(try valid(out))
        XCTAssertFalse(try ConfigurationLoader.parse(out).0.presetsInConfigFile.contains(.q))
    }

    func testDottedAndCommentedValuesAreFound() {
        XCTAssertEqual(ConfigEditor.value(in: "overlay.dim = 0.3 # c\n", table: "overlay", key: "dim"), "0.3")
        XCTAssertEqual(ConfigEditor.value(in: "[overlay]\ndim = 0.3 # c\n", table: "overlay", key: "dim"), "0.3")
        XCTAssertEqual(ConfigEditor.value(in: "x = \"a # not a comment\" # c\n", table: nil, key: "x"), "\"a # not a comment\"")
        XCTAssertEqual(ConfigEditor.value(in: "[keys]\nsession_focus = [\"a\", # w\n \"s\"]\n", table: "keys", key: "session_focus"),
                       "[\"a\", # w\n \"s\"]")
        XCTAssertNil(ConfigEditor.value(in: "# gap = 1\n", table: nil, key: "gap"))
        let set = ConfigEditor.set("x = \"a # b\"   # c\n", table: nil, key: "x", literal: "\"z\"")
        XCTAssertEqual(set, "x = \"z\"   # c\n")
    }

    func testInvalidResultKeepsTheOriginal() {
        // a chord without a modifier is a ZE402 value error: nothing is written
        let r = ConfigEditor.edit(sample, [.set(table: nil, key: "prefix", literal: "\"tab\"")], validate: valid)
        guard case .failure(let e) = r else { return XCTFail("must fail") }
        XCTAssertEqual(e.code, .ze402); XCTAssertEqual(e.line, 2)
        // a key clash is ZE403
        let clash = ConfigEditor.edit(sample, [.set(table: "keys", key: "multi", literal: "\"f\"")], validate: valid)
        guard case .failure(let e2) = clash else { return XCTFail("must fail") }
        XCTAssertEqual(e2.code, .ze403)
        // a valid edit returns the text
        let ok = ConfigEditor.edit(sample, [.set(table: "overlay", key: "dim", literal: "0.5"), .remove(table: nil, key: "gap")],
                                   validate: valid)
        guard case .success(let text) = ok else { return XCTFail("must pass") }
        XCTAssertTrue(text.contains("dim = 0.5")); XCTAssertFalse(text.contains("gap = 1"))
    }

    func testLiterals() {
        XCTAssertEqual(ConfigEditor.string("a\"b\\c\n"), "\"a\\\"b\\\\c\\n\"")
        XCTAssertEqual(ConfigEditor.number(0.1 + 0.2), "0.3")
        XCTAssertEqual(ConfigEditor.number(3), "3")
        XCTAssertEqual(ConfigEditor.number(0.85), "0.85")
        XCTAssertEqual(ConfigEditor.array(["\"a\"", "\"b\""]), "[\"a\", \"b\"]")
        XCTAssertEqual(ConfigEditor.inlineTable(["B": "\"magnet\"", "A": "\"locked\""]), "{ \"A\" = \"locked\", \"B\" = \"magnet\" }")
        XCTAssertEqual(ConfigEditor.inlineTable([:]), "{}")
    }
    /// Task 11 fix round 1: CRLF files are edited line by line and keep their line ending; a BOM stays in front.
    func testCRLFKeepsItsLineEndings() throws {
        let text = "# mine\r\ngap = 1\r\n\r\n[overlay]\r\ndim = 0.3\r\n"
        let changed = ConfigEditor.set(text, table: "overlay", key: "dim", literal: "0.4")
        XCTAssertEqual(changed, "# mine\r\ngap = 1\r\n\r\n[overlay]\r\ndim = 0.4\r\n")
        let added = ConfigEditor.set(text, table: nil, key: "cursor_follows_focus", literal: "true")
        XCTAssertEqual(added, "# mine\r\ngap = 1\r\ncursor_follows_focus = true\r\n\r\n[overlay]\r\ndim = 0.3\r\n")
        XCTAssertEqual(ConfigEditor.value(in: text, table: nil, key: "gap"), "1")
        XCTAssertEqual(ConfigEditor.remove(text, table: nil, key: "gap"), "# mine\r\n\r\n[overlay]\r\ndim = 0.3\r\n")
        XCTAssertNoThrow(try ConfigurationLoader.parse(changed))
        // a multi-line array keeps CRLF inside too
        let multi = "[favorites]\r\nlist = [\r\n  \"1.1.1\",\r\n]\r\n"
        XCTAssertEqual(ConfigEditor.set(multi, table: "favorites", key: "list", literal: "[\"1.1.2\"]"),
                       "[favorites]\r\nlist = [\"1.1.2\"]\r\n")
    }
    func testBOMStaysInFront() throws {
        let text = "\u{FEFF}gap = 1\n"
        XCTAssertEqual(ConfigEditor.value(in: text, table: nil, key: "gap"), "1")
        XCTAssertEqual(ConfigEditor.set(text, table: nil, key: "gap", literal: "2"), "\u{FEFF}gap = 2\n")
        XCTAssertEqual(ConfigEditor.set(text, table: "overlay", key: "dim", literal: "0.4"), "\u{FEFF}gap = 1\n\n[overlay]\ndim = 0.4\n")
    }
}
