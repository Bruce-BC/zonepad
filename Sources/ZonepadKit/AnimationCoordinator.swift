import AppKit
import QuartzCore
import ZonepadCore

/// macOS 「동작 줄이기」, read at every use (never cached).
public protocol MotionSettings {
    var reduceMotion: Bool { get }
}

public struct SystemMotionSettings: MotionSettings {
    public init() {}
    public var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
}

/// Draws (ghost) or drives (live) the visual part of one window move. `completion` runs exactly once,
/// at the natural end or inside `finishNow()`; the coordinator then sets the real frame.
public protocol Animator: AnyObject {
    func animate(window: WindowPort, from: Rect, to: Rect, completion: @escaping () -> Void)
    func finishNow()
}

/// `WindowMover` that picks `none` / `ghost` / `live` (§5.10). Main thread only.
/// - The real window frame is set exactly once per placement through `immediate` (size rule included),
///   at the animation's end or when settled early.
/// - `settleAll()` ends a running animation at its final state at once (a new prefix never waits).
/// - Reduce Motion is read at each move → immediate.
/// - `ghost` starts from `visualFrom` (the preview plate) when given; a plate already within half a pixel of
///   the target means nothing is left to travel → immediate. `live` always slides the window from its own frame.
public final class AnimationCoordinator: WindowMover {
    public let mode: AnimationMode
    private let motion: MotionSettings
    private let immediate: WindowMover
    private let ghost: Animator
    private let live: Animator
    /// §16.22 해석 B: drives the refused window's push and return (two legs); nil = no bounce.
    private let bouncer: Animator?
    /// §17.8 (2026-12-03): builds one more animator of a mode for a group's second, third … window (one animator
    /// drives one window); nil = those windows move at once.
    private let makeAnimator: ((AnimationMode) -> Animator)?
    /// Animators built for groups, reused by the next group (index = the window's place in the group − 1).
    private var extras: [Animator] = []
    /// Moves in flight: one outside a group, one per moving window after a group started.
    private var runs: [Run] = []
    /// §17.8: moves collected between `beginGroup` and `endGroup`; nil = no group open.
    private var pending: [Pending]?
    private var bouncing: Bounce?

    private struct Pending {
        let window: WindowPort
        let start: Rect, visual: Rect, target: Rect, from: Rect
    }

    private final class Run {
        let animator: Animator
        let window: WindowPort
        var finish: (() -> Void)?
        init(animator: Animator, window: WindowPort, finish: @escaping () -> Void) {
            self.animator = animator; self.window = window; self.finish = finish
        }
    }

    private final class Bounce {
        let window: WindowPort
        let home: Rect
        /// `settleAll` asked for the end: the push leg does not start the return leg.
        var settling = false
        var done = false
        init(window: WindowPort, home: Rect) { self.window = window; self.home = home }
    }

    public init(mode: AnimationMode, motion: MotionSettings, immediate: WindowMover, ghost: Animator, live: Animator,
                bounce: Animator? = nil, makeAnimator: ((AnimationMode) -> Animator)? = nil) {
        self.mode = mode; self.motion = motion; self.immediate = immediate; self.ghost = ghost; self.live = live
        self.bouncer = bounce
        self.makeAnimator = makeAnimator
    }

    /// §17.8 (2026-12-03): moves until `endGroup` start together there. Every running animation settles first.
    public func beginGroup() {
        settleAll()
        pending = []
    }

    /// Starts every move collected since `beginGroup` in this same main-thread turn, each window with its own
    /// animator (the first with the mode's own, the others with built ones).
    public func endGroup() {
        guard let group = pending else { return }
        pending = nil
        let primary: Animator? = switch mode {
        case .none: nil
        case .ghost: ghost
        case .live: live
        }
        for (i, p) in group.enumerated() {
            guard let animator = i == 0 ? primary : extra(i - 1) else {
                immediate.move(p.window, to: p.target, from: p.from)
                continue
            }
            start(animator, window: p.window, from: p.start, visual: p.visual, target: p.target, realFrom: p.from)
        }
    }

    private func extra(_ index: Int) -> Animator? {
        guard let makeAnimator else { return nil }
        while extras.count <= index { extras.append(makeAnimator(mode)) }
        return extras[index]
    }

    public func move(_ window: WindowPort, to target: Rect, from: Rect?, visualFrom: Rect?) {
        // DIRECTIVES §7 ②: in a group only this window's own earlier work ends; the group's other windows move on
        if pending == nil { settleAll() } else { settle(window) }
        let animator: Animator?
        switch mode {
        case .none: animator = nil
        case .ghost: animator = ghost
        case .live: animator = live
        }
        guard let animator, let from, !motion.reduceMotion else {
            immediate.move(window, to: target, from: from)
            return
        }
        // a window that cannot be resized only travels; its size stays
        let visual = window.isResizable ? target : Rect(x: target.x, y: target.y, width: from.width, height: from.height)
        let start = (mode == .ghost ? visualFrom : nil) ?? from
        guard !Self.nearlyEqual(visual, start) else { immediate.move(window, to: target, from: from); return }
        if pending != nil {
            pending?.append(Pending(window: window, start: start, visual: visual, target: target, from: from))
            return
        }
        self.start(animator, window: window, from: start, visual: visual, target: target, realFrom: from)
    }

