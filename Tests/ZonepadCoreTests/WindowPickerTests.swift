import XCTest
@testable import ZonepadCore

/// spec §17.3: label order, the per-monitor card grid and the card shape.
final class WindowPickerTests: XCTestCase {
    let left = DisplayInfo(id: "L", frame: Rect(x: -1920, y: 0, width: 1920, height: 1080),
                           visibleFrame: Rect(x: -1920, y: 25, width: 1920, height: 1055))
    let mid = DisplayInfo(id: "M", frame: Rect(x: 0, y: 0, width: 1920, height: 1080),
                          visibleFrame: Rect(x: 0, y: 25, width: 1920, height: 1055))

    func w(_ id: Int, _ x: Double, _ y: Double, _ width: Double = 400, _ height: Double = 300) -> PickerWindow {
        PickerWindow(id: id, pid: Int32(100 + id), app: "App", title: "t\(id)", frame: Rect(x: x, y: y, width: width, height: height))
    }

    func testAssignOrdersByMonitorThenRowThenColumn() {
        // front-to-back input order is not the label order
        let windows = [w(1, 100, 500), w(2, 900, 100), w(3, -1000, 300), w(4, 100, 100), w(5, 1200, 500)]
        let cards = WindowPicker.assign(windows: windows, displays: [left, mid], labels: HintLabels.keys)
        XCTAssertEqual(cards.map(\.window.id), [3, 4, 2, 1, 5], "monitor 1 first, then top → bottom, left → right")
        XCTAssertEqual(cards.map(\.monitor), [1, 2, 2, 2, 2])
        XCTAssertEqual(cards.map { $0.label?.name ?? "-" }, ["1", "2", "3", "4", "5"])
        // each card sits in its monitor's usable area, in the grid cell of its rank on that monitor
        for c in cards {
            let usable = (c.monitor == 1 ? left : mid).visibleFrame
            XCTAssertTrue(c.frame.minX >= usable.minX && c.frame.maxX <= usable.maxX
                          && c.frame.minY >= usable.minY && c.frame.maxY <= usable.maxY, "\(c)")
        }
        let midCells = WindowPicker.grid(count: 4, in: mid.visibleFrame)
        for (rank, c) in cards.dropFirst().enumerated() {
            let cell = midCells[rank]
            XCTAssertEqual(c.frame.midX, cell.midX, accuracy: 1e-6)
            XCTAssertEqual(c.frame.midY, cell.midY, accuracy: 1e-6)
        }
        // a window whose centre is on no display goes to the nearest one
        let off = WindowPicker.assign(windows: [w(9, 2500, 300)], displays: [left, mid], labels: HintLabels.keys)
        XCTAssertEqual(off.map(\.monitor), [2])
        XCTAssertTrue(WindowPicker.assign(windows: [w(1, 0, 0)], displays: [], labels: HintLabels.keys).isEmpty)
    }

    func testOnlyFirstTwentyLabeled() {
        let windows = (0..<25).map { w($0, Double($0 % 5) * 300, Double($0 / 5) * 200, 200, 150) }
        let cards = WindowPicker.assign(windows: windows, displays: [mid], labels: HintLabels.keys)
        XCTAssertEqual(cards.count, 25, "every window gets a card")
        XCTAssertEqual(cards.prefix(20).compactMap(\.label?.name).joined(), "12345qwertasdfgzxcvb")
        XCTAssertTrue(cards.dropFirst(20).allSatisfy { $0.label == nil }, "the 21st window on has no label")
        // a shorter configured list labels fewer
        let three = WindowPicker.assign(windows: windows, displays: [mid], labels: [.j, .k, .l])
        XCTAssertEqual(three.compactMap(\.label), [.j, .k, .l])
    }

