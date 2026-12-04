import XCTest
import ZonepadCore
@testable import ZonepadKit

/// spec §30.11 (ZP-108): a hotswap without visible stutter — read ahead at the chord (R2), every window set behind
/// its plate in one turn once all plates arrived (R3), one fade (R3 · R4), one request per size-kept window (R5),
/// and its trace (R1). Monitors (left to right): L 1 · M 2 · B 3 (L and M are the same size, B is smaller).
final class HotswapLandingTests: XCTestCase {
    /// A `ghost` coordinator whose animators are fakes (the first the mode's own, the others one per window).
    func ghostMover(_ r: Rig) -> (primary: FakeAnimator, extras: () -> [FakeAnimator]) {
        let primary = FakeAnimator()
        var built: [FakeAnimator] = []
        r.service.mover = AnimationCoordinator(mode: .ghost, motion: FakeMotion().settings, immediate: ImmediateMover(),
                                               ghost: primary, live: FakeAnimator(),
                                               makeAnimator: { _ in let a = FakeAnimator(); built.append(a); return a })
        return (primary, { built })
    }

    func window(_ r: Rig, _ id: Int, _ f: Rect) -> FakeWindow {
        let w = FakeWindow(frame: f, pid: Int32(100 + id))
        r.ax.add(id: id, w)
        return w
    }

    /// Four windows: none is set until the last plate arrives; then all four in that one call, then the four plates
    /// fade together, once each.
    func testFourWindowsLandTogetherBehindTheirPlatesAndFadeOnce() {
        let r = Rig()
        r.ax.liveFrames = true
        let (primary, extras) = ghostMover(r)
        var events: [String] = []
        let windows = [window(r, 1, r.expected("2.2.1")), window(r, 2, r.expected("2.2.2")),
                       window(r, 3, r.expected("1.3.w")), window(r, 4, Rect(x: -1800, y: -100, width: 600, height: 400))]
        for (i, w) in windows.enumerated() { w.onSetFrame = { _ in events.append("set\(i + 1)") } }
        XCTAssertTrue(r.service.hotswap(1, 2))
        let all = [primary] + extras()
        XCTAssertEqual(all.count, 4)
        all.forEach { $0.log = { events.append($0) } }
        XCTAssertEqual(all.flatMap(\.holds), [true, true, true, true], "every plate is held at its end")
        all.prefix(3).forEach { $0.complete() }
        XCTAssertTrue(windows.allSatisfy { $0.setFrameCalls.isEmpty }, "three plates arrived: nothing is set yet")
        XCTAssertTrue(all.allSatisfy(\.reveals.isEmpty))
        all[3].complete()
        XCTAssertTrue(windows.allSatisfy { $0.setFrameCalls.count == 1 }, "the last arrival sets all four in one turn")
        XCTAssertEqual(all.map(\.reveals), Array(repeating: [AnimationCoordinator.revealFade], count: 4), "one fade each")
        let lastSet = events.lastIndex { $0.hasPrefix("set") }!
        let firstReveal = events.firstIndex(of: "reveal")!
        XCTAssertLessThan(lastSet, firstReveal, "the plates fade only after every window is set: \(events)")
        r.sched.runAll()
        XCTAssertEqual(windows[0].frame, r.expected("1.2.1"))
        XCTAssertEqual(windows[2].frame, r.expected("2.3.w"))
        XCTAssertEqual(r.fb.beeps, 0)
    }

    /// A plain group (a §17.8 batch) is not held: each window lands when its own plate arrives.
    func testPlainGroupStillLandsWindowByWindow() {
        let r = Rig()
        let (primary, _) = ghostMover(r)
        let a = window(r, 1, r.expected("2.2.1"))
        r.service.mover.beginGroup()
        r.service.mover.move(a, to: r.expected("1.2.1"), from: a.frame, visualFrom: nil)
        r.service.mover.endGroup()
        XCTAssertEqual(primary.holds, [false])
        primary.complete()
        XCTAssertEqual(a.frame, r.expected("1.2.1"))
        XCTAssertTrue(primary.reveals.isEmpty)
    }