    private func start(_ animator: Animator, window: WindowPort, from start: Rect, visual: Rect, target: Rect, realFrom: Rect) {
        let immediate = self.immediate
        let run = Run(animator: animator, window: window) { immediate.move(window, to: target, from: realFrom) }
        runs.append(run)
        animator.animate(window: window, from: start, to: visual) { [weak self, weak run] in
            guard let run else { return }
            self?.complete(run)
        }
    }

    public var isMoving: Bool { !runs.isEmpty || !(pending ?? []).isEmpty || bouncing != nil }

    public func settleAll() {
        settleBounce()
        // a group still collecting: its moves land at once (nothing animates any more)
        if let group = pending {
            pending = []
            for p in group { immediate.move(p.window, to: p.target, from: p.from) }
        }
        for run in runs {
            run.animator.finishNow()
            complete(run)  // guarantees the final frame even if the animator did not call back
        }
    }

    /// §16.22 해석 B: `home` → `pushed` → `home` with the bounce animator; the window ends exactly at `home`'s origin.
    /// Skipped with `mode = none` or Reduce Motion (the beep alone says it).
    public func bounce(_ window: WindowPort, from home: Rect, to pushed: Rect) {
        settleAll()
        guard mode != .none, let bouncer, !motion.reduceMotion else { return }
        let b = Bounce(window: window, home: home)
        bouncing = b
        bouncer.animate(window: window, from: home, to: pushed) { [weak self, weak b] in
            guard let self, let b, !b.done else { return }
            if b.settling { self.endBounce(b); return }
            bouncer.animate(window: window, from: pushed, to: home) { [weak self, weak b] in
                guard let b else { return }
                self?.endBounce(b)
            }
        }
    }

    /// Settles only an animation (move or bounce) of `window`; another window's keeps running.
    public func settle(_ window: WindowPort) {
        if let b = bouncing, b.window.isSameWindow(as: window) { settleBounce() }
        if let group = pending, let i = group.firstIndex(where: { $0.window.isSameWindow(as: window) }) {
            let p = group[i]
            pending?.remove(at: i)
            immediate.move(p.window, to: p.target, from: p.from)
        }
        for run in runs where run.window.isSameWindow(as: window) {
            run.animator.finishNow()
            complete(run)
        }
    }

    private func settleBounce() {
        guard let b = bouncing else { return }
        b.settling = true
        bouncer?.finishNow()
        endBounce(b)  // home even if the animator did not call back
    }

    private func endBounce(_ b: Bounce) {
        guard !b.done else { return }
        b.done = true
        if bouncing === b { bouncing = nil }
        b.window.setOrigin(x: b.home.x, y: b.home.y)
    }

    /// Within half a pixel on every edge (an on-screen plate frame goes through AX ↔ Cocoa conversions).
    static func nearlyEqual(_ a: Rect, _ b: Rect) -> Bool {
        abs(a.x - b.x) < 0.5 && abs(a.y - b.y) < 0.5 && abs(a.width - b.width) < 0.5 && abs(a.height - b.height) < 0.5
    }

    private func complete(_ run: Run) {
        runs.removeAll { $0 === run }
        guard let finish = run.finish else { return }
        run.finish = nil
        finish()
    }
}

/// Critically damped spring parameters (§5.10: no visible bounce).
enum SpringTuning {
    /// ωt at which a critically damped spring's remaining distance `(1 + ωt)·e^(−ωt)` is 0.1 %.
    static let settledOmegaT = 9.233413476451586

    /// A `CASpringAnimation` with damping ratio 1 (mass 1) that is within 0.1 % of its target after
    /// `settling` seconds; `duration` = `settling`. (CA's own `settlingDuration` is rounded up to 0.1 s
    /// steps, so it is not used to tune.)
    static func critical(keyPath: String, settling: TimeInterval) -> CASpringAnimation {
        let a = CASpringAnimation(keyPath: keyPath)
        let t = max(settling, 0.01)
        let omega = settledOmegaT / t
        a.mass = 1
        a.stiffness = omega * omega
        a.damping = 2 * omega
        a.initialVelocity = 0
        a.duration = t
        return a
    }

    /// Where the spring `critical(settling:)` builds is at `time` seconds, 0 → 1, read from that animation's own
    /// stiffness and damping (critically damped, released at rest: `1 − (1 + ωt)·e^(−ωt)`); 1 from its `duration`
    /// on, where Core Animation hands over to the model value. For pictures that follow the plate's curve without
    /// Core Animation — the README demo frames (spec §28.1).
    static func progress(at time: TimeInterval, settling: TimeInterval) -> Double {
        let a = critical(keyPath: "position", settling: settling)
        guard time < a.duration else { return 1 }
        let omega = Double((a.stiffness / a.mass).squareRoot())  // damping = 2ω·mass: no overshoot
        let t = max(time, 0)
        return 1 - (1 + omega * t) * exp(-omega * t)
    }
}
