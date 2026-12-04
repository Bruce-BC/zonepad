import AppKit
import XCTest
import ZonepadCore
@testable import ZonepadKit

/// Records calls; `complete()` fires the pending completion (as the real animator does at the end).
final class FakeAnimator: Animator {
    var animations: [(from: Rect, to: Rect)] = []
    var finishNowCalls = 0
    /// false = a misbehaving animator that does not complete inside `finishNow`.
    var completesOnFinishNow = true
    var log: ((String) -> Void)?
    private var completion: (() -> Void)?
    var isRunning: Bool { completion != nil }

    /// §30.11 R3: `holding` of each animation, and every `reveal` fade asked.
    var holds: [Bool] = []
    var reveals: [TimeInterval] = []

    func animate(window: WindowPort, from: Rect, to: Rect, completion: @escaping () -> Void) {
        animate(window: window, from: from, to: to, holding: false, completion: completion)
    }

    func animate(window: WindowPort, from: Rect, to: Rect, holding: Bool, completion: @escaping () -> Void) {
        animations.append((from, to))
        holds.append(holding)
        self.completion = completion
    }

    func reveal(fade: TimeInterval) {
        reveals.append(fade)
        log?("reveal")
    }

    func finishNow() {
        finishNowCalls += 1
        log?("finishNow")
        if completesOnFinishNow { complete() }
    }

    func complete() {
        let c = completion
        completion = nil
        c?()
    }
}

final class FakeMotion {
    var reduceMotion = false
    var reads = 0
    var reduceMotionValue: Bool { reads += 1; return reduceMotion }
}

/// `MotionSettings` view of `FakeMotion` that counts reads (proves the value is not cached).
extension FakeMotion {
    var settings: MotionSettings { CountingMotion(self) }
}

private struct CountingMotion: MotionSettings {
    let fake: FakeMotion
    init(_ fake: FakeMotion) { self.fake = fake }
    var reduceMotion: Bool { fake.reduceMotionValue }
}

final class FakeFrames: FrameSource {
    var starts = 0
    var stops = 0
    private var tick: ((TimeInterval) -> Void)?
    var running: Bool { tick != nil }
    func start(near target: Rect, tick: @escaping (TimeInterval) -> Void) -> Bool {
        starts += 1
        self.tick = tick
        return true
    }
    func stop() { stops += 1; tick = nil }
    func fire(budget: TimeInterval = 1.0 / 60) { tick?(budget) }
}

final class AnimationCoordinatorTests: XCTestCase {
    let a = Rect(x: 100, y: 100, width: 400, height: 300)
    let b = Rect(x: 1000, y: 50, width: 800, height: 600)

    struct Parts {
        let ghost = FakeAnimator(), live = FakeAnimator(), motion = FakeMotion()
        func coordinator(_ mode: AnimationMode) -> AnimationCoordinator {
            AnimationCoordinator(mode: mode, motion: motion.settings, immediate: ImmediateMover(), ghost: ghost, live: live)
        }
    }

    func testNoneMovesImmediately() {
        let p = Parts(); let c = p.coordinator(.none)
        let w = FakeWindow(frame: a)
        c.move(w, to: b, from: a)
        XCTAssertEqual(w.setFrameCalls, [b])
        XCTAssertTrue(p.ghost.animations.isEmpty)
        XCTAssertTrue(p.live.animations.isEmpty)
    }

    func testGhostAnimatesThenSetsRealFrameOnce() {
        let p = Parts(); let c = p.coordinator(.ghost)
        let w = FakeWindow(frame: a)
        c.move(w, to: b, from: a)
        XCTAssertEqual(p.ghost.animations.count, 1)
        XCTAssertEqual(p.ghost.animations.first?.from, a)
        XCTAssertEqual(p.ghost.animations.first?.to, b)
        XCTAssertFalse(w.touched, "real window untouched while the ghost moves")
        p.ghost.complete()
        XCTAssertEqual(w.setFrameCalls, [b], "exactly one real set, at completion")
        p.ghost.complete()
        c.settleAll()
        XCTAssertEqual(w.setFrameCalls, [b], "no second set after completion")
        XCTAssertTrue(p.live.animations.isEmpty)
    }

