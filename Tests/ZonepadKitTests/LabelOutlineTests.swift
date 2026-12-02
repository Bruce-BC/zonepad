import AppKit
import XCTest
@testable import ZonepadKit

final class LabelOutlineTests: XCTestCase {
    func testOutlineWidthIsSixPercentWithTwoPointFloor() {
        XCTAssertEqual(LabelOutline.width(fontSize: 100), 6, accuracy: 1e-9)
        XCTAssertEqual(LabelOutline.width(fontSize: 20), 2, accuracy: 1e-9)  // 1.2 → floor 2 pt
    }

    func testStrokePassIsBlackStrokeOnlyAndCoversOutlineBothSides() {
        let a = LabelOutline.strokeAttributes(fontSize: 100, alpha: 1)
        let color = (a[.strokeColor] as? NSColor)?.usingColorSpace(.deviceRGB)
        XCTAssertEqual(color?.redComponent, 0); XCTAssertEqual(color?.greenComponent, 0); XCTAssertEqual(color?.blueComponent, 0)
        XCTAssertEqual(Double(color?.alphaComponent ?? 0), 0.85, accuracy: 1e-6)
        // positive = stroke only; the stroke is centred on the glyph edge, so 2 × 6 pt = 12 % of 100 pt
        XCTAssertEqual(a[.strokeWidth] as? Double ?? 0, 12, accuracy: 1e-9)
    }

    func testDimmedLabelDimsItsOutlineToo() {
        let a = LabelOutline.strokeAttributes(fontSize: 100, alpha: 0.3)
        let color = (a[.strokeColor] as? NSColor)?.usingColorSpace(.deviceRGB)
        XCTAssertEqual(Double(color?.alphaComponent ?? 0), 0.85 * 0.3, accuracy: 1e-6)
    }
}
