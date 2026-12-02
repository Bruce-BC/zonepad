import XCTest
import ZonepadCore
@testable import ZonepadKit

/// §5.4 미리보기 판 = §5.10 ghost 판: the zone-selection preview plate and how placement starts from it.
final class PreviewPlateTests: XCTestCase {
    var now: Millis = 1_000
    let windowFrame = Rect(x: 100, y: 100, width: 400, height: 300)

    struct Setup {
        let r = Rig()
        let o = FakeOverlay()
        let plate = FakePlate()
        let motion = FakeMotion()
        let ghost = FakeAnimator(), live = FakeAnimator()
        let s: SessionController
        let w: FakeWindow

        init(mode: AnimationMode = .ghost, config: ZonepadConfiguration = .defaults, frame: Rect, clock: @escaping () -> Millis) {
            var c = config
            c.animationMode = mode
            r.service.mover = AnimationCoordinator(mode: mode, motion: motion.settings, immediate: ImmediateMover(),
                                                   ghost: ghost, live: live)
            s = SessionController(service: r.service, overlay: o, feedback: r.fb, clock: clock, configuration: c)
            s.plate = plate
            s.motion = motion.settings
            w = FakeWindow(frame: frame)
            r.ax.focused = w
        }
    }

    func make(_ mode: AnimationMode = .ghost) -> Setup {
        Setup(mode: mode, frame: windowFrame, clock: { [unowned self] in self.now })
    }

    func down(_ s: SessionController, _ key: PhysicalKey, _ mods: Modifiers = []) {
        now += 10; s.handle(.keyDown(KeyStroke(key: key, modifiers: mods), at: now))
    }
    func up(_ s: SessionController, _ key: PhysicalKey) { now += 10; s.handle(.keyUp(key, at: now)) }
    func tap(_ s: SessionController, _ key: PhysicalKey, _ mods: Modifiers = []) { down(s, key, mods); up(s, key) }
    /// prefix ×2 → monitor 1 (left) → preset 3 (quarters 12/34): zone selection.
    func toZones(_ x: Setup) { tap(x.s, .tab, .option); tap(x.s, .tab, .option); tap(x.s, .digit1); tap(x.s, .digit3) }

    func testPreviewPlateFramesEqualPlacementTargets() {
        let x = make(); toZones(x)
        XCTAssertTrue(x.plate.events.isEmpty, "no plate before a zone key is down")
        down(x.s, .digit1)
        XCTAssertEqual(x.plate.events, [.show(x.r.expected("1.3.1"), appearFrom: windowFrame, settling: 0.25)],
                       "first appearance springs from the captured window's frame")
        down(x.s, .digit2)
        XCTAssertEqual(x.plate.shownFrames.last, x.r.expected("1.3.12"))
        up(x.s, .digit2)
        XCTAssertEqual(x.plate.shownFrames, [x.r.expected("1.3.1"), x.r.expected("1.3.12"), x.r.expected("1.3.1")])
        XCTAssertFalse(x.w.touched, "the real window does not move during the preview")
    }

    func testNonResizablePlateKeepsWindowSize() {
        let x = make(); x.w.isResizable = false; toZones(x)
        down(x.s, .digit2)
        let t = x.r.expected("1.3.2")
        XCTAssertEqual(x.plate.shownFrames, [Rect(x: t.x, y: t.y, width: windowFrame.width, height: windowFrame.height)])
    }

    func testPendingNonRectangleKeepsLastValidFrame() {
        let x = make(); toZones(x)
        down(x.s, .digit1); down(x.s, .digit4)  // 1+4 is not a rectangle: shape stays 1, 4 pending
        down(x.s, .digit2)                      // 1+2+4: still not a rectangle
        XCTAssertEqual(x.plate.shownFrames, [x.r.expected("1.3.1")])
        down(x.s, .digit3)                      // 1+2+3+4: whole display
        XCTAssertEqual(x.plate.shownFrames, [x.r.expected("1.3.1"), x.r.expected("1.3.1234")])
    }

    func testRejectHidesPlate() {
        let x = make(); toZones(x)
        down(x.s, .digit1); down(x.s, .digit4); up(x.s, .digit1); up(x.s, .digit4)
        XCTAssertEqual(x.plate.events.last, .hide(fade: 0.1))
        XCTAssertNil(x.plate.plateFrame)
        XCTAssertFalse(x.w.touched)
        XCTAssertTrue(x.ghost.animations.isEmpty)
    }

    func testBackToPresetsHidesPlate() {
        let x = make(); toZones(x)
        down(x.s, .digit1)
        down(x.s, .delete)
        XCTAssertEqual(x.plate.events.last, .hide(fade: 0.1))
    }