    func testLiveModeUsesLiveAnimatorAndSetsTargetAtEnd() {
        let p = Parts(); let c = p.coordinator(.live)
        let w = FakeWindow(frame: a)
        c.move(w, to: b, from: a)
        XCTAssertEqual(p.live.animations.count, 1)
        XCTAssertTrue(p.ghost.animations.isEmpty)
        p.live.complete()
        XCTAssertEqual(w.setFrameCalls.last, b)
    }

    func testReduceMotionForcesNone() {
        let p = Parts(); let c = p.coordinator(.ghost)
        p.motion.reduceMotion = true
        let w = FakeWindow(frame: a)
        c.move(w, to: b, from: a)
        XCTAssertEqual(w.setFrameCalls, [b])
        XCTAssertTrue(p.ghost.animations.isEmpty)
        // read at each move, not cached
        p.motion.reduceMotion = false
        let w2 = FakeWindow(frame: a)
        c.move(w2, to: b, from: a)
        XCTAssertEqual(p.ghost.animations.count, 1)
        XCTAssertEqual(p.motion.reads, 2)
    }

    func testSettleAllFinishesRunningAnimationImmediately() {
        let p = Parts(); let c = p.coordinator(.ghost)
        let w = FakeWindow(frame: a)
        c.move(w, to: b, from: a)
        c.settleAll()
        XCTAssertEqual(p.ghost.finishNowCalls, 1)
        XCTAssertEqual(w.frame, b)
        XCTAssertEqual(w.setFrameCalls, [b])
        c.settleAll()
        XCTAssertEqual(p.ghost.finishNowCalls, 1, "nothing left to settle")
    }

    func testSettleAllGuaranteesTargetEvenIfAnimatorDoesNotComplete() {
        let p = Parts(); let c = p.coordinator(.ghost)
        p.ghost.completesOnFinishNow = false
        let w = FakeWindow(frame: a)
        c.move(w, to: b, from: a)
        c.settleAll()
        XCTAssertEqual(w.setFrameCalls, [b])
        p.ghost.complete()  // a late completion must not set the frame again
        XCTAssertEqual(w.setFrameCalls, [b])
    }

    func testNewMoveSettlesPreviousFirst() {
        let p = Parts(); let c = p.coordinator(.ghost)
        let w1 = FakeWindow(frame: a), w2 = FakeWindow(frame: a)
        c.move(w1, to: b, from: a)
        c.move(w2, to: b, from: a)
        XCTAssertEqual(w1.setFrameCalls, [b], "first placement completed before the second starts")
        XCTAssertFalse(w2.touched)
        XCTAssertEqual(p.ghost.animations.count, 2)
    }

    func testNonResizableGhostKeepsSizeAndMovesOriginOnly() {
        let p = Parts(); let c = p.coordinator(.ghost)
        let w = FakeWindow(frame: a); w.isResizable = false
        c.move(w, to: b, from: a)
        XCTAssertEqual(p.ghost.animations.first?.to, Rect(x: b.x, y: b.y, width: a.width, height: a.height))
        p.ghost.complete()
        XCTAssertTrue(w.setFrameCalls.isEmpty)
        XCTAssertEqual(w.setOriginCalls.count, 1)
        XCTAssertEqual(w.setOriginCalls.first?.0, b.x)
        XCTAssertEqual(w.setOriginCalls.first?.1, b.y)
    }

    // MARK: - SessionController: a new prefix never waits for an animation (§5.10 규칙)

