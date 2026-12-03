import XCTest
import ZonepadCore
@testable import ZonepadKit

/// spec §17.8 ZP-55 (2026-12-03 사용자 지시 「멀티매핑시, 순차적으로 매핑하는 모션 보여주지말고 매핑이 끝나면 다수의 화면이
/// 동시에 매핑되게끔」): zone keys only set places; when the batch is over every window moves at once.
extension MultiMappingSessionTests {
    /// A live coordinator whose animators are fakes: the first is the mode's own, the others are built per window.
    func groupMover(_ r: Rig) -> (primary: FakeAnimator, extras: () -> [FakeAnimator]) {
        let primary = FakeAnimator()
        var built: [FakeAnimator] = []
        r.service.mover = AnimationCoordinator(mode: .live, motion: FakeMotion().settings, immediate: ImmediateMover(),
                                               ghost: FakeAnimator(), live: primary,
                                               makeAnimator: { _ in let a = FakeAnimator(); built.append(a); return a })
        return (primary, { built })
    }

    /// While places are set no window moves and no animation starts; the last place starts one animation per
    /// window in the same turn; each lands on its zone and the landing checks never pull one back.
    func testBatchLandsAllWindowsTogether() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        r.ax.liveFrames = true
        let (primary, extras) = groupMover(r)
        let w = windows(r, 3)
        pick(s, [.digit1, .digit2, .digit3])
        tap(s, .digit2); tap(s, .digit3)
        tap(s, .digit1); tap(s, .digit2)
        XCTAssertTrue(primary.animations.isEmpty, "no motion while places are set")
        XCTAssertTrue(extras().isEmpty)
        XCTAssertTrue(w.allSatisfy { $0.setFrameCalls.isEmpty })
        tap(s, .q)  // the last place
        XCTAssertTrue(s.isIdle)
        XCTAssertEqual(primary.animations.count, 1)
        XCTAssertEqual(extras().count, 2, "one animator per further window")
        XCTAssertEqual(extras().map(\.animations.count), [1, 1])
        XCTAssertTrue(([primary] + extras()).allSatisfy(\.isRunning), "all three run at the same time")
        XCTAssertEqual(([primary] + extras()).map { $0.animations[0].to },
                       [r.expected("2.3.1"), r.expected("2.3.2"), r.expected("2.3.q")])
        XCTAssertTrue(w.allSatisfy { $0.setFrameCalls.isEmpty }, "the real frames are set at each animation's end")
        // the animations end in another order than they started: each window lands on its own zone
        extras()[1].complete(); primary.complete(); extras()[0].complete()
        XCTAssertEqual(w[0].setFrameCalls, [r.expected("2.3.1")])
        XCTAssertEqual(w[1].setFrameCalls, [r.expected("2.3.2")])
        XCTAssertEqual(w[2].setFrameCalls, [r.expected("2.3.q")])
        r.sched.runAll()  // the landing checks (ZP-58) of all three
        XCTAssertEqual(w.map(\.frame), [r.expected("2.3.1"), r.expected("2.3.2"), r.expected("2.3.q")],
                       "no window's check pulls another back")
        XCTAssertEqual(r.fb.beeps, 0)
    }

    /// `animation = none`: every window jumps at once at the end, none before.
    func testBatchWithoutAnimationJumpsAtTheEnd() {
        var c = ZonepadConfiguration.defaults
        c.animationMode = .none
        let r = Rig(config: c); let o = FakeOverlay(); let s = makeSession(r, o, config: c)
        r.service.mover = AnimationCoordinator(mode: .none, motion: FakeMotion().settings, immediate: ImmediateMover(),
                                               ghost: FakeAnimator(), live: FakeAnimator())
        let w = windows(r, 2)
        pick(s, [.digit1, .digit2])
        tap(s, .digit2); tap(s, .digit2)
        tap(s, .digit1)
        XCTAssertTrue(w.allSatisfy { $0.setFrameCalls.isEmpty })
        tap(s, .digit2)
        XCTAssertEqual(w[0].setFrameCalls, [r.expected("2.2.1")])
        XCTAssertEqual(w[1].setFrameCalls, [r.expected("2.2.2")])
    }

    /// Cancelling (the last esc, the timeout) drops every place: nothing moves.
    func testCancelledBatchMovesNothing() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        let w = windows(r, 3)
        pick(s, [.digit1, .digit2, .digit3])
        tap(s, .digit2); tap(s, .digit3)
        tap(s, .digit1); tap(s, .digit2)
        tap(s, .escape); tap(s, .escape); tap(s, .escape)
        XCTAssertTrue(s.isIdle)
        r.sched.runAll()
        XCTAssertTrue(w.allSatisfy { !$0.touched }, "esc: no window moved, none focused")
        // the timeout
        pick(s, [.digit1, .digit2])
        tap(s, .digit2); tap(s, .digit3)
        tap(s, .digit1)
        now += 3_100
        s.handle(.tick(at: now))
        XCTAssertTrue(s.isIdle)
        XCTAssertTrue(w.allSatisfy { !$0.touched }, "timeout: no window moved")
    }

    /// Places on two monitors stay set across esc and land together, with the finish key leaving the rest in place.
    func testPlacesOnTwoMonitorsLandTogether() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        r.ax.liveFrames = true
        let (primary, extras) = groupMover(r)
        let w = windows(r, 3)
        pick(s, [.digit1, .digit2, .digit3])
        tap(s, .digit2); tap(s, .digit2)
        tap(s, .digit1)                          // window 1 → mid, left half
        tap(s, .escape); tap(s, .escape)
        tap(s, .digit1); tap(s, .digit2)
        XCTAssertEqual(deck(o)?.cards.map(\.id), [2, 3])
        tap(s, .digit2)                          // window 2 → left monitor, right half
        XCTAssertTrue(primary.animations.isEmpty)
        XCTAssertTrue(w.allSatisfy { $0.setFrameCalls.isEmpty })
        tap(s, .f)                               // finish: window 3 has no place
        XCTAssertTrue(s.isIdle)
        XCTAssertEqual(([primary] + extras()).map { $0.animations.first?.to },
                       [r.expected("2.2.1"), r.expected("1.2.2")])
        primary.complete(); extras()[0].complete()
        XCTAssertEqual(w[0].setFrameCalls, [r.expected("2.2.1")])
        XCTAssertEqual(w[1].setFrameCalls, [r.expected("1.2.2")])
        XCTAssertFalse(w[2].touched, "no place: it stays where it is")
        XCTAssertEqual(w[0].focusCalls, 1)
    }

    /// With `allow_same_zone`, two windows given the same zone land overlapped — the batch never swaps with its own.
    func testSameZoneTwiceLandsOverlapped() {
        var c = ZonepadConfiguration.defaults
        c.multi.allowSameZone = true
        let r = Rig(config: c); let o = FakeOverlay(); let s = makeSession(r, o, config: c)
        r.ax.liveFrames = true
        let w = windows(r, 2)
        pick(s, [.digit1, .digit2])
        tap(s, .digit2); tap(s, .digit3)
        tap(s, .digit1); tap(s, .digit1)
        XCTAssertEqual(w[0].setFrameCalls, [r.expected("2.3.1")])
        XCTAssertEqual(w[1].setFrameCalls, [r.expected("2.3.1")])
        XCTAssertEqual(r.fb.beeps, 0)
    }
}

