import XCTest
@testable import ZonepadCore

/// spec §16.17 ZP-46 시험 (분할 편집기) and §20.1 editor rows: the pure editor state machine.
final class SplitEditorTests: XCTestCase {
    var e = SplitEditor(existing: nil, name: "custom-z")

    @discardableResult
    func press(_ k: PhysicalKey, _ mods: Modifiers = []) -> SplitEditorEffect { e.handle(k, modifiers: mods) }

    /// size → paint (return).
    func toPaint() { XCTAssertEqual(press(.returnKey), .changed); XCTAssertEqual(e.stage, .paint) }

    // MARK: - 크기 조절 경계 (1–6 · 1–4)

    func testSizeColumnsStayWithinOneToSix() {
        XCTAssertEqual(e.stage, .size)
        XCTAssertEqual(e.columnCount, 1); XCTAssertEqual(e.rowCount, 1)
        XCTAssertEqual(press(.a), .rejected(.atLimit), "1 column is the minimum")
        for n in 2...6 {
            XCTAssertEqual(press(.d), .changed)
            XCTAssertEqual(e.columnCount, n)
        }
        XCTAssertEqual(press(.d), .rejected(.atLimit), "6 columns is the maximum")
        XCTAssertEqual(press(.left), .changed, "arrow alias")
        XCTAssertEqual(press(.h), .changed, "h alias")
        XCTAssertEqual(press(.l), .changed, "l alias")
        XCTAssertEqual(press(.right), .changed, "arrow alias")
        XCTAssertEqual(e.columnCount, 6)
        XCTAssertEqual(e.cols.count, 6)
    }

    func testSizeRowsStayWithinOneToFour() {
        XCTAssertEqual(press(.w), .rejected(.atLimit), "1 row is the minimum")
        for n in 2...4 {
            XCTAssertEqual(press(.s), .changed)
            XCTAssertEqual(e.rowCount, n)
        }
        XCTAssertEqual(press(.down), .rejected(.atLimit), "4 rows is the maximum (arrow alias)")
        XCTAssertEqual(press(.up), .changed); XCTAssertEqual(press(.k), .changed); XCTAssertEqual(press(.j), .changed)
        XCTAssertEqual(e.rowCount, 3)
        XCTAssertEqual(e.rows.count, 3)
    }

    func testResizeNumbersNewCellsSoTheGridStaysValid() {
        press(.d); press(.d); press(.s)  // 3 × 2
        XCTAssertEqual(e.grid, [[1, 2, 3], [4, 5, 6]])
        XCTAssertNoThrow(try e.validated().get())
        // beyond nine zones new cells stay empty (shown, refused on save)
        press(.d); press(.d); press(.s)  // 5 × 3 = 15 cells
        XCTAssertEqual(e.grid.flatMap { $0 }.compactMap { $0 }.count, 9)
        XCTAssertEqual(e.emptyCells.count, 6)
        // shrinking drops the last column / row
        press(.a); press(.a); press(.w)
        XCTAssertEqual(e.grid, [[1, 2, 3], [4, 5, 6]])
    }

    // MARK: - 칠하기 · 사각형 선택

    func testPaintCursorAndDigit() {
        press(.d); press(.s)  // 2 × 2 → 1 2 / 3 4
        toPaint()
        XCTAssertEqual(e.cursor, GridCell(col: 0, row: 0))
        XCTAssertEqual(press(.d), .changed)
        XCTAssertEqual(e.cursor, GridCell(col: 1, row: 0))
        XCTAssertEqual(press(.d), .rejected(.atLimit), "the cursor stops at the edge")
        XCTAssertEqual(press(.digit1), .changed)
        XCTAssertEqual(e.grid, [[1, 1], [3, 4]])
        XCTAssertEqual(press(.s), .changed)
        XCTAssertEqual(press(.down), .rejected(.atLimit))
        XCTAssertEqual(press(.a), .changed)
        XCTAssertEqual(e.cursor, GridCell(col: 0, row: 1))
        XCTAssertEqual(press(.q), .rejected(.unexpectedKey), "weights are the next stage")
    }