    func testNewPrefixDoesNotWaitForAnimation() {
        let r = Rig(); let p = Parts(); let c = p.coordinator(.ghost)
        r.service.mover = c
        let s = SessionController(service: r.service, overlay: FakeOverlay(), feedback: r.fb, clock: { 0 },
                                  configuration: .defaults)
        var order: [String] = []
        p.ghost.log = { order.append($0) }
        r.ax.onFocusedWindow = { order.append("focusedWindow") }
        let w = FakeWindow(frame: a); r.ax.focused = w
        var t: Millis = 0
        func down(_ k: PhysicalKey, _ m: Modifiers = []) -> Bool { t += 10; return s.handle(.keyDown(KeyStroke(key: k, modifiers: m), at: t)) }
        func up(_ k: PhysicalKey) { t += 10; s.handle(.keyUp(k, at: t)) }
        _ = down(.tab, .option); up(.tab); _ = down(.tab, .option); up(.tab)
        for k in [PhysicalKey.digit1, .digit3, .digit1] { _ = down(k); up(k) }
        XCTAssertTrue(p.ghost.isRunning, "ghost animation running after the placement")
        XCTAssertFalse(w.touched)

        var queue: [() -> Void] = []
        s.schedule = { queue.append($0) }
        order.removeAll()
        XCTAssertTrue(down(.tab, .option), "prefix swallowed synchronously")
        XCTAssertTrue(p.ghost.isRunning, "decision did not wait for the animation")
        XCTAssertEqual(p.ghost.finishNowCalls, 0)
        queue.forEach { $0() }
        XCTAssertEqual(order, ["finishNow", "focusedWindow"], "settled before the new target is captured")
        XCTAssertEqual(w.setFrameCalls, [r.expected("1.3.1")])
    }

    func testConfigurationAppliedHookRunsOnlyWhenIdle() {
        let r = Rig()
        let s = SessionController(service: r.service, overlay: FakeOverlay(), feedback: r.fb, clock: { 0 },
                                  configuration: .defaults)
        var applied: [AnimationMode] = []
        s.configurationApplied = { applied.append($0.animationMode) }
        var live = ZonepadConfiguration.defaults; live.animationMode = .live
        s.updateConfiguration(live)
        XCTAssertEqual(applied, [.live], "idle: applied at once")
        r.ax.focused = FakeWindow(frame: a)
        s.handle(.keyDown(KeyStroke(key: .tab, modifiers: .option), at: 10))
        var none = ZonepadConfiguration.defaults; none.animationMode = .none
        s.updateConfiguration(none)
        XCTAssertEqual(applied, [.live], "deferred during a session")
        s.handle(.keyUp(.tab, at: 20))
        s.handle(.keyDown(KeyStroke(key: .escape, modifiers: []), at: 30))
        s.handle(.keyUp(.escape, at: 40))
        XCTAssertEqual(applied.last, AnimationMode.none, "applied when the session ends")
    }

    // MARK: - LiveWindowAnimator (injected clock + frame source)

    func makeLive(_ clock: @escaping () -> TimeInterval, _ frames: FakeFrames) -> (AnimationCoordinator, FakeMotion) {
        let motion = FakeMotion()
        let live = LiveWindowAnimator(durationMs: 250, clock: clock, frames: frames)
        return (AnimationCoordinator(mode: .live, motion: motion.settings, immediate: ImmediateMover(),
                                     ghost: FakeAnimator(), live: live), motion)
    }

    func testLiveFallbackJumpsAfterTwoSlowFrames() {
        var now: TimeInterval = 100
        let frames = FakeFrames()
        let (c, _) = makeLive({ now }, frames)
        let w = FakeWindow(frame: a)
        w.onSetFrame = { _ in now += 0.030 }  // > 1.5 × 16.7 ms
        c.move(w, to: b, from: a)
        XCTAssertEqual(frames.starts, 1)
        now += 1.0 / 60; frames.fire()
        XCTAssertEqual(w.setFrameCalls.count, 1)
        XCTAssertNotEqual(w.setFrameCalls.last, b, "first slow frame is an intermediate step")
        now += 1.0 / 60; frames.fire()
        XCTAssertEqual(w.setFrameCalls.count, 3, "second slow frame → jump straight to the target")
        XCTAssertEqual(w.setFrameCalls.last, b)
        XCTAssertFalse(frames.running, "display link stopped")
        now += 1.0 / 60; frames.fire()
        c.settleAll()
        XCTAssertEqual(w.setFrameCalls.count, 3)
    }

