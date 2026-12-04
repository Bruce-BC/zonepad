import XCTest
@testable import ZonepadCore

/// spec §30.3 ZP-108: where the windows of two monitors go when the monitors swap them.
final class MonitorHotswapTests: XCTestCase {
    /// 1 = landscape (left), 2 = portrait of another size (right), 3 = a third monitor further right.
    let wide = DisplayInfo(id: "W", frame: Rect(x: 0, y: 0, width: 1920, height: 1080),
                           visibleFrame: Rect(x: 0, y: 25, width: 1920, height: 1055))
    let tall = DisplayInfo(id: "T", frame: Rect(x: 1920, y: 0, width: 1080, height: 1920),
                           visibleFrame: Rect(x: 1920, y: 25, width: 1080, height: 1895))
    let third = DisplayInfo(id: "X", frame: Rect(x: 3000, y: 0, width: 1512, height: 982),
                            visibleFrame: Rect(x: 3000, y: 25, width: 1512, height: 957))
    var displays: [DisplayInfo] { [wide, tall, third] }
    let presets = DefaultPresets.all
    let gap = ZonepadConfiguration.defaults.gap

    func zone(_ key: PresetKey, _ zones: Set<Int>, on d: DisplayInfo) -> Rect {
        let grid = presets[key]!
        return LayoutEngine.frame(for: grid.rectangle(for: zones)!, in: grid, usable: d.visibleFrame, gap: gap)
    }
    func snap(_ id: Int, _ f: Rect) -> WindowSnapshot { WindowSnapshot(id: id, pid: Int32(id), app: "A", title: "", frame: f) }
    func plan(_ w: [WindowSnapshot], _ a: Int = 1, _ b: Int = 2) -> [MonitorHotswap.Move] {
        MonitorHotswap.plan(windows: w, displays: displays, a, b, presets: presets, gap: gap, tolerance: 4)
    }

    func testZoneWindowGoesToTheSameZoneAcrossOrientations() {
        let left = snap(1, zone(.two, [1], on: wide))            // left half of the landscape monitor
        let sixth = snap(2, zone(.q, [2], on: tall))             // the top-middle sixth of the portrait one
        let moves = plan([left, sixth])
        XCTAssertEqual(moves.map(\.frame), [zone(.two, [1], on: tall), zone(.q, [2], on: wide)])
        XCTAssertEqual(moves.map(\.monitor), [1, 2])
    }

    func testMergedZoneKeepsItsShape() {
        let merged = snap(1, zone(.q, [1, 2], on: wide))         // `12` of `123/qwe`
        XCTAssertEqual(plan([merged]).map(\.frame), [zone(.q, [1, 2], on: tall)])
        let main = snap(2, zone(.w, [1], on: tall))              // the big zone of main-left
        XCTAssertEqual(plan([main]).map(\.frame), [zone(.w, [1], on: wide)])
    }

    func testZoneWithinTheToleranceStillMatches() {
        var f = zone(.three, [1], on: wide)
        f.x += 3; f.width -= 2
        XCTAssertEqual(plan([snap(1, f)]).map(\.frame), [zone(.three, [1], on: tall)])
    }

    func testOtherWindowKeepsItsSizeAndItsCentreInProportion() {
        // §30.10 ②: 960 × 422, centre 35 % across and 40 % down — the size stays, the centre goes to 35 % · 40 % of
        // the tall monitor, pushed inside it (the left edge would be at 1818)
        let free = snap(1, Rect(x: 192, y: 25 + 211, width: 960, height: 422))
        XCTAssertEqual(plan([free])[0].frame, Rect(x: 1920, y: 25 + 547, width: 960, height: 422))
        var off = zone(.three, [1], on: wide)
        off.x += 6                                               // past the tolerance: no zone, carried
        XCTAssertEqual(plan([snap(2, off)])[0].frame, off.carried(from: wide.visibleFrame, to: tall.visibleFrame))
    }

    func testOnlyAnEdgeLongerThanTheOtherMonitorIsCut() {
        let big = snap(1, Rect(x: 100, y: 125, width: 1500, height: 800))
        XCTAssertEqual(plan([big])[0].frame, Rect(x: 1920, y: 523, width: 1080, height: 800),
                       "1500 wide on a 1080 wide monitor: the width is cut, the height stays")
    }

    func testSwappingTwiceGivesTheOriginalFrames() {
        let windows = [snap(1, zone(.q, [1, 2], on: wide)), snap(2, Rect(x: 333, y: 140, width: 701, height: 509)),
                       snap(3, zone(.d, [3], on: tall)), snap(4, Rect(x: 2001, y: 900, width: 777, height: 555))]
        let once = plan(windows).map { m in snap(m.window.id, m.frame) }
        let back = plan(once)
        for (orig, m) in zip(windows, back) {
            XCTAssertEqual(m.window.id, orig.id)
            for (x, y) in [(m.frame.minX, orig.frame.minX), (m.frame.minY, orig.frame.minY),
                           (m.frame.maxX, orig.frame.maxX), (m.frame.maxY, orig.frame.maxY)] {
                XCTAssertEqual(x, y, accuracy: 1, "window \(orig.id): zones exactly, others within 1 pt")
            }
        }
        XCTAssertEqual(back[0].frame, windows[0].frame)
        XCTAssertEqual(back[2].frame, windows[2].frame)
    }

    func testWindowsOfOtherMonitorsAreLeftOut() {
        let onThird = snap(9, Rect(x: 3100, y: 100, width: 300, height: 200))
        let onWide = snap(1, Rect(x: 100, y: 100, width: 300, height: 200))
        XCTAssertEqual(plan([onThird, onWide]).map(\.window.id), [1])
        XCTAssertEqual(plan([onThird, onWide], 2, 3).map(\.window.id), [9])
    }

    func testSameOrMissingMonitorPlansNothing() {
        let w = [snap(1, Rect(x: 100, y: 100, width: 300, height: 200))]
        XCTAssertTrue(plan(w, 1, 1).isEmpty)
        XCTAssertTrue(plan(w, 1, 4).isEmpty)
    }

    func testProjectionMatchesTheLockStoreRule() {
        let f = Rect(x: 10, y: 40, width: 100, height: 50)
        XCTAssertEqual(f.projected(from: wide.visibleFrame, to: Rect(x: 50, y: 25, width: 1920, height: 1055)),
                       Rect(x: 60, y: 40, width: 100, height: 50), "same size: moved along")
    }
}
