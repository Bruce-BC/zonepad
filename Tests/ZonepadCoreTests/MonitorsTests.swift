import XCTest
@testable import ZonepadCore

final class MonitorsTests: XCTestCase {
    // Main display has a 25-pt menu bar; others are given the same top inset for simplicity.
    let builtin = DisplayInfo(id: "B", frame: Rect(x: 1920, y: 0, width: 1512, height: 982),
                              visibleFrame: Rect(x: 1920, y: 25, width: 1512, height: 957))
    let left = DisplayInfo(id: "L", frame: Rect(x: -1920, y: -200, width: 1920, height: 1080),
                           visibleFrame: Rect(x: -1920, y: -175, width: 1920, height: 1055))
    let mid = DisplayInfo(id: "M", frame: Rect(x: 0, y: 0, width: 1920, height: 1080),
                          visibleFrame: Rect(x: 0, y: 25, width: 1920, height: 1055))

    func testLeftToRightWithTopFirstTieBreak() {
        XCTAssertEqual(MonitorOrdering.ordered([builtin, mid, left], order: .leftToRight).map(\.id), ["L", "M", "B"])
        let lower = DisplayInfo(id: "X", frame: Rect(x: 0, y: 1080, width: 1920, height: 1080),
                                visibleFrame: Rect(x: 0, y: 1080, width: 1920, height: 1080))
        XCTAssertEqual(MonitorOrdering.ordered([lower, mid], order: .leftToRight).map(\.id), ["M", "X"])
    }

    func testIdenticalOriginFallsBackToIDOrder() {
        // mirrored / identical-origin displays: the order must not depend on the input order
        let a = DisplayInfo(id: "A", frame: mid.frame, visibleFrame: mid.visibleFrame)
        let b = DisplayInfo(id: "B2", frame: mid.frame, visibleFrame: mid.visibleFrame)
        XCTAssertEqual(MonitorOrdering.ordered([b, a], order: .leftToRight).map(\.id), ["A", "B2"])
        XCTAssertEqual(MonitorOrdering.ordered([a, b], order: .leftToRight).map(\.id), ["A", "B2"])
    }

    func testUUIDOrderPinsListedFirstThenLeftToRight() {
        XCTAssertEqual(MonitorOrdering.ordered([builtin, mid, left], order: .uuids(["B", "nope"])).map(\.id), ["B", "L", "M"])
    }

    func testCurrentIndexFromWindowCenter() {
        let o = MonitorOrdering.ordered([builtin, mid, left], order: .leftToRight)
        XCTAssertEqual(MonitorOrdering.index(containing: (100, 100), in: o), 2)
        XCTAssertNil(MonitorOrdering.index(containing: (9000, 9000), in: o))
    }

    func ordered() -> [DisplayInfo] { MonitorOrdering.ordered([builtin, mid, left], order: .leftToRight) }

    func testPlannerUsesVisibleFrameAndGap() throws {
        // preset 3 = quarters; zones 1+2 = top row, 2 cols x 1 row. usable (0,25,1920,1055), gap 1.
        // x edges 0,960,1920 → minX 0+1 = 1, maxX 1920-1 = 1919 → width 1918.
        // y edges 25, 25+527.5=552.5→553, 1080 → minY 25+1 = 26, maxY 553 - floor(0.5) = 553 → height 527.
        let t = try PlacementPlanner.target(for: ZoneAddress.parse("2.3.12")!, displays: ordered(),
                                            currentIndex: nil, configuration: .defaults)
        XCTAssertEqual(t.monitorIndex, 2)
        XCTAssertEqual(t.frame, Rect(x: 1, y: 26, width: 1918, height: 527))
    }

    func testPlannerCurrentMonitor() throws {
        let t = try PlacementPlanner.target(for: ZoneAddress.parse("0.1.1")!, displays: ordered(),
                                            currentIndex: 3, configuration: .defaults)
        XCTAssertEqual(t.monitorIndex, 3)
    }

    func testPlannerErrors() {
        let o = ordered()
        func err(_ a: String, cur: Int? = nil, cfg: ZonepadConfiguration = .defaults) -> PlacementError? {
            do { _ = try PlacementPlanner.target(for: ZoneAddress.parse(a)!, displays: o, currentIndex: cur, configuration: cfg); return nil }
            catch { return error }
        }
        XCTAssertEqual(err("4.1.1"), .monitorOutOfRange(4))
        XCTAssertEqual(err("0.1.1"), .noCurrentMonitor)
        XCTAssertNil(err("1.3.14"))  // §16.11: 1+4 takes the enclosing rectangle
        var cfg = ZonepadConfiguration.defaults
        cfg.presets[.q] = nil
        XCTAssertEqual(err("1.q.1", cfg: cfg), .presetUnavailable(.q))
    }

    func testCliAddressOneFourPlacesWhole() throws {
        func frame(_ a: String) throws -> Rect {
            try PlacementPlanner.target(for: ZoneAddress.parse(a)!, displays: ordered(), currentIndex: nil, configuration: .defaults).frame
        }
        XCTAssertEqual(try frame("1.3.14"), try frame("1.3.1234"))
    }

    func testOrientationOf() {  // §16.12: width ≥ height → landscape
        XCTAssertEqual(Orientation.of(width: 1920, height: 1080), .landscape)
        XCTAssertEqual(Orientation.of(width: 1080, height: 1920), .portrait)
        XCTAssertEqual(Orientation.of(width: 1000, height: 1000), .landscape)
    }
}