    /// Settling mid-way (a new prefix) lands every window of the group at once — none is left behind a plate.
    func testSettleAllMidwayLandsTheWholeGroup() {
        let r = Rig()
        r.ax.liveFrames = true
        _ = ghostMover(r)
        let a = window(r, 1, r.expected("2.2.1"))
        let b = window(r, 2, r.expected("1.3.w"))
        XCTAssertTrue(r.service.hotswap(1, 2))
        r.service.mover.settleAll()
        XCTAssertEqual(a.frame, r.expected("1.2.1"))
        XCTAssertEqual(b.frame, r.expected("2.3.w"))
        XCTAssertFalse(r.service.mover.isMoving)
    }

    /// R2: the chord finds the AX windows ahead; letting go looks up only a window that appeared since, and one that
    /// is gone by then is left out (no beep).
    func testPreparedWindowsAreReusedGoneOnesSkippedNewOnesFound() {
        let r = Rig()
        r.ax.liveFrames = true
        let a = window(r, 1, r.expected("2.2.1"))
        let gone = window(r, 2, r.expected("2.2.2"))
        let b = window(r, 3, r.expected("1.3.w"))
        r.service.prepareHotswap(1, 2)
        XCTAssertTrue(r.ax.lookups.isEmpty, "found in the next turn, after the overlay is drawn")
        r.sched.runAll()
        XCTAssertEqual(Set(r.ax.lookups), [1, 2, 3])
        r.ax.windows.removeAll { $0.snapshot.id == 2 }
        let new = window(r, 4, Rect(x: 200, y: 200, width: 500, height: 300))
        r.ax.lookups = []
        XCTAssertTrue(r.service.hotswap(2, 1), "either order of the pair")
        XCTAssertEqual(r.ax.lookups, [4], "only the window that appeared since the chord")
        r.sched.runAll()
        XCTAssertEqual(a.frame, r.expected("1.2.1"))
        XCTAssertEqual(b.frame, r.expected("2.3.w"))
        XCTAssertTrue(new.touched)
        XCTAssertFalse(gone.touched)
        XCTAssertEqual(r.fb.beeps, 0)
    }

    /// R2: what was found for another pair is not used (and is used at most once).
    func testPreparedForAnotherPairIsNotUsed() {
        let r = Rig()
        r.ax.liveFrames = true
        _ = window(r, 1, r.expected("2.2.1"))
        _ = window(r, 2, Rect(x: 2000, y: 100, width: 400, height: 300))
        r.service.prepareHotswap(1, 2)
        r.sched.runAll()
        r.ax.lookups = []
        XCTAssertTrue(r.service.hotswap(2, 3))
        XCTAssertEqual(Set(r.ax.lookups), [1, 2])
    }

    /// R5: a size-kept window = one position request; a zone shrinking on a smaller monitor = size first; one growing
    /// = position first.
    func testWriteOrderFollowsTheSizeChange() {
        let r = Rig()
        r.ax.liveFrames = true
        let free = window(r, 1, Rect(x: 192, y: 236, width: 960, height: 422))
        let zone = window(r, 2, r.expected("2.q.12"))
        let small = window(r, 3, r.expected("3.q.12"))
        XCTAssertTrue(r.service.hotswap(2, 3))
        r.sched.runAll()
        XCTAssertEqual(free.setFrameOrders, [.positionOnly])
        XCTAssertEqual(free.requests, [.position])
        XCTAssertEqual(zone.setFrameOrders.first, .sizeFirst, "M → B: the zone gets smaller")
        XCTAssertEqual(small.setFrameOrders.first, .positionFirst, "B → M: the zone gets bigger")
        XCTAssertEqual(zone.frame, r.expected("3.q.12"))
        XCTAssertEqual(small.frame, r.expected("2.q.12"))
    }

    /// R5: a position-only window whose size moved after all is corrected with the full order.
    func testPositionOnlyCorrectionUsesTheFullOrder() {
        let r = Rig()
        r.ax.liveFrames = true
        let free = window(r, 1, Rect(x: 192, y: 236, width: 960, height: 422))
        free.onSetFrame = { [weak free] _ in if free?.setFrameCalls.count == 1 { free?.frame?.width = 900 } }
        XCTAssertTrue(r.service.hotswap(1, 2))
        r.sched.runAll()
        XCTAssertEqual(free.setFrameOrders, [.positionOnly, .positionFirst])
        XCTAssertEqual(free.frame?.width, 960)
    }

