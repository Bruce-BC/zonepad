import XCTest
@testable import ZonepadCore

/// §16.23 ZP-69: reassigning a pinned zone — `[pinning] on_occupied = "swap" | "overlap" | "block"`.
final class OccupiedPlacementTests: XCTestCase {
    // quarters of a 200×200 screen: 1 2 / q w (§16.24: slots 1 2 4 5)
    let frames: [Int: Rect] = [1: Rect(x: 0, y: 0, width: 100, height: 100), 2: Rect(x: 100, y: 0, width: 100, height: 100),
                               4: Rect(x: 0, y: 100, width: 100, height: 100), 5: Rect(x: 100, y: 100, width: 100, height: 100)]
    let pinA = Rect(x: 0, y: 0, width: 100, height: 100)      // window A pinned in zone 1
    let pinB = Rect(x: 100, y: 100, width: 100, height: 100)  // window B pinned in zone w
    let pinB2 = Rect(x: 100, y: 0, width: 100, height: 100)   // window B pinned in zone 2 (I3 case)
    let movingFrom = Rect(x: 500, y: 500, width: 300, height: 200)

    func target(_ zones: Set<Int>) -> Rect {
        let fs = zones.compactMap { frames[$0] }
        let x = fs.map(\.minX).min()!, y = fs.map(\.minY).min()!
        return Rect(x: x, y: y, width: fs.map(\.maxX).max()! - x, height: fs.map(\.maxY).max()! - y)
    }

    func moves(_ policy: OccupiedPolicy, _ zones: Set<Int>) -> (OccupiedPlacement.Plan, [OccupiedPlacement.Move]) {
        let plan = OccupiedPlacement.plan(policy: policy, zones: zones, zoneFrames: frames, pinned: [pinA, pinB])
        return (plan, plan.moves(target: target(zones), movingFrom: movingFrom, previous: movingFrom))
    }

    func testDefaultPolicyIsSwap() {
        XCTAssertEqual(ZonepadConfiguration.defaults.pinningOnOccupied, .swap)
        XCTAssertEqual(OccupiedPolicy.allCases.map(\.rawValue), ["swap", "overlap", "block"])
    }

    func testOccupantsFollowTheZoneLockRule() {
        XCTAssertEqual(OccupiedPlacement.occupants(zones: [2], zoneFrames: frames, pinned: [pinA, pinB]), [])
        XCTAssertEqual(OccupiedPlacement.occupants(zones: [1], zoneFrames: frames, pinned: [pinA, pinB]), [pinA])
        XCTAssertEqual(OccupiedPlacement.occupants(zones: [1, 2, 4, 5], zoneFrames: frames, pinned: [pinA, pinB]), [pinA, pinB])
        // a pin covering only 10 % of a zone does not hold it (§16.6: strictly more than 10 %)
        let sliver = Rect(x: 190, y: 0, width: 10, height: 100)
        XCTAssertEqual(OccupiedPlacement.occupants(zones: [2], zoneFrames: frames, pinned: [sliver]), [])
        // one window covering two zones of a merge is one occupant
        let wide = Rect(x: 0, y: 0, width: 200, height: 100)
        XCTAssertEqual(OccupiedPlacement.occupants(zones: [1, 2], zoneFrames: frames, pinned: [wide]), [wide])
    }

    // MARK: - 3 policies × (free zone, one pinned zone, merge over two pins)

    func testFreeZoneIsPlacedUnderEveryPolicy() {
        for policy in OccupiedPolicy.allCases {
            let (plan, m) = moves(policy, [2])
            XCTAssertEqual(plan.action, .place, "\(policy)")
            XCTAssertNil(plan.caption)
            XCTAssertEqual(m, [OccupiedPlacement.Move(from: movingFrom, to: target([2]), moving: true)], "\(policy)")
        }
    }

    func testOnePinnedZone() {
        let (swap, sm) = moves(.swap, [1])
        XCTAssertEqual(swap.action, .swap(pinA))
        XCTAssertNil(swap.caption)
        XCTAssertEqual(sm, [OccupiedPlacement.Move(from: movingFrom, to: pinA, moving: true),
                            OccupiedPlacement.Move(from: pinA, to: movingFrom, moving: false)],
                       "the two windows trade places")

        let (overlap, om) = moves(.overlap, [1])
        XCTAssertEqual(overlap.action, .overlap)
        XCTAssertEqual(overlap.occupants, [pinA])
        XCTAssertEqual(om, [OccupiedPlacement.Move(from: movingFrom, to: pinA, moving: true)], "A stays underneath")

        let (block, bm) = moves(.block, [1])
        XCTAssertEqual(block.action, .refuse)
        XCTAssertEqual(bm, [], "nothing moves (§16.6 as before)")
    }