    func testCancelAndResetHidePlate() {
        let x = make(); toZones(x)
        down(x.s, .digit1); down(x.s, .escape)
        XCTAssertEqual(x.plate.events.last, .hide(fade: 0.1))
        XCTAssertFalse(x.s.isIdle, "the first esc only steps back")
        for _ in 0..<6 where !x.s.isIdle { tap(x.s, .escape) }  // zones -> preset -> monitor -> observation -> end
        XCTAssertTrue(x.s.isIdle, "esc keeps stepping back until the session ends")
        XCTAssertEqual(x.plate.events.last, .hide(fade: 0.1))
        XCTAssertFalse(x.w.touched)

        let y = make(); toZones(y)
        down(y.s, .digit1)
        y.s.reset()  // event tap disabled / permission lost
        XCTAssertEqual(y.plate.events.last, .hide(fade: 0.1))
        XCTAssertFalse(y.w.touched)
    }

    func testGhostPlacementStartsFromPlateFrameAndSetsWindowOnce() {
        let x = make(); toZones(x)
        down(x.s, .digit1); down(x.s, .digit2)
        let midSpring = Rect(x: 50, y: 60, width: 700, height: 400)
        x.plate.presented = midSpring
        up(x.s, .digit1); up(x.s, .digit2)
        let target = x.r.expected("1.3.12")
        XCTAssertEqual(x.ghost.animations.count, 1)
        XCTAssertEqual(x.ghost.animations.first?.from, midSpring, "travel starts where the plate is on screen")
        XCTAssertEqual(x.ghost.animations.first?.to, target)
        XCTAssertFalse(x.w.touched)
        x.ghost.complete()
        XCTAssertEqual(x.w.setFrameCalls, [target], "exactly one real set")
        XCTAssertEqual(x.plate.events.filter { if case .hide = $0 { return true }; return false }.count, 1,
                       "the session hides its preview once; the session end does not hide the travelling plate again")
    }

    func testSettledPlateSetsWindowAtOnce() {
        let x = make(); toZones(x)
        down(x.s, .digit1); up(x.s, .digit1)  // plate settled on the target (presented == target)
        XCTAssertTrue(x.ghost.animations.isEmpty, "nothing left to travel")
        XCTAssertEqual(x.w.setFrameCalls, [x.r.expected("1.3.1")])
        XCTAssertEqual(x.plate.events.last, .hide(fade: 0.1))
    }

    func testLivePlacementSlidesWindowFromItsOwnFrameAndFadesPlate() {
        let x = make(.live); toZones(x)
        down(x.s, .digit1)
        x.plate.presented = Rect(x: 50, y: 60, width: 700, height: 400)
        up(x.s, .digit1)
        XCTAssertEqual(x.live.animations.first?.from, windowFrame)
        XCTAssertEqual(x.plate.events.last, .hide(fade: 0.1))
    }

    func testReduceMotionSetsPlateWithoutSpringAndHidesAtPlacement() {
        let x = make(); x.motion.reduceMotion = true; toZones(x)
        down(x.s, .digit1)
        XCTAssertEqual(x.plate.events, [.show(x.r.expected("1.3.1"), appearFrom: windowFrame, settling: 0)])
        up(x.s, .digit1)
        XCTAssertEqual(x.plate.events.last, .hide(fade: 0))
        XCTAssertEqual(x.w.setFrameCalls, [x.r.expected("1.3.1")])
        XCTAssertTrue(x.ghost.animations.isEmpty)
    }

    func testNoneModeSetsPlateWithoutSpring() {
        let x = make(.none); toZones(x)
        down(x.s, .digit1)
        XCTAssertEqual(x.plate.events, [.show(x.r.expected("1.3.1"), appearFrom: windowFrame, settling: 0)])
        up(x.s, .digit1)
        XCTAssertEqual(x.plate.events.last, .hide(fade: 0))
    }

    func testOverlayDelaySuppressesPlate() {
        let x = make(); x.o.isPresented = false; toZones(x)
        down(x.s, .digit1); down(x.s, .digit2)
        XCTAssertTrue(x.plate.events.isEmpty, "no plate while the overlay is held back")
        up(x.s, .digit1); up(x.s, .digit2)
        XCTAssertEqual(x.ghost.animations.first?.from, windowFrame, "window animation only, from the window")
        XCTAssertTrue(x.plate.events.isEmpty)
    }