    func testOrderRule() {
        let f = Rect(x: 0, y: 0, width: 800, height: 600)
        XCTAssertEqual(PlacementService.hotswapOrder(from: f, to: Rect(x: 9, y: 9, width: 801, height: 599), resizable: true),
                       .positionOnly)
        XCTAssertEqual(PlacementService.hotswapOrder(from: f, to: Rect(x: 9, y: 9, width: 500, height: 600), resizable: true),
                       .sizeFirst)
        XCTAssertEqual(PlacementService.hotswapOrder(from: f, to: Rect(x: 9, y: 9, width: 500, height: 900), resizable: true),
                       .positionFirst)
        XCTAssertEqual(PlacementService.hotswapOrder(from: f, to: Rect(x: 9, y: 9, width: 500, height: 900), resizable: false),
                       .positionOnly)
    }

    /// R1: each hotswapped window has its own placement trace (`hotswap=1<>2`), and one `hotswap-group` line closes
    /// the hotswap once every landing ended.
    func testTraceHasOneLinePerWindowAndOneGroupLine() {
        let r = Rig()
        r.ax.liveFrames = true
        r.service.configuration.placementTrace = true
        var lines: [String] = []
        r.service.trace = PlacementTrace(write: { lines.append($0) }, appName: { _ in "App" })
        _ = window(r, 1, r.expected("2.2.1"))
        _ = window(r, 2, r.expected("1.3.w"))
        XCTAssertTrue(r.service.hotswap(1, 2))
        r.sched.runAll()
        let starts = lines.filter { $0.contains("event=start") && $0.contains("hotswap=1<>2") }
        XCTAssertEqual(starts.count, 2)
        XCTAssertEqual(Set(starts.map { $0.components(separatedBy: "placement=")[1].prefix(2) }).count, 2, "own ids")
        let group = lines.filter { $0.contains("event=hotswap-group") }
        XCTAssertEqual(group.count, 1, lines.joined(separator: "\n"))
        XCTAssertTrue(group[0].contains("windows=2"))
        XCTAssertTrue(group[0].contains("start_ms=0"))
        XCTAssertTrue(group[0].contains("land_span_ms=0"))
        XCTAssertTrue(group[0].contains("corrections=0"))
        XCTAssertTrue(group[0].contains("fullscreen_wait=no"))
        XCTAssertEqual(lines.filter { $0.contains("event=settled") }.count, 2)
        XCTAssertLessThan(lines.lastIndex { $0.contains("event=settled") }!, lines.firstIndex { $0.contains("hotswap-group") }!)
    }

    /// R1 (§30.10 ①): the full-screen wait is traced — the exit asked, a Space change while waiting, the windows out
    /// of full screen, and the window going full screen again.
    func testFullScreenWaitIsTraced() {
        let r = Rig()
        r.ax.liveFrames = true
        r.service.configuration.placementTrace = true
        var lines: [String] = []
        r.service.trace = PlacementTrace(write: { lines.append($0) }, appName: { _ in "App" })
        let full = window(r, 1, FakeDisplays.left.visibleFrame); full.isFullScreen = true
        full.onExitFullScreen = { full.isFullScreen = false; full.frame = Rect(x: -1800, y: -100, width: 600, height: 400) }
        _ = window(r, 2, r.expected("2.2.1"))
        XCTAssertTrue(r.service.hotswap(1, 2))
        r.service.spaceDidChange()
        r.sched.runAll()
        for event in ["hotswap-fullscreen-exit", "hotswap-space-change", "hotswap-fullscreen-left", "reenter-fullscreen"] {
            XCTAssertEqual(lines.filter { $0.contains("event=\(event)") }.count, 1, event)
        }
        XCTAssertTrue(lines.contains { $0.contains("event=hotswap-fullscreen-left") && $0.contains("spaces=1") })
        XCTAssertTrue(lines.contains { $0.contains("event=hotswap-group") && $0.contains("fullscreen_wait=yes") })
    }