    func testShiftExtendsTheRectangleSelection() {
        press(.d); press(.d); press(.s)  // 3 × 2
        toPaint()
        XCTAssertEqual(press(.d, .shift), .changed)
        XCTAssertEqual(press(.s, .shift), .changed)
        XCTAssertEqual(e.selection, [GridCell(col: 0, row: 0), GridCell(col: 1, row: 0),
                                     GridCell(col: 0, row: 1), GridCell(col: 1, row: 1)])
        XCTAssertEqual(press(.digit1), .changed)
        XCTAssertEqual(e.grid, [[1, 1, 3], [1, 1, 6]])
        // a plain move drops the selection back to the cursor
        XCTAssertEqual(press(.right), .changed)
        XCTAssertEqual(e.selection, [GridCell(col: 2, row: 1)])
        // shift + the aliases extend too
        XCTAssertEqual(press(.k, .shift), .changed)
        XCTAssertEqual(press(.digit2), .changed)
        XCTAssertEqual(e.grid, [[1, 1, 2], [1, 1, 2]])
        XCTAssertEqual(e.validated().map(\.zones), .success([1, 2]))
    }

    func testClearCellWithXOrDeleteInPaint() {
        press(.d)  // 1 2
        toPaint()
        XCTAssertEqual(press(.x), .changed)
        XCTAssertEqual(e.grid, [[nil, 2]])
        XCTAssertEqual(e.emptyCells, [GridCell(col: 0, row: 0)])
        press(.d)
        XCTAssertEqual(press(.delete), .changed, "delete is the alias")
        XCTAssertEqual(e.grid, [[nil, nil]])
        XCTAssertEqual(e.stage, .paint)
    }

    // MARK: - 직사각형 아닌 구역 저장 거부

    func testNonRectangleZoneIsMarkedAndRefused() {
        press(.d); press(.s)  // 1 2 / 3 4
        toPaint()
        press(.d); press(.digit1)  // 1 1 / 3 4
        press(.s); press(.digit1)  // 1 1 / 3 1  — an L
        XCTAssertEqual(e.nonRectangularCells, [GridCell(col: 0, row: 0), GridCell(col: 1, row: 0), GridCell(col: 1, row: 1)])
        XCTAssertEqual(e.validated(), .failure(.labelNotRectangle(1)))
        XCTAssertEqual(press(.returnKey), .rejected(.invalidGrid), "no step to the weights with a broken grid")
        XCTAssertEqual(e.stage, .paint)
        // an empty cell is refused as well
        press(.digit3)
        XCTAssertEqual(e.nonRectangularCells, [])
        press(.x)
        XCTAssertEqual(e.validated(), .failure(.emptyCells))
        XCTAssertEqual(press(.space), .rejected(.invalidGrid))
    }

    // MARK: - 비율

    func testWeightsNarrowAndWidenColumnsAndRows() {
        press(.d); press(.s)
        toPaint()
        XCTAssertEqual(press(.space), .changed, "space is the confirm key")
        XCTAssertEqual(e.stage, .weights)
        XCTAssertEqual(e.cols, [1, 1]); XCTAssertEqual(e.rows, [1, 1])
        XCTAssertEqual(press(.e), .changed)
        XCTAssertEqual(e.cols, [1.25, 1])
        XCTAssertEqual(press(.rightBracket), .changed, "] alias")
        XCTAssertEqual(e.cols, [1.5, 1])
        XCTAssertEqual(press(.d), .changed)  // cursor to column 2
        XCTAssertEqual(press(.q), .changed)
        XCTAssertEqual(press(.leftBracket), .changed, "[ alias")
        XCTAssertEqual(press(.q), .changed)
        XCTAssertEqual(e.cols, [1.5, 0.25])
        XCTAssertEqual(press(.q), .rejected(.atLimit), "a column never goes below the minimum weight")
        XCTAssertEqual(press(.e, .shift), .changed, "shift = the cursor's row")
        XCTAssertEqual(press(.rightBracket, .shift), .changed)
        XCTAssertEqual(e.rows, [1.5, 1])
        XCTAssertEqual(press(.s), .changed)
        XCTAssertEqual(press(.q, .shift), .changed)
        XCTAssertEqual(e.rows, [1.5, 0.75])
        XCTAssertEqual(press(.d, .shift), .rejected(.atLimit), "no selection in the weights stage; the edge stops the cursor")
    }