    func testCLIPlaceDuringSessionDoesNotTakeThePreviewPlate() {
        let x = make(); toZones(x)
        let other = FakeWindow(frame: Rect(x: 300, y: 300, width: 400, height: 300))
        x.r.ax.apps["Other"] = other
        down(x.s, .digit1); down(x.s, .digit2)
        let preview = x.r.expected("1.3.12")
        let before = x.plate.events
        XCTAssertTrue(x.r.handler().handle(.place(address: "2.1.1", app: "Other")).ok)
        XCTAssertEqual(other.setFrameCalls, [x.r.expected("2.1.1")], "the CLI move lands at once")
        XCTAssertTrue(x.ghost.animations.isEmpty, "no ghost travel on the session's plate")
        XCTAssertEqual(x.plate.events, before, "the preview plate is not moved or hidden")
        XCTAssertEqual(x.plate.plateFrame, preview)
        // the session's own placement still travels from the plate
        let midSpring = Rect(x: 50, y: 60, width: 700, height: 400)
        x.plate.presented = midSpring
        up(x.s, .digit1); up(x.s, .digit2)
        XCTAssertEqual(x.ghost.animations.count, 1)
        XCTAssertEqual(x.ghost.animations.first?.from, midSpring)
        x.ghost.complete()
        XCTAssertEqual(x.w.setFrameCalls, [preview])
        // after the session, CLI moves animate again
        let again = x.r.handler().handle(.place(address: "2.3.2", app: "Other"))
        XCTAssertTrue(again.ok, again.message)
        XCTAssertEqual(x.ghost.animations.count, 2)
    }

    func testCLIPlaceBeforeAnyZoneKeyStillDoesNotTakeThePlate() {
        let x = make(); toZones(x)  // zone stage, no plate yet
        let other = FakeWindow(frame: Rect(x: 300, y: 300, width: 400, height: 300))
        x.r.ax.apps["Other"] = other
        XCTAssertTrue(x.r.handler().handle(.place(address: "2.1.1", app: "Other")).ok)
        XCTAssertTrue(x.ghost.animations.isEmpty, "a travel now would be cut off by the next preview")
        XCTAssertEqual(other.setFrameCalls, [x.r.expected("2.1.1")])
    }

    // MARK: - AnimationCoordinator with a visual start

    func testCoordinatorGhostUsesVisualFromLiveIgnoresIt() {
        let a = Rect(x: 100, y: 100, width: 400, height: 300), b = Rect(x: 1000, y: 50, width: 800, height: 600)
        let p = Rect(x: 900, y: 40, width: 820, height: 610)
        let x = make()
        let ghostMover = AnimationCoordinator(mode: .ghost, motion: x.motion.settings, immediate: ImmediateMover(),
                                              ghost: x.ghost, live: x.live)
        let w = FakeWindow(frame: a)
        ghostMover.move(w, to: b, from: a, visualFrom: p)
        XCTAssertEqual(x.ghost.animations.first?.from, p)
        x.ghost.complete()
        XCTAssertEqual(w.setFrameCalls, [b])

        let liveMover = AnimationCoordinator(mode: .live, motion: x.motion.settings, immediate: ImmediateMover(),
                                             ghost: x.ghost, live: x.live)
        let w2 = FakeWindow(frame: a)
        liveMover.move(w2, to: b, from: a, visualFrom: p)
        XCTAssertEqual(x.live.animations.first?.from, a)

        // a plate within half a pixel of the target counts as settled
        let w3 = FakeWindow(frame: a)
        let ghostCount = x.ghost.animations.count
        ghostMover.move(w3, to: b, from: a, visualFrom: Rect(x: b.x + 0.2, y: b.y - 0.2, width: b.width, height: b.height))
        XCTAssertEqual(x.ghost.animations.count, ghostCount)
        XCTAssertEqual(w3.setFrameCalls, [b])
    }

    // MARK: - GhostWindowAnimator drives the shared plate

    func testGhostAnimatorTravelsOnSharedPlate() {
        let a = Rect(x: 100, y: 100, width: 400, height: 300), b = Rect(x: 1000, y: 50, width: 800, height: 600)
        let plate = FakePlate()
        let g = GhostWindowAnimator(durationMs: 250, plate: plate)
        var done = 0
        g.animate(window: FakeWindow(frame: a), from: a, to: b) { done += 1 }
        XCTAssertEqual(plate.events, [.travel(from: a, to: b)])
        plate.travelCompletion?()
        XCTAssertEqual(done, 1)
        XCTAssertEqual(plate.events.last, .hide(fade: 0.1), "plate fades once the real window is in place")
        plate.travelCompletion?()
        g.finishNow()
        XCTAssertEqual(done, 1, "completion runs exactly once")

        g.animate(window: FakeWindow(frame: a), from: a, to: b) { done += 1 }
        g.finishNow()  // next prefix
        XCTAssertEqual(done, 2)
        XCTAssertEqual(plate.events.last, .hide(fade: 0), "settled: plate hidden at once")
    }
}