    func testLiveSingleSlowFrameDoesNotFallBack() {
        var now: TimeInterval = 100
        var cost: TimeInterval = 0.030
        let frames = FakeFrames()
        let (c, _) = makeLive({ now }, frames)
        let w = FakeWindow(frame: a)
        w.onSetFrame = { _ in now += cost }
        c.move(w, to: b, from: a)
        now += 1.0 / 60; frames.fire()   // slow
        cost = 0.002
        now += 1.0 / 60; frames.fire()   // fast resets the streak
        cost = 0.030
        now += 1.0 / 60; frames.fire()   // slow again, but not consecutive
        XCTAssertTrue(frames.running)
        XCTAssertEqual(w.setFrameCalls.count, 3)
        XCTAssertFalse(w.setFrameCalls.contains(b))
    }

    func testLiveStepsTowardTargetAndEndsAtTarget() {
        var now: TimeInterval = 100
        let frames = FakeFrames()
        let (c, _) = makeLive({ now }, frames)
        let w = FakeWindow(frame: a)
        c.move(w, to: b, from: a)
        var steps = 0
        while frames.running && steps < 600 { now += 1.0 / 60; frames.fire(); steps += 1 }
        XCTAssertFalse(frames.running)
        XCTAssertEqual(w.setFrameCalls.last, b)
        let xs = w.setFrameCalls.map(\.x)
        XCTAssertEqual(xs, xs.sorted(), "critically damped: no overshoot back")
        XCTAssertGreaterThan(w.setFrameCalls.count, 5, "intermediate frames were set")
        XCTAssertLessThan(Double(steps) / 60, 1.0, "settles well within a second")
    }

    func testLiveFinishNowJumpsToTarget() {
        var now: TimeInterval = 100
        let frames = FakeFrames()
        let (c, _) = makeLive({ now }, frames)
        let w = FakeWindow(frame: a)
        c.move(w, to: b, from: a)
        now += 1.0 / 60; frames.fire()
        c.settleAll()
        XCTAssertEqual(w.setFrameCalls.last, b)
        XCTAssertFalse(frames.running)
        let count = w.setFrameCalls.count
        frames.fire()
        XCTAssertEqual(w.setFrameCalls.count, count)
    }

    // MARK: - spring tuning, overlay transitions, overlay delay

    func testGhostSpringIsCriticallyDampedAndSettlesAtDuration() {
        let s = SpringTuning.critical(keyPath: "position", settling: 0.25)
        XCTAssertEqual(s.damping / (2 * (s.stiffness * s.mass).squareRoot()), 1, accuracy: 1e-9)
        XCTAssertEqual(s.duration, 0.25)
        let wt = (s.stiffness / s.mass).squareRoot() * s.duration
        XCTAssertLessThanOrEqual((1 + wt) * exp(-wt), 0.001 + 1e-9, "within 0.1 % of the target at duration_ms")
        // Core Animation's own estimate (rounded up to 0.1 s steps) agrees: 0.25 s → 0.3 s
        XCTAssertGreaterThanOrEqual(s.settlingDuration, 0.25)
        XCTAssertLessThanOrEqual(s.settlingDuration, 0.35)
    }

    let display = DisplayInfo(id: "M", frame: Rect(x: 0, y: 0, width: 1920, height: 1080),
                              visibleFrame: Rect(x: 0, y: 25, width: 1920, height: 1055))
    let other = DisplayInfo(id: "L", frame: Rect(x: -1920, y: 0, width: 1920, height: 1080),
                            visibleFrame: Rect(x: -1920, y: 25, width: 1920, height: 1055))

    func zonesScene(lit: Set<Int>) -> OverlayScene {
        let grid = DefaultPresets.all[.three]!
        let frames = Dictionary(uniqueKeysWithValues: grid.zones.map {
            ($0, LayoutEngine.frame(for: grid.cells(of: $0)!, in: grid, usable: display.visibleFrame, gap: 1))
        })
        return .zones(display: display, grid: grid, frames: frames, lit: lit, pending: [], rejected: [])
    }

