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

    func testDeckGeometry() {  // §17.8 오른쪽 카드 묶음: right inset 24 pt, head biggest and in front, the rest smaller and lower
        let vf = Rect(x: 1920, y: 25, width: 1512, height: 957)
        let g = DeckLayout.layout(count: 4, visible: 5, in: vf)
        XCTAssertEqual(g.cards.count, 4)
        XCTAssertEqual(g.more, 0)
        XCTAssertNil(g.badge)
        XCTAssertEqual(g.cards[0].maxX, vf.maxX - 24, accuracy: 1e-9)
        XCTAssertGreaterThanOrEqual(g.cards[0].width, 160, "a readable card")
        XCTAssertLessThan(g.cards[0].width, vf.width * 0.25, "it stays at the edge")
        for i in 1..<g.cards.count {
            let a = g.cards[i - 1], b = g.cards[i]
            XCTAssertLessThan(b.width, a.width, "card \(i) smaller")
            XCTAssertLessThan(b.height, a.height)
            XCTAssertGreaterThan(b.maxY, a.maxY, "card \(i) peeks out below")
            XCTAssertEqual(b.midX, a.midX, accuracy: 1e-9)
            XCTAssertEqual(b.width / b.height, a.width / a.height, accuracy: 1e-9)
        }
        for c in g.cards { XCTAssertTrue(c.minX >= vf.minX && c.maxX <= vf.maxX && c.minY >= vf.minY && c.maxY <= vf.maxY) }
        XCTAssertEqual((g.cards[0].minY + g.cards[3].maxY) / 2, vf.midY, accuracy: 1e-9, "the stack is centred vertically")
        // more than `visible`: the first `visible` cards and a +N badge under the last one
        let g7 = DeckLayout.layout(count: 7, visible: 5, in: vf)
        XCTAssertEqual(g7.cards.count, 5)
        XCTAssertEqual(g7.more, 2)
        let badge = try! XCTUnwrap(g7.badge)
        XCTAssertGreaterThanOrEqual(badge.minY, g7.cards[4].maxY)
        XCTAssertEqual(badge.midX, g7.cards[0].midX, accuracy: 1e-9)
        XCTAssertTrue(badge.maxY <= vf.maxY)
        XCTAssertEqual(DeckLayout.badgeText(more: 2), "+2")
        XCTAssertEqual(DeckLayout.layout(count: 3, visible: 1, in: vf).cards.count, 1)
        XCTAssertEqual(DeckLayout.layout(count: 3, visible: 1, in: vf).more, 2)
        XCTAssertTrue(DeckLayout.layout(count: 0, visible: 5, in: vf).cards.isEmpty)
        // a short display: the stack still fits
        let short = Rect(x: 0, y: 0, width: 800, height: 300)
        for c in DeckLayout.layout(count: 8, visible: 8, in: short).cards { XCTAssertTrue(c.minY >= 0 && c.maxY <= 300) }
    }
}