    func testMergeOverTwoPins() {
        let all: Set<Int> = [1, 2, 4, 5]
        let (swap, sm) = moves(.swap, all)
        XCTAssertEqual(swap.action, .overlap, "two windows cannot take one place: that placement overlaps")
        XCTAssertEqual(swap.occupants, [pinA, pinB])
        XCTAssertEqual(swap.caption, "2 pinned windows — placed on top")
        XCTAssertEqual(sm, [OccupiedPlacement.Move(from: movingFrom, to: target(all), moving: true)])

        let (overlap, om) = moves(.overlap, all)
        XCTAssertEqual(overlap.action, .overlap)
        XCTAssertNil(overlap.caption)
        XCTAssertEqual(om, [OccupiedPlacement.Move(from: movingFrom, to: target(all), moving: true)])

        let (block, bm) = moves(.block, all)
        XCTAssertEqual(block.action, .refuse)
        XCTAssertEqual(bm, [])
    }

    func testSwapFallbackIsOneFunction() {
        XCTAssertNil(OccupiedPlacement.swapFallback(occupants: 1))
        XCTAssertEqual(OccupiedPlacement.swapFallback(occupants: 3), "3 pinned windows — placed on top")
    }

    /// §16.23 (review I3): A pinned in 1, B in 2; A merged over 1-2 — B's place (zone 1) is under A: overlap.
    func testSwapWhosePreviousFrameOverlapsTheTargetOverlaps() {
        let plan = OccupiedPlacement.plan(policy: .swap, zones: [1, 2], zoneFrames: frames, pinned: [pinB2],
                                          previous: frames[1]!)
        XCTAssertEqual(plan.action, .overlap)
        XCTAssertEqual(plan.occupants, [pinB2])
        XCTAssertEqual(plan.caption, "Spot taken — placed on top")
        XCTAssertEqual(plan.moves(target: target([1, 2]), movingFrom: frames[1]!, previous: frames[1]!),
                       [OccupiedPlacement.Move(from: frames[1]!, to: target([1, 2]), moving: true)], "B stays")
        // A elsewhere (zone w): the swap is defined
        XCTAssertEqual(OccupiedPlacement.plan(policy: .swap, zones: [1, 2], zoneFrames: frames, pinned: [pinB2],
                                              previous: frames[5]!).action, .swap(pinB2))
        // overlap / block do not look at the previous frame
        XCTAssertEqual(OccupiedPlacement.plan(policy: .overlap, zones: [1, 2], zoneFrames: frames, pinned: [pinB2],
                                              previous: frames[1]!).caption, nil)
        XCTAssertEqual(OccupiedPlacement.plan(policy: .block, zones: [1, 2], zoneFrames: frames, pinned: [pinB2],
                                              previous: frames[1]!).action, .refuse)
    }

    func testPreviousFrameRuleUsesTheTenPercentZoneRule() {
        XCTAssertNil(OccupiedPlacement.swapFallback(previous: Rect(x: 90, y: 0, width: 50, height: 100), zones: [1],
                                                    zoneFrames: frames), "exactly 10 % of zone 1")
        XCTAssertEqual(OccupiedPlacement.swapFallback(previous: Rect(x: 89, y: 0, width: 50, height: 100), zones: [1],
                                                      zoneFrames: frames), "Spot taken — placed on top")
    }

    // MARK: - where the displaced window goes

    let left = DisplayInfo(id: "L", frame: Rect(x: -1920, y: 0, width: 1920, height: 1080),
                           visibleFrame: Rect(x: -1920, y: 25, width: 1920, height: 1055))
    let mid = DisplayInfo(id: "M", frame: Rect(x: 0, y: 0, width: 1920, height: 1080),
                          visibleFrame: Rect(x: 0, y: 25, width: 1920, height: 1055))

    func testDisplacedFrameIsTheMovingWindowsFrameOnAnyMonitor() {
        let onLeft = Rect(x: -1500, y: 200, width: 800, height: 600)
        XCTAssertEqual(OccupiedPlacement.displacedFrame(previous: onLeft, fullScreen: false, displays: [mid, left]), onLeft)
    }

    func testDisplacedFrameFromFullScreenFitsTheVisibleFrame() {
        XCTAssertEqual(OccupiedPlacement.displacedFrame(previous: mid.frame, fullScreen: true, displays: [mid, left]),
                       mid.visibleFrame)
    }

    func testDisplacedFrameFromOffScreenFitsTheNearestMonitor() {
        let off = Rect(x: 2100, y: 300, width: 600, height: 400)  // right of every display
        XCTAssertEqual(OccupiedPlacement.displacedFrame(previous: off, fullScreen: false, displays: [mid, left]),
                       Rect(x: 1320, y: 300, width: 600, height: 400))
        let huge = Rect(x: 5000, y: -400, width: 4000, height: 3000)
        XCTAssertEqual(OccupiedPlacement.displacedFrame(previous: huge, fullScreen: false, displays: [mid, left]),
                       mid.visibleFrame)
    }
}
