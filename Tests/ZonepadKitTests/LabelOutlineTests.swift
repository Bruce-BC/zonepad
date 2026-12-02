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
}