    func testOverlayLitAreaNarrowsDisplayThenZones() {
        let full = Rect(x: 0, y: 0, width: 1920, height: 1080)
        func state(_ s: OverlayScene, _ d: DisplayInfo) -> OverlayPanelState {
            OverlayPanelState(scene: s, displayID: d.id, displayFrame: d.frame)
        }
        XCTAssertEqual(state(.observation(displays: [display, other]), display), OverlayPanelState(stage: .observation, hole: nil))
        let presets = OverlayScene.presets(display: display, presets: ZonepadConfiguration.defaults.presets, recent: nil)
        XCTAssertEqual(state(presets, display), OverlayPanelState(stage: .presets, hole: full))
        XCTAssertEqual(state(presets, other), OverlayPanelState(stage: .presets, hole: nil))
        XCTAssertEqual(state(zonesScene(lit: []), display), OverlayPanelState(stage: .zones, hole: full))
        guard case .zones(_, _, let frames, _, _, _, _, _, _, _) = zonesScene(lit: [1]) else { return XCTFail() }
        XCTAssertEqual(state(zonesScene(lit: [1]), display), OverlayPanelState(stage: .zones, hole: frames[1]))
        let union12 = Rect(x: frames[1]!.x, y: frames[1]!.y, width: frames[2]!.maxX - frames[1]!.x, height: frames[1]!.height)
        XCTAssertEqual(state(zonesScene(lit: [1, 2]), display).hole, union12)
        // window hints (§16.4) dim every display whole
        let hints = OverlayScene.hints([HintMark(label: "1", frame: Rect(x: 10, y: 10, width: 100, height: 100))])
        XCTAssertEqual(state(hints, display), OverlayPanelState(stage: .hints, hole: nil))
        XCTAssertEqual(state(hints, other), OverlayPanelState(stage: .hints, hole: nil))
    }

    func testOverlayTransitionSpringsHoleAndPopsLabels() {
        let full = Rect(x: 0, y: 0, width: 1920, height: 1080)
        let z1 = Rect(x: 0, y: 25, width: 960, height: 527)
        let z12 = Rect(x: 0, y: 25, width: 1920, height: 527)
        let appear = OverlayTransitionPlan.make(from: nil, to: OverlayPanelState(stage: .observation, hole: nil), reduceMotion: false)
        XCTAssertEqual(appear, OverlayTransitionPlan(fadeIn: true, hole: .set, labels: .pop))
        let toPresets = OverlayTransitionPlan.make(from: OverlayPanelState(stage: .observation, hole: nil),
                                                   to: OverlayPanelState(stage: .presets, hole: full), reduceMotion: false)
        XCTAssertEqual(toPresets, OverlayTransitionPlan(fadeIn: false, hole: .crossfade, labels: .pop))
        let press = OverlayTransitionPlan.make(from: OverlayPanelState(stage: .zones, hole: full),
                                               to: OverlayPanelState(stage: .zones, hole: z1), reduceMotion: false)
        XCTAssertEqual(press, OverlayTransitionPlan(fadeIn: false, hole: .spring(from: full, to: z1), labels: .none))
        let merge = OverlayTransitionPlan.make(from: OverlayPanelState(stage: .zones, hole: z1),
                                               to: OverlayPanelState(stage: .zones, hole: z12), reduceMotion: false)
        XCTAssertEqual(merge.hole, .spring(from: z1, to: z12))
        let same = OverlayTransitionPlan.make(from: OverlayPanelState(stage: .zones, hole: z1),
                                              to: OverlayPanelState(stage: .zones, hole: z1), reduceMotion: false)
        XCTAssertEqual(same, OverlayTransitionPlan(fadeIn: false, hole: .set, labels: .none))
    }

