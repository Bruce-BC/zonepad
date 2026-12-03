import XCTest
@testable import ZonepadCore

final class PresetGridTests: XCTestCase {
    func testAllNineDefaultsExistWithSpecShapes() {
        XCTAssertEqual(Set(DefaultPresets.all.keys), Set(PresetKey.allCases).subtracting(PresetKey.custom))  // z x c start empty
        XCTAssertEqual(DefaultPresets.all[.three]!.zones, [1,2,4,5])  // §16.24 `12/qw`
        XCTAssertEqual(DefaultPresets.all[.q]!.cells(of: 5), CellRect(col: 1, row: 1, width: 1, height: 1))  // §16.20 `w`
        XCTAssertEqual(DefaultPresets.all[.w]!.cells(of: 1), CellRect(col: 0, row: 0, width: 2, height: 2))
        XCTAssertEqual(DefaultPresets.all[.e]!.cells(of: 1), CellRect(col: 0, row: 0, width: 2, height: 2))
        XCTAssertEqual(DefaultPresets.all[.a]!.columns, 3); XCTAssertEqual(DefaultPresets.all[.d]!.rows, 3)
    }
    func testQuadMergeRule() {  // §16.24: 1 2 / q w = slots 1 2 4 5
        let g = DefaultPresets.all[.three]!
        XCTAssertEqual(g.rectangle(for: [1,2]), CellRect(col: 0, row: 0, width: 2, height: 1))
        XCTAssertEqual(g.rectangle(for: [1,4]), CellRect(col: 0, row: 0, width: 1, height: 2))  // 1+q
        XCTAssertNotNil(g.rectangle(for: [2,5])); XCTAssertNotNil(g.rectangle(for: [4,5]))  // 2+w · q+w
        // §16.11: former nil results now take the enclosing rectangle
        XCTAssertEqual(g.rectangle(for: [1,5]), CellRect(col: 0, row: 0, width: 2, height: 2)); XCTAssertEqual(g.rectangle(for: [2,4]), CellRect(col: 0, row: 0, width: 2, height: 2))
        XCTAssertEqual(g.rectangle(for: [1,2,4]), CellRect(col: 0, row: 0, width: 2, height: 2))
        XCTAssertEqual(g.rectangle(for: [1,2,4,5]), CellRect(col: 0, row: 0, width: 2, height: 2))
    }
    /// The pre-v1.1 sixths grid `1 2 5 / 3 4 6`, still valid when a user writes it (§16.20).
    static let oldSixths = try! PresetGrid(name: "sixths", rows: ["1 2 5", "3 4 6"])
    func testSixthsMergeRule() {
        let g = Self.oldSixths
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
    private func enc(_ k: PresetKey, _ z: Set<Int>) -> Set<Int>? {
        (k == .q ? PresetGridTests.oldSixths : DefaultPresets.all[k]!).enclosingZones(for: z)  // q: the user-written 125/346
    }
    func testQuartersDiagonalIsWhole() {
        let g = DefaultPresets.all[.three]!
        for z: Set<Int> in [[1,5],[2,4]] {  // §16.24: 1+w · 2+q
            XCTAssertEqual(g.rectangle(for: z), CellRect(col: 0, row: 0, width: 2, height: 2))
            XCTAssertEqual(g.enclosingZones(for: z), [1,2,4,5])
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
        XCTAssertEqual(enc(.three, [1,2]), [1,2]); XCTAssertEqual(enc(.three, [1,4]), [1,4])  // 1+q
        XCTAssertEqual(enc(.three, [1,2,4,5]), [1,2,4,5])
    }
}

// MARK: - §16.20 ZP-49 zone keys `1 2 3 q w e a s d`, 6-split `123/qwe`

final class GridCharacterTests: XCTestCase {
    let six = DefaultPresets.all[.q]!

    func testSixSplitGridSlots() throws {
        XCTAssertEqual(six.zones, [1, 2, 3, 4, 5, 6])
        XCTAssertEqual(six.zones.map { six.label(for: $0) }, ["1", "2", "3", "q", "w", "e"])
        XCTAssertEqual(six.cells(of: 3), CellRect(col: 2, row: 0, width: 1, height: 1))
        XCTAssertEqual(six.cells(of: 4), CellRect(col: 0, row: 1, width: 1, height: 1))  // q
        XCTAssertEqual(six.cells(of: 6), CellRect(col: 2, row: 1, width: 1, height: 1))  // e
        // the zone keys are the physical keys the grid wrote
        XCTAssertEqual(six.zone(forKey: .q), 4); XCTAssertEqual(six.zone(forKey: .w), 5); XCTAssertEqual(six.zone(forKey: .e), 6)
        XCTAssertEqual(six.zone(forKey: .digit1), 1)
        XCTAssertNil(six.zone(forKey: .digit4), "4 is not written in 123/qwe")
        XCTAssertNil(six.zone(forKey: .a))
        // the slot table: 1 2 3 q w e a s d = 1…9, digits 4–9 the same slots
        let g = try PresetGrid(name: "x", rows: ["123", "qwe", "asd"])
        XCTAssertEqual(g.zones, Array(1...9))
        XCTAssertEqual(g.zones.map { g.label(for: $0) }, ["1", "2", "3", "q", "w", "e", "a", "s", "d"])
        let digits = try PresetGrid(name: "x", rows: ["1 2 3", "4 5 6", "7 8 9"])
        XCTAssertEqual(digits.cells(of: 7), g.cells(of: 7))
        XCTAssertEqual(digits.label(for: 7), "7")
        // spaced, unspaced and upper-case rows read alike
        XCTAssertEqual(try PresetGrid(name: "sixths", rows: ["1 2 3", "Q W E"]), six)
        // §16.24: the 4-way split writes 1 2 q w too; the other defaults keep their digits
        XCTAssertEqual(DefaultPresets.all[.three]!.zones.map { DefaultPresets.all[.three]!.label(for: $0) }, ["1", "2", "q", "w"])
        XCTAssertEqual(DefaultPresets.all[.w]!.zones.map { DefaultPresets.all[.w]!.label(for: $0) }, ["1", "2", "3"])
    }
    func testSixSplitLeftTwoThirds() {
        XCTAssertEqual(six.enclosingZones(for: [1, 5]), [1, 2, 4, 5])  // 1+w
        XCTAssertEqual(six.enclosingZones(for: [4, 2]), [1, 2, 4, 5])  // q+2
        XCTAssertEqual(six.rectangle(for: [1, 5]), CellRect(col: 0, row: 0, width: 2, height: 2))
    }
    func testSixSplitRightTwoThirds() {
        XCTAssertEqual(six.enclosingZones(for: [5, 3]), [2, 3, 5, 6])  // w+3
        XCTAssertEqual(six.enclosingZones(for: [2, 6]), [2, 3, 5, 6])  // 2+e
        XCTAssertEqual(six.rectangle(for: [2, 6]), CellRect(col: 1, row: 0, width: 2, height: 2))
    }
    func testSixSplitDiagonalWhole() {
        XCTAssertEqual(six.enclosingZones(for: [1, 6]), [1, 2, 3, 4, 5, 6])  // 1+e
        XCTAssertEqual(six.enclosingZones(for: [4, 3]), [1, 2, 3, 4, 5, 6])  // q+3
        XCTAssertEqual(six.enclosingZones(for: [1, 3]), [1, 2, 3])          // top row
        XCTAssertEqual(six.enclosingZones(for: [4, 6]), [4, 5, 6])          // bottom row
        XCTAssertEqual(six.enclosingZones(for: [1, 4]), [1, 4])             // left third
    }
    func testGridDuplicateSlot() {
        XCTAssertThrowsError(try PresetGrid(name: "x", rows: ["1 2 q", "4 w e"])) {
            XCTAssertEqual($0 as? GridError, .duplicateSlot("q", "4"))
        }
        XCTAssertThrowsError(try PresetGrid(name: "x", rows: ["1x"])) { XCTAssertEqual($0 as? GridError, .invalidCell("x")) }
    }
    func testReadingOrder() throws {
        XCTAssertEqual(six.readingOrder, [1, 2, 3, 4, 5, 6])
        XCTAssertEqual(PresetGridTests.oldSixths.readingOrder, [1, 2, 5, 3, 4, 6])
        XCTAssertEqual(DefaultPresets.all[.w]!.readingOrder, [1, 2, 3])
    }
}