    /// §30.10 ① fix (intermittent, 2026-12-04): the windows out of full screen are swapped only after the Space change
    /// that leaving full screen makes (frames steady after it), or after the fallback checks when no change is seen.
    func testWaitForTheSpaceChangeBeforeSwapping() {
        for spaceChange in [true, false] {
            let r = Rig()
            r.ax.liveFrames = true
            let full = window(r, 1, FakeDisplays.left.visibleFrame); full.isFullScreen = true
            full.onExitFullScreen = { full.isFullScreen = false; full.frame = Rect(x: -1800, y: -100, width: 600, height: 400) }
            let w = window(r, 2, r.expected("2.2.1"))
            XCTAssertTrue(r.service.hotswap(1, 2))
            var checks = 0
            while !w.touched, let i = r.sched.pending.indices.min(by: { r.sched.pending[$0].due < r.sched.pending[$1].due }) {
                let next = r.sched.pending.remove(at: i)
                next.work()
                checks += 1
                if spaceChange, checks == 2 { r.service.spaceDidChange() }
            }
            XCTAssertTrue(w.touched)
            XCTAssertEqual(checks, spaceChange ? 4 : PlacementService.hotswapNoSpaceChangePolls,
                           spaceChange ? "three steady reads after the change" : "fallback")
        }
    }

    /// §30.10 ① fix (user report 2026-12-04): the window that left full screen on A still goes to B when the window
    /// list right after the transition misses it (not listed, or its listed frame does not match AX).
    func testWindowThatLeftFullScreenSwapsEvenWhenTheListMissesIt() {
        for listed in [false, true] {
            let r = Rig()
            r.ax.liveFrames = !listed
            let full = window(r, 1, FakeDisplays.left.visibleFrame); full.isFullScreen = true
            full.onExitFullScreen = { full.isFullScreen = false; full.frame = Rect(x: -1800, y: -100, width: 600, height: 400) }
            if !listed { r.ax.offScreen = [] ; r.ax.unreachable = [] }
            let other = window(r, 2, r.expected("2.2.1"))
            XCTAssertTrue(r.service.hotswap(1, 2))
            if !listed { r.ax.windows.removeAll { $0.snapshot.id == 1 } }  // gone from the list after the exit
            else { r.ax.unreachable = [1] }                                 // listed, but its frame match fails
            r.service.spaceDidChange()
            r.sched.runAll()
            XCTAssertEqual(other.frame, r.expected("1.2.1"))
            XCTAssertEqual(full.frame, Rect(x: 120, y: 100, width: 600, height: 400), "listed=\(listed): A's window went to B")
            XCTAssertEqual(full.enterFullScreenCalls, 1)
            XCTAssertEqual(r.fb.beeps, 0)
        }
    }

    /// §30.10 ① fix (user report 2026-12-04): windows that leaving full screen brings into view on A (its desktop,
    /// hidden behind the full-screen Space when the chord was let go) stay; the full-screen window and B's swap.
    func testWindowsRevealedByLeavingFullScreenStay() {
        let r = Rig()
        r.ax.liveFrames = true
        let full = window(r, 1, FakeDisplays.left.visibleFrame); full.isFullScreen = true
        let behind = FakeWindow(frame: r.expected("1.2.1"), pid: 109)
        full.onExitFullScreen = {
            full.isFullScreen = false; full.frame = Rect(x: -1800, y: -100, width: 600, height: 400)
            r.ax.add(id: 9, behind)  // A's desktop comes into view
        }
        let other = window(r, 2, r.expected("2.2.1"))
        XCTAssertTrue(r.service.hotswap(1, 2))
        r.service.spaceDidChange()
        r.sched.runAll()
        XCTAssertFalse(behind.touched, "not on screen when the chord was let go")
        XCTAssertEqual(full.frame, Rect(x: 120, y: 100, width: 600, height: 400))
        XCTAssertEqual(other.frame, r.expected("1.2.1"))
    }

    /// §32 ZP-110 `hotswap.fullscreen_revealed = swap`: the windows leaving full screen brings into view on A go too —
    /// to B's same zone — alongside the full-screen window and B's.
    func testRevealedWindowsSwapTooWhenSetToSwap() {
        let r = Rig()
        r.ax.liveFrames = true
        r.service.configuration.hotswap.revealed = .swap
        let full = window(r, 1, FakeDisplays.left.visibleFrame); full.isFullScreen = true
        let behind = FakeWindow(frame: r.expected("1.2.1"), pid: 109)
        full.onExitFullScreen = {
            full.isFullScreen = false; full.frame = Rect(x: -1800, y: -100, width: 600, height: 400)
            r.ax.add(id: 9, behind)
        }
        let other = window(r, 2, r.expected("2.2.1"))
        XCTAssertTrue(r.service.hotswap(1, 2))
        r.service.spaceDidChange()
        r.sched.runAll()
        XCTAssertEqual(behind.frame, r.expected("2.2.1"), "swap: the revealed window goes to B's same zone")
        XCTAssertEqual(full.frame, Rect(x: 120, y: 100, width: 600, height: 400))
        XCTAssertEqual(other.frame, r.expected("1.2.1"))
    }