    // MARK: - 저장

    func testConfirmInWeightsSavesTheGrid() throws {
        press(.d); press(.d)  // 1 2 3
        toPaint()
        press(.d, .shift); press(.digit1)  // 1 1 3
        press(.returnKey)
        press(.e)
        guard case .save(let grid) = press(.returnKey) else { return XCTFail("return saves") }
        XCTAssertEqual(grid.name, "custom-z")
        XCTAssertEqual(grid.columns, 3); XCTAssertEqual(grid.rows, 1)
        XCTAssertEqual(grid.columnWeights, [1, 1.25, 1])
        XCTAssertEqual(grid.zones, [1, 3])
        XCTAssertEqual(grid.cells(of: 1), CellRect(col: 0, row: 0, width: 2, height: 1))
        XCTAssertEqual(grid.rowSpecs, ["1 1 3"])
    }

    func testExistingGridIsLoaded() {
        let w = DefaultPresets.all[.w]!  // 1 1 2 / 1 1 3
        e = SplitEditor(existing: w, name: "ignored")
        XCTAssertEqual(e.name, "main-left")
        XCTAssertEqual(e.grid, [[1, 1, 2], [1, 1, 3]])
        XCTAssertEqual(e.cols, [1, 1, 1]); XCTAssertEqual(e.rows, [1, 1])
        XCTAssertTrue(try e.validated().get().hasSameLayout(as: w))
        // a letter grid (123/qwe) comes back as its slots and keeps its letters (§16.20: zone keys q w e)
        let q = DefaultPresets.all[.q]!
        e = SplitEditor(existing: q, name: "x")
        XCTAssertEqual(e.grid, [[1, 2, 3], [4, 5, 6]])
        XCTAssertEqual(e.label(for: 4), "q")
        XCTAssertTrue(try e.validated().get().hasSameLayout(as: q))
        // a slot the existing grid did not have is written as its digit
        press(.s)  // a third row: slots 7 8 9
        XCTAssertEqual(try e.validated().get().rowSpecs, ["1 2 3", "q w e", "7 8 9"])
    }

    /// §16.24 ZP-98: the default slot 3 opens as 1 2 / q w (slots 1 2 4 5) and saves back unchanged.
    func testDefaultQuartersOpenWithTheirLetters() {
        let three = DefaultPresets.all[.three]!
        e = SplitEditor(existing: three, name: "x")
        XCTAssertEqual(e.grid, [[1, 2], [4, 5]])
        XCTAssertEqual([1, 2, 4, 5].map(e.label(for:)), ["1", "2", "q", "w"])
        XCTAssertTrue(try e.validated().get().hasSameLayout(as: three))
        XCTAssertEqual(try e.validated().get().rowSpecs, ["1 2", "q w"])
    }

    // MARK: - esc 단계 뒤로 · x 지우기

    func testEscStepsBackOneStage() {
        press(.d)
        toPaint()
        press(.returnKey)
        XCTAssertEqual(e.stage, .weights)
        XCTAssertEqual(press(.escape), .changed)
        XCTAssertEqual(e.stage, .paint)
        XCTAssertEqual(press(.escape), .changed)
        XCTAssertEqual(e.stage, .size)
        XCTAssertEqual(press(.escape), .exit, "esc in the first stage leaves the editor")
        XCTAssertEqual(press(.delete), .exit, "delete is back in the first stage (never a slot wipe)")
    }

    func testXInTheFirstStageClearsTheSlot() {
        XCTAssertEqual(press(.x), .clear)
        press(.returnKey)
        XCTAssertEqual(press(.x), .changed, "in the paint stage x only clears cells")
    }

    func testConfiguredConfirmKey() {
        e = SplitEditor(existing: nil, name: "custom-x", confirm: .m)
        XCTAssertEqual(press(.space), .rejected(.unexpectedKey))
        XCTAssertEqual(press(.m), .changed)
        XCTAssertEqual(e.stage, .paint)
        XCTAssertEqual(press(.returnKey), .changed, "return stays the alias")
        XCTAssertEqual(e.stage, .weights)
    }
}
