import XCTest
@testable import ZonepadCore

/// spec §16.24 ZP-98: the default 4-way split is `1 2` / `q w` (zones 1 2 4 5, §16.20 slots), the merges follow
/// §16.11, and addresses written for the old `12/34` grid never land somewhere else without a word.
final class QuarterKeysTests: XCTestCase {
    var g: PresetGrid { DefaultPresets.all[.three]! }

    func testDefaultGridIsOneTwoQW() {
        XCTAssertEqual(g.zones, [1, 2, 4, 5])
        XCTAssertEqual(g.readingOrder.map { g.label(for: $0) }, ["1", "2", "q", "w"])
        XCTAssertEqual(g.cells(of: 1), CellRect(col: 0, row: 0, width: 1, height: 1))
        XCTAssertEqual(g.cells(of: 2), CellRect(col: 1, row: 0, width: 1, height: 1))
        XCTAssertEqual(g.cells(of: 4), CellRect(col: 0, row: 1, width: 1, height: 1))  // q = bottom left
        XCTAssertEqual(g.cells(of: 5), CellRect(col: 1, row: 1, width: 1, height: 1))  // w = bottom right
        XCTAssertNil(g.cells(of: 3))
        XCTAssertEqual(g.rowSpecs, ["1 2", "q w"])
    }

    /// The table in §16.24: top · bottom · left · right · whole (both diagonals).
    func testMerges() {
        let top = CellRect(col: 0, row: 0, width: 2, height: 1), bottom = CellRect(col: 0, row: 1, width: 2, height: 1)
        let left = CellRect(col: 0, row: 0, width: 1, height: 2), right = CellRect(col: 1, row: 0, width: 1, height: 2)
        let whole = CellRect(col: 0, row: 0, width: 2, height: 2)
        XCTAssertEqual(g.rectangle(for: [1, 2]), top)
        XCTAssertEqual(g.rectangle(for: [4, 5]), bottom)  // q+w
        XCTAssertEqual(g.rectangle(for: [1, 4]), left)  // 1+q
        XCTAssertEqual(g.rectangle(for: [2, 5]), right)  // 2+w
        XCTAssertEqual(g.rectangle(for: [1, 5]), whole)  // 1+w
        XCTAssertEqual(g.rectangle(for: [2, 4]), whole)  // 2+q
        XCTAssertNil(g.rectangle(for: [3]), "3 is no zone of the 4-way split")
    }

    func testAddressesPrintInTheGridsLetters() {
        func text(_ zones: Set<Int>) -> String { ZoneAddress(monitor: .index(1), preset: .three, zones: zones).text(using: g) }
        XCTAssertEqual(text([4, 5]), "1.3.qw")
        XCTAssertEqual(text([2, 5]), "1.3.2w")
        XCTAssertEqual(text([1, 2]), "1.3.12")
        XCTAssertEqual(ZoneAddress.parse("1.3.1w"), ZoneAddress.parse("1.3.15"), "letters and §16.20 digits name the same zones")
    }

    // MARK: - old addresses

    func testOldDigitsAreCaughtWithTheNewLetters() {
        let p = DefaultPresets.all
        XCTAssertEqual(QuarterKeys.oldAddress("1.3.4", presets: p), QuarterKeys.OldAddress(suggestion: "1.3.w", note: "zone 4 is now w"))
        XCTAssertEqual(QuarterKeys.oldAddress("0.3.34", presets: p), QuarterKeys.OldAddress(suggestion: "0.3.qw", note: "zones 3 4 are now q w"))
        XCTAssertEqual(QuarterKeys.oldAddress("2.3.24", presets: p)?.suggestion, "2.3.2w")
        XCTAssertEqual(QuarterKeys.oldAddress("2.3.13", presets: p)?.note, "zone 3 is now q")
        for fine in ["1.3.12", "1.3.qw", "1.3.2w", "1.q.34", "1.a.3", "garbage", "1.3."] {
            XCTAssertNil(QuarterKeys.oldAddress(fine, presets: p), fine)
        }
    }

    func testAUserWrittenDigitGridKeepsTheOldMeaning() throws {
        let c = try ConfigurationLoader.parse("[presets.3]\ngrid = [\"12\", \"34\"]\n[favorites]\nlist = [\"1.3.34\"]\n")
        XCTAssertEqual(c.warnings, [], "the user chose 12/34: no warning")
        let user = try XCTUnwrap(c.0.presets[.three])
        XCTAssertEqual(user.zones, [1, 2, 3, 4])
        XCTAssertEqual(user.cells(of: 4), CellRect(col: 1, row: 1, width: 1, height: 1), "4 is still bottom right")
        XCTAssertEqual(user.rectangle(for: [1, 4]), CellRect(col: 0, row: 0, width: 2, height: 2))
        XCTAssertEqual(c.0.favorites.first?.text(using: user), "1.3.34")
        XCTAssertNil(QuarterKeys.oldAddress("1.3.4", presets: c.0.presets), "nothing to refuse with the user's own grid")
    }

    func testFavouriteWithOldDigitsWarnsAndIsNotConverted() throws {
        let line = "favorites: preset 3 zones follow 12/qw since v1.1 — 3 → q, 4 → w"
        XCTAssertEqual(QuarterKeys.favouritesWarning, line)
        let c = try ConfigurationLoader.parse("[favorites]\nlist = [\"1.3.34\", \"1.3.12\"]\n")
        XCTAssertEqual(c.warnings, [line])
        XCTAssertEqual(c.0.favorites.first?.zones, [3, 4], "not converted")
        XCTAssertEqual(try ConfigurationLoader.parse("[favorites]\nlist = [\"1.3.12\", \"1.3.qw\", \"2.q.34\"]\n").warnings
                        .filter { $0.contains("12/qw") }, [], "no old 4-way digit")
    }
}