    func testOverlayReduceMotionFadesOnly() {
        let full = Rect(x: 0, y: 0, width: 1920, height: 1080)
        let z1 = Rect(x: 0, y: 25, width: 960, height: 527)
        let appear = OverlayTransitionPlan.make(from: nil, to: OverlayPanelState(stage: .observation, hole: nil), reduceMotion: true)
        XCTAssertEqual(appear, OverlayTransitionPlan(fadeIn: true, hole: .set, labels: .none))
        let toZones = OverlayTransitionPlan.make(from: OverlayPanelState(stage: .presets, hole: full),
                                                 to: OverlayPanelState(stage: .zones, hole: z1), reduceMotion: true)
        XCTAssertEqual(toZones, OverlayTransitionPlan(fadeIn: false, hole: .crossfade, labels: .fade))
    }

    func testOverlayDelayEndedSessionShowsNothing() {
        var works: [() -> Void] = []
        var cancels = 0
        let delay = OverlayDelay { _, work in works.append(work); return { cancels += 1 } }
        var rendered: [OverlayScene] = []
        delay.request(.observation(displays: [display]), delayMs: 300, showNow: false) { rendered.append($0) }
        delay.request(.presets(display: display, presets: [:], recent: nil), delayMs: 300, showNow: false) { rendered.append($0) }
        XCTAssertEqual(works.count, 1, "one pending timer")
        delay.cancel()  // session ended (hide) before the delay elapsed
        works.forEach { $0() }
        XCTAssertTrue(rendered.isEmpty)
        XCTAssertEqual(cancels, 1)
    }

    func testOverlayDelayShowsLatestSceneWhenElapsed() {
        var works: [() -> Void] = []
        let delay = OverlayDelay { _, work in works.append(work); return {} }
        var rendered: [OverlayScene] = []
        delay.request(.observation(displays: [display]), delayMs: 300, showNow: false) { rendered.append($0) }
        let presets = OverlayScene.presets(display: display, presets: [:], recent: nil)
        delay.request(presets, delayMs: 300, showNow: false) { rendered.append($0) }
        works.forEach { $0() }
        XCTAssertEqual(rendered, [presets])
        delay.request(.observation(displays: [display]), delayMs: 0, showNow: false) { rendered.append($0) }
        XCTAssertEqual(rendered.count, 2, "no delay → immediate")
    }

    // MARK: - final review minors

    func testLiveSafetyNetFinishesWhenFramesStop() {
        var now: TimeInterval = 100
        let frames = FakeFrames()
        var scheduled: [(delay: TimeInterval, work: () -> Void)] = []
        let live = LiveWindowAnimator(durationMs: 250, clock: { now }, frames: frames,
                                      after: { scheduled.append(($0, $1)) })
        let c = AnimationCoordinator(mode: .live, motion: FakeMotion().settings, immediate: ImmediateMover(),
                                     ghost: FakeAnimator(), live: live)
        let w = FakeWindow(frame: a)
        c.move(w, to: b, from: a)
        XCTAssertEqual(scheduled.count, 1, "one deadline per run")
        XCTAssertGreaterThan(scheduled[0].delay, 0.5 + 0.25 - 1e-9, "expected settle + 0.5 s")
        XCTAssertLessThan(scheduled[0].delay, 2)
        scheduled[0].work()  // no display frame ever arrived
        XCTAssertEqual(w.setFrameCalls, [b], "the window still lands, once")
        XCTAssertFalse(frames.running)

        let w2 = FakeWindow(frame: a)
        c.move(w2, to: b, from: a)
        scheduled[0].work()  // an earlier run's deadline does not end this one
        XCTAssertFalse(w2.touched)
        XCTAssertTrue(frames.running)
        now += 0.01
        scheduled[1].work()
        XCTAssertEqual(w2.setFrameCalls, [b])
    }