/// The coordinator's group: moves collected between `beginGroup` and `endGroup` start together.
final class AnimationGroupTests: XCTestCase {
    func testGroupStartsEveryMoveTogether() {
        let primary = FakeAnimator()
        var built: [FakeAnimator] = []
        let c = AnimationCoordinator(mode: .live, motion: FakeMotion().settings, immediate: ImmediateMover(),
                                     ghost: FakeAnimator(), live: primary,
                                     makeAnimator: { _ in let a = FakeAnimator(); built.append(a); return a })
        let w = (0..<3).map { i in FakeWindow(frame: Rect(x: Double(i) * 100, y: 0, width: 50, height: 50)) }
        let to = (0..<3).map { i in Rect(x: 1000 + Double(i) * 100, y: 500, width: 200, height: 200) }
        c.beginGroup()
        for i in 0..<3 { c.move(w[i], to: to[i], from: w[i].frame, visualFrom: nil) }
        XCTAssertTrue(primary.animations.isEmpty, "collected, not started")
        XCTAssertTrue(c.isMoving)
        c.endGroup()
        XCTAssertEqual(primary.animations.map(\.to), [to[0]])
        XCTAssertEqual(built.map { $0.animations.map(\.to) }, [[to[1]], [to[2]]])
        XCTAssertTrue(([primary] + built).allSatisfy(\.isRunning))
        // §7 ②: settling one window ends only its own animation
        c.settle(w[1])
        XCTAssertEqual(w[1].setFrameCalls, [to[1]])
        XCTAssertTrue(primary.isRunning && built[1].isRunning)
        c.settleAll()
        XCTAssertEqual(w.map(\.setFrameCalls), [[to[0]], [to[1]], [to[2]]])
        XCTAssertFalse(c.isMoving)
        // a second group reuses the built animators
        c.beginGroup()
        for i in 0..<3 { c.move(w[i], to: to[2 - i], from: w[i].frame, visualFrom: nil) }
        c.endGroup()
        XCTAssertEqual(built.count, 2)
        c.settleAll()
    }

    /// Without a way to build more animators the further windows of a group move at once (never a lost move).
    func testGroupWithoutBuilderMovesTheRestAtOnce() {
        let primary = FakeAnimator()
        let c = AnimationCoordinator(mode: .ghost, motion: FakeMotion().settings, immediate: ImmediateMover(),
                                     ghost: primary, live: FakeAnimator())
        let a = FakeWindow(frame: Rect(x: 0, y: 0, width: 50, height: 50))
        let b = FakeWindow(frame: Rect(x: 100, y: 0, width: 50, height: 50))
        let ta = Rect(x: 500, y: 500, width: 100, height: 100), tb = Rect(x: 700, y: 500, width: 100, height: 100)
        c.beginGroup()
        c.move(a, to: ta, from: a.frame, visualFrom: nil)
        c.move(b, to: tb, from: b.frame, visualFrom: nil)
        c.endGroup()
        XCTAssertEqual(primary.animations.map(\.to), [ta])
        XCTAssertEqual(b.setFrameCalls, [tb])
        primary.complete()
        XCTAssertEqual(a.setFrameCalls, [ta])
    }
}