    /// §30.10 ① fix: full screen again only after every landing of the hotswap ended (all verify reads), never under
    /// another window's landing.
    func testFullScreenAgainOnlyAfterEveryLandingEnded() {
        let r = Rig()
        r.ax.liveFrames = true
        r.service.configuration.placementTrace = true
        var lines: [String] = []
        r.service.trace = PlacementTrace(write: { lines.append($0) }, appName: { _ in "App" })
        let full = window(r, 1, FakeDisplays.left.visibleFrame); full.isFullScreen = true
        full.onExitFullScreen = { full.isFullScreen = false; full.frame = Rect(x: -1800, y: -100, width: 600, height: 400) }
        let slow = window(r, 2, r.expected("2.2.1"))
        slow.ignoreSizeCalls = 1  // one correction: its landing ends later than the full-screen window's
        XCTAssertTrue(r.service.hotswap(1, 2))
        r.service.spaceDidChange()
        r.sched.runAll()
        XCTAssertEqual(full.enterFullScreenCalls, 1)
        let reenter = lines.firstIndex { $0.contains("event=reenter-fullscreen") }!
        XCTAssertTrue(lines[reenter].contains("open_landings=0"), lines[reenter])
        XCTAssertTrue(lines[reenter].contains("after=settled"))
        XCTAssertLessThan(lines.lastIndex { $0.contains("event=settled") }!, reenter)
        XCTAssertEqual(slow.frame, r.expected("1.2.1"))
    }
}

/// §30.11 R3 · R4 on the ghost animator: a held plate covers, stays after the end, and fades only on `reveal`.
final class GhostHoldTests: XCTestCase {
    func testHeldPlateCoversStaysAndFadesOnReveal() {
        let plate = FakePlate()
        let ghost = GhostWindowAnimator(durationMs: 250, plate: plate)
        let w = FakeWindow(frame: Rect(x: 0, y: 0, width: 100, height: 100))
        var done = 0
        ghost.animate(window: w, from: Rect(x: 0, y: 0, width: 100, height: 100), to: Rect(x: 500, y: 0, width: 100, height: 100),
                      holding: true) { done += 1 }
        XCTAssertEqual(plate.covers, [true])
        plate.travelCompletion?()
        XCTAssertEqual(done, 1)
        XCTAssertFalse(plate.events.contains { if case .hide = $0 { return true }; return false }, "held: still on")
        ghost.reveal(fade: 0.12)
        ghost.reveal(fade: 0.12)
        XCTAssertEqual(plate.events.filter { if case .hide = $0 { return true }; return false }, [.hide(fade: 0.12)])
    }

    func testUnheldPlateFadesAtTheEndAsBefore() {
        let plate = FakePlate()
        let ghost = GhostWindowAnimator(durationMs: 250, plate: plate)
        let w = FakeWindow(frame: Rect(x: 0, y: 0, width: 100, height: 100))
        ghost.animate(window: w, from: Rect(x: 0, y: 0, width: 100, height: 100), to: Rect(x: 500, y: 0, width: 100, height: 100)) {}
        XCTAssertEqual(plate.covers, [false])
        plate.travelCompletion?()
        XCTAssertEqual(plate.events.last, .hide(fade: 0.1))
        ghost.reveal(fade: 0.12)
        XCTAssertEqual(plate.events.last, .hide(fade: 0.1), "nothing held: reveal does nothing")
    }

    func testFinishNowHidesAHeldPlateAtOnce() {
        let plate = FakePlate()
        let ghost = GhostWindowAnimator(durationMs: 250, plate: plate)
        let w = FakeWindow(frame: Rect(x: 0, y: 0, width: 100, height: 100))
        ghost.animate(window: w, from: Rect(x: 0, y: 0, width: 100, height: 100), to: Rect(x: 500, y: 0, width: 100, height: 100),
                      holding: true) {}
        plate.travelCompletion?()
        ghost.finishNow()
        XCTAssertEqual(plate.events.last, .hide(fade: 0))
    }
}