    func testOverlayHoleSpringRemovedWhenNextChangeDoesNotSpring() {
        let v = OverlayHostView(frame: NSRect(x: 0, y: 0, width: 1920, height: 1080))
        let style = OverlayStyle(configuration: .defaults)
        func apply(_ s: OverlayScene, appearing: Bool = false, reduceMotion: Bool = false) {
            v.apply(scene: s, displayID: display.id, displayFrame: display.frame, style: style, appearing: appearing,
                    reduceMotion: reduceMotion, settling: 0.25, scale: 2)
        }
        apply(zonesScene(lit: []), appearing: true)
        apply(zonesScene(lit: [1]))
        XCTAssertNotNil(v.dim.animation(forKey: "hole.spring"), "press: the hole springs")
        apply(zonesScene(lit: [1]))
        XCTAssertNotNil(v.dim.animation(forKey: "hole.spring"), "same hole (e.g. a pending key): the spring is already heading there")
        apply(zonesScene(lit: [1, 2]))
        XCTAssertNotNil(v.dim.animation(forKey: "hole.spring"))
        apply(.observation(displays: [display]))
        XCTAssertNil(v.dim.animation(forKey: "hole.spring"), "crossfade: the old spring must not override the new path")
        apply(zonesScene(lit: [1]), appearing: true)
        apply(zonesScene(lit: [1, 2]))
        apply(zonesScene(lit: []), appearing: true)  // shown again after a hide while the spring was in flight
        XCTAssertNil(v.dim.animation(forKey: "hole.spring"), "appearing: the new path is set, not the stale spring's")
        apply(zonesScene(lit: [1]))
        apply(zonesScene(lit: [1, 2]), reduceMotion: true)
        XCTAssertNil(v.dim.animation(forKey: "hole.spring"), "Reduce Motion crossfade")
    }

    /// §30.10 수정 3차: the hotswap glow eases in at once (0 → 1, ease-out, `HotswapStyle.rise`) and out again;
    /// full brightness is the same; Reduce Motion sets it without animation.
    func testHotswapGlowEasesInAndOut() {
        let v = OverlayHostView(frame: NSRect(x: 0, y: 0, width: 1920, height: 1080))
        let style = OverlayStyle(configuration: .defaults)
        func apply(_ s: OverlayScene, appearing: Bool = false, reduceMotion: Bool = false) {
            v.apply(scene: s, displayID: display.id, displayFrame: display.frame, style: style, appearing: appearing,
                    reduceMotion: reduceMotion, settling: 0.25, scale: 2)
        }
        apply(.observation(displays: [display]), appearing: true)
        XCTAssertEqual(v.glow.opacity, 0)
        XCTAssertNil(v.glow.animation(forKey: "glow"))
        apply(.observation(displays: [display], swap: [1, 2]))
        XCTAssertEqual(v.glow.opacity, Float(style.glowStrength), "full brightness as before (§32: the layer carries the strength)")
        let rise = v.glow.animation(forKey: "glow") as? CABasicAnimation
        XCTAssertEqual(rise?.fromValue as? Float, 0)
        XCTAssertEqual(rise?.toValue as? Float, Float(style.glowStrength))
        XCTAssertEqual(rise?.duration, HotswapStyle.rise)
        func points(_ f: CAMediaTimingFunction?) -> [Float] {
            (1...2).flatMap { i -> [Float] in var v: [Float] = [0, 0]; f?.getControlPoint(at: i, values: &v); return v }
        }
        XCTAssertEqual(points(rise?.timingFunction), points(HotswapStyle.riseTiming), "ease-out")
        apply(.observation(displays: [display], swap: [1, 2]))
        XCTAssertTrue(v.glow.animation(forKey: "glow") as? CABasicAnimation === rise, "the same chord: the rise goes on")
        apply(.observation(displays: [display]))
        XCTAssertEqual(v.glow.opacity, 0)
        XCTAssertEqual((v.glow.animation(forKey: "glow") as? CABasicAnimation)?.duration, style.glowFall)
        apply(.observation(displays: [display], swap: [1, 2]), reduceMotion: true)
        XCTAssertEqual(v.glow.opacity, Float(style.glowStrength))
        XCTAssertNil(v.glow.animation(forKey: "glow"), "Reduce Motion: no fade")
        XCTAssertEqual(PlacementService.hotswapMaxPolls(timeoutMs: 3250), 30, "§32 default = 30 checks as before")
    }
}

