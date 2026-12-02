import AppKit
import XCTest
@testable import ZonepadKit

final class LabelOutlineTests: XCTestCase {
    func testOutlineWidthIsThePercentOptionWithNoFloor() {
        XCTAssertEqual(LabelOutline.width(fontSize: 100, percent: 0.5), 0.5, accuracy: 1e-9)
        XCTAssertEqual(LabelOutline.width(fontSize: 20, percent: 3.5), 0.7, accuracy: 1e-9)
        XCTAssertEqual(LabelOutline.width(fontSize: 100, percent: 0), 0, accuracy: 1e-9)
    }

    func testStrokePassIsSoftDarkStrokeOnlyAndCoversOutlineBothSides() {
        let a = LabelOutline.strokeAttributes(fontSize: 100, percent: 3.5, alpha: 1)
        let color = (a[.strokeColor] as? NSColor)?.usingColorSpace(.deviceRGB)
        for v in [color?.redComponent, color?.greenComponent, color?.blueComponent] { XCTAssertEqual(Double(v ?? -1), 0.18, accuracy: 1e-6) }  // not pure black
        XCTAssertEqual(Double(color?.alphaComponent ?? 0), 0.75, accuracy: 1e-6)
        // positive = stroke only; the stroke is centred on the glyph edge, so 2 × 3.5 pt = 7 % of 100 pt
        XCTAssertEqual(a[.strokeWidth] as? Double ?? 0, 7, accuracy: 1e-9)
    }

    func testDimmedLabelDimsItsOutlineToo() {
        let a = LabelOutline.strokeAttributes(fontSize: 100, percent: 3.5, alpha: 0.3)
        let color = (a[.strokeColor] as? NSColor)?.usingColorSpace(.deviceRGB)
        XCTAssertEqual(Double(color?.alphaComponent ?? 0), 0.75 * 0.3, accuracy: 1e-6)
    }

    func testTabKeycapStraddlesTheRecentTileBottomEdge() {
        let tile = CGRect(x: 100, y: 200, width: 120, height: 120)
        let cap = RecentTileStyle.keycapRect(under: tile, tile: 120)
        XCTAssertEqual(cap.midX, tile.midX, accuracy: 1e-9)
        XCTAssertEqual(cap.midY, tile.maxY, accuracy: 1e-9)  // half inside, half below
        XCTAssertLessThan(cap.width, tile.width)
        XCTAssertEqual(RecentTileStyle.keycapText, "⇥ tab")
    }

    func testCursorRingSurroundsNumber() {  // §16.14 커서 표시: a rounded ring around the cursor monitor's number
        let centre = CGPoint(x: 500, y: 300)
        let ring = MonitorCursorStyle.ringRect(center: centre, fontSize: 200)
        XCTAssertEqual(ring.midX, centre.x, accuracy: 1e-9)
        XCTAssertEqual(ring.midY, centre.y, accuracy: 1e-9)
        XCTAssertGreaterThan(ring.height, 200, "clear of the glyphs")
        XCTAssertGreaterThanOrEqual(ring.width, ring.height)
        // the wildcard keycap straddles the same box's bottom edge (§16.12 미리 보여 주기)
        let cap = MonitorCursorStyle.keycapRect(center: centre, fontSize: 200)
        XCTAssertEqual(cap.midX, centre.x, accuracy: 1e-9)
        XCTAssertEqual(cap.midY, ring.maxY, accuracy: 1e-9)
        // lock-on: the cursor monitor brighter, the others darker, no change without a cursor
        XCTAssertLessThan(MonitorCursorStyle.dim(base: 0.25, cursor: true), 0.25)
        XCTAssertGreaterThan(MonitorCursorStyle.dim(base: 0.25, cursor: false), 0.25)
        XCTAssertEqual(MonitorCursorStyle.dim(base: 0.25, cursor: nil), 0.25)
        XCTAssertLessThanOrEqual(MonitorCursorStyle.dim(base: 0.8, cursor: false), 0.85)
    }
}
