import XCTest
@testable import ZonepadCore

final class PresetGridTests: XCTestCase {
    func testAllNineDefaultsExistWithSpecShapes() {
        XCTAssertEqual(Set(DefaultPresets.all.keys), Set(PresetKey.allCases))
        XCTAssertEqual(DefaultPresets.all[.three]!.zones, [1,2,3,4])
        XCTAssertEqual(DefaultPresets.all[.q]!.cells(of: 5), CellRect(col: 2, row: 0, width: 1, height: 1))
        XCTAssertEqual(DefaultPresets.all[.w]!.cells(of: 1), CellRect(col: 0, row: 0, width: 2, height: 2))
        XCTAssertEqual(DefaultPresets.all[.e]!.cells(of: 1), CellRect(col: 0, row: 0, width: 2, height: 2))
        XCTAssertEqual(DefaultPresets.all[.a]!.columns, 3); XCTAssertEqual(DefaultPresets.all[.d]!.rows, 3)
    }
    func testQuadMergeRule() {
        let g = DefaultPresets.all[.three]!
        XCTAssertEqual(g.rectangle(for: [1,2]), CellRect(col: 0, row: 0, width: 2, height: 1))
        XCTAssertEqual(g.rectangle(for: [1,3]), CellRect(col: 0, row: 0, width: 1, height: 2))
        XCTAssertNotNil(g.rectangle(for: [2,4])); XCTAssertNotNil(g.rectangle(for: [3,4]))
        // §16.11: former nil results now take the enclosing rectangle
        XCTAssertEqual(g.rectangle(for: [1,4]), CellRect(col: 0, row: 0, width: 2, height: 2)); XCTAssertEqual(g.rectangle(for: [2,3]), CellRect(col: 0, row: 0, width: 2, height: 2))
        XCTAssertEqual(g.rectangle(for: [1,2,3]), CellRect(col: 0, row: 0, width: 2, height: 2))
        XCTAssertEqual(g.rectangle(for: [1,2,3,4]), CellRect(col: 0, row: 0, width: 2, height: 2))
    }
    func testSixthsMergeRule() {
        let g = DefaultPresets.all[.q]!
        XCTAssertEqual(g.rectangle(for: [1,2,3,4]), CellRect(col: 0, row: 0, width: 2, height: 2))
        for ok: Set<Int> in [[2,5],[4,6],[5,6],[1,2,5],[3,4,6],[2,4,5,6],[1,2,3,4,5,6]] { XCTAssertNotNil(g.rectangle(for: ok), "\(ok)") }
        XCTAssertEqual(g.rectangle(for: [1,5]), CellRect(col: 0, row: 0, width: 3, height: 1))
        XCTAssertEqual(g.rectangle(for: [1,4]), CellRect(col: 0, row: 0, width: 2, height: 2))
    }
    func testUnknownZoneIsNotRectangle() { XCTAssertNil(DefaultPresets.all[.two]!.rectangle(for: [3])) }
    func testGridValidation() {
        XCTAssertThrowsError(try PresetGrid(name: "x", rows: [])) { XCTAssertEqual($0 as? GridError, .empty) }
        XCTAssertThrowsError(try PresetGrid(name: "x", rows: ["1 2", "3"])) { XCTAssertEqual($0 as? GridError, .raggedRows(row: 2)) }
        XCTAssertThrowsError(try PresetGrid(name: "x", rows: ["1 0"])) { XCTAssertEqual($0 as? GridError, .invalidCell("0")) }
        XCTAssertThrowsError(try PresetGrid(name: "x", rows: ["1 x"])) { XCTAssertEqual($0 as? GridError, .invalidCell("x")) }
        XCTAssertThrowsError(try PresetGrid(name: "x", rows: ["1 2", "2 1"])) { XCTAssertEqual($0 as? GridError, .labelNotRectangle(1)) }
        XCTAssertThrowsError(try PresetGrid(name: "x", rows: ["1 2"], columnWeights: [1])) { XCTAssertEqual($0 as? GridError, .weightCount(expected: 2, got: 1)) }
    }
    func testZoneLabelsAreOneToNine() {
        XCTAssertThrowsError(try PresetGrid(name: "x", rows: ["1 10"])) { XCTAssertEqual($0 as? GridError, .invalidCell("10")) }
        XCTAssertNoThrow(try PresetGrid(name: "x", rows: ["1 2 3 4 5 6 7 8 9"]))
    }
    func testWeightsMustBeFinite() {
        XCTAssertThrowsError(try PresetGrid(name: "x", rows: ["1 2"], columnWeights: [1, .infinity])) {
            XCTAssertEqual($0 as? GridError, .nonFiniteWeight)
        }
        XCTAssertThrowsError(try PresetGrid(name: "x", rows: ["1", "2"], rowWeights: [.nan, 1])) {
            XCTAssertEqual($0 as? GridError, .nonFiniteWeight)
        }
    }
}

final class EnclosingRectangleTests: XCTestCase {
    private func enc(_ k: PresetKey, _ z: Set<Int>) -> Set<Int>? { DefaultPresets.all[k]!.enclosingZones(for: z) }
    func testQuartersDiagonalIsWhole() {
        let g = DefaultPresets.all[.three]!
        for z: Set<Int> in [[1,4],[2,3]] {
            XCTAssertEqual(g.rectangle(for: z), CellRect(col: 0, row: 0, width: 2, height: 2))
            XCTAssertEqual(g.enclosingZones(for: z), [1,2,3,4])
        }
    }
    func testSixthsOneFourIsLeftBlock() { XCTAssertEqual(enc(.q, [1,4]), [1,2,3,4]) }
    func testSixthsTwoSixIsRightBlock() { XCTAssertEqual(enc(.q, [2,6]), [2,4,5,6]) }
    func testSixthsOneSixIsWhole() { XCTAssertEqual(enc(.q, [1,6]), [1,2,3,4,5,6]) }
    func testSixthsOneFiveIsTopRow() { XCTAssertEqual(enc(.q, [1,5]), [1,2,5]) }
    func testThirdsOneThreeIsWhole() { XCTAssertEqual(enc(.a, [1,3]), [1,2,3]) }
    func testEnclosingExpandsOverPartlyCoveredZone() throws {
        let g = try PresetGrid(name: "x", rows: ["1 2 2", "3 3 4"])
        XCTAssertEqual(g.enclosingZones(for: [1,3]), [1,2,3,4])
    }
    func testUnknownZoneStillNil() {
        XCTAssertNil(enc(.two, [3])); XCTAssertNil(enc(.three, [])); XCTAssertNil(enc(.three, [1,9]))
        XCTAssertNil(DefaultPresets.all[.three]!.rectangle(for: [1,9]))
    }
    func testPreviouslyValidMergesUnchanged() {
        XCTAssertEqual(enc(.three, [1,2]), [1,2]); XCTAssertEqual(enc(.three, [1,3]), [1,3])
        XCTAssertEqual(enc(.three, [1,2,3,4]), [1,2,3,4])
    }
}