    func testGridShapes() {
        let usable = Rect(x: 0, y: 25, width: 1920, height: 1055)
        let expected: [(n: Int, cols: Int, rows: Int)] = [(1, 1, 1), (2, 2, 1), (3, 2, 2), (4, 2, 2), (5, 3, 2), (9, 3, 3), (10, 4, 3)]
        for e in expected {
            let cells = WindowPicker.grid(count: e.n, in: usable)
            XCTAssertEqual(cells.count, e.n, "n = \(e.n)")
            let perRow = Dictionary(grouping: cells, by: \.y).mapValues(\.count)
            XCTAssertEqual(perRow.values.max(), e.cols, "columns for n = \(e.n)")
            XCTAssertEqual(perRow.count, e.rows, "rows for n = \(e.n)")
            // a short last row is centred under the full rows
            if let last = cells.last, e.n % e.cols != 0 {
                let rowCells = cells.filter { $0.y == last.y }
                XCTAssertEqual((rowCells.first!.minX + rowCells.last!.maxX) / 2, usable.midX, accuracy: 1e-6, "n = \(e.n)")
            }
            // row-major, 16 pt apart, inside the usable area
            for c in cells {
                XCTAssertTrue(c.minX >= usable.minX && c.maxX <= usable.maxX && c.minY >= usable.minY && c.maxY <= usable.maxY)
            }
            if cells.count >= 2, e.cols >= 2 {
                XCTAssertEqual(cells[1].minX - cells[0].maxX, 16, accuracy: 1e-6, "gap for n = \(e.n)")
                XCTAssertEqual(cells[0].y, cells[1].y)
            }
        }
        XCTAssertTrue(WindowPicker.grid(count: 0, in: usable).isEmpty)
        XCTAssertEqual(WindowPicker.grid(count: 2, in: usable, gap: 40)[1].minX - WindowPicker.grid(count: 2, in: usable, gap: 40)[0].maxX,
                       40, accuracy: 1e-6)
    }

    func testGridKeepsAspectInsideCell() {
        let cell = Rect(x: 100, y: 100, width: 600, height: 300)
        for window in [Rect(x: 0, y: 0, width: 1600, height: 1000), Rect(x: 0, y: 0, width: 500, height: 1400),
                       Rect(x: 0, y: 0, width: 3000, height: 200)] {
            let f = WindowPicker.fit(window, in: cell)
            XCTAssertEqual(f.width / f.height, window.width / window.height, accuracy: 1e-6, "keeps the window's aspect")
            XCTAssertTrue(f.minX >= cell.minX - 1e-6 && f.maxX <= cell.maxX + 1e-6 && f.minY >= cell.minY - 1e-6
                          && f.maxY <= cell.maxY + 1e-6, "inside the cell")
            XCTAssertEqual(f.midX, cell.midX, accuracy: 1e-6); XCTAssertEqual(f.midY, cell.midY, accuracy: 1e-6)
            XCTAssertTrue(abs(f.width - cell.width) < 1e-6 || abs(f.height - cell.height) < 1e-6, "touches the cell on one axis")
        }
        // a window smaller than its cell is not blown up (Mission Control style)…
        let small = WindowPicker.fit(Rect(x: 0, y: 0, width: 300, height: 200), in: cell)
        XCTAssertEqual(small.width, 300, accuracy: 1e-6); XCTAssertEqual(small.height, 200, accuracy: 1e-6)
        XCTAssertEqual(small.midX, cell.midX, accuracy: 1e-6)
        // …but a tiny one grows (aspect kept) to at least 160 × 120 pt so badge, icon and title fit (Task 5 review)
        let tiny = WindowPicker.fit(Rect(x: 0, y: 0, width: 200, height: 100), in: cell)
        XCTAssertEqual(tiny.width, 240, accuracy: 1e-6); XCTAssertEqual(tiny.height, 120, accuracy: 1e-6)
        let dot = WindowPicker.fit(Rect(x: 0, y: 0, width: 40, height: 40), in: Rect(x: 0, y: 0, width: 100, height: 300))
        XCTAssertEqual(dot.width, 100, accuracy: 1e-6, "still inside the cell")
        XCTAssertEqual(dot.height, 100, accuracy: 1e-6)
        // a degenerate window frame fills the cell instead of dividing by zero
        XCTAssertEqual(WindowPicker.fit(Rect(x: 0, y: 0, width: 0, height: 0), in: cell), cell)
    }
}
