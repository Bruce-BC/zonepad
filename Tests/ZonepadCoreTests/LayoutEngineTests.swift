import XCTest
@testable import ZonepadCore

final class LayoutEngineTests: XCTestCase {
    func testQuadFramesWithOnePixelGap() {
        let g = DefaultPresets.all[.three]!, u = Rect(x: 0, y: 0, width: 1920, height: 1080)
        XCTAssertEqual(LayoutEngine.frame(for: g.cells(of: 1)!, in: g, usable: u, gap: 1), Rect(x: 1, y: 1, width: 959, height: 539))
        XCTAssertEqual(LayoutEngine.frame(for: g.cells(of: 5)!, in: g, usable: u, gap: 1), Rect(x: 961, y: 541, width: 958, height: 538))
        XCTAssertEqual(LayoutEngine.frame(for: g.rectangle(for: [1,2])!, in: g, usable: u, gap: 1), Rect(x: 1, y: 1, width: 1918, height: 539))
    }
    func testOffsetDisplayAndZeroGap() {
        let g = DefaultPresets.all[.w]!, u = Rect(x: -1920, y: 25, width: 1920, height: 1055)
        XCTAssertEqual(LayoutEngine.frame(for: g.cells(of: 1)!, in: g, usable: u, gap: 0), Rect(x: -1920, y: 25, width: 1280, height: 1055))
    }
    func testWeightsChangeSplit() {
        let g = try! PresetGrid(name: "x", rows: ["1 2"], columnWeights: [3, 1])
        XCTAssertEqual(LayoutEngine.frame(for: g.cells(of: 1)!, in: g, usable: Rect(x: 0, y: 0, width: 400, height: 100), gap: 0).width, 300)
    }
}
