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
public final class AnimationCoordinator: WindowMover {
    public let mode: AnimationMode
    private let motion: MotionSettings
    private let immediate: WindowMover
    private let ghost: Animator
    private let live: Animator
    private var running: Run?

    private final class Run {
        let animator: Animator
        var finish: (() -> Void)?
        init(animator: Animator, finish: @escaping () -> Void) { self.animator = animator; self.finish = finish }
    }

    public init(mode: AnimationMode, motion: MotionSettings, immediate: WindowMover, ghost: Animator, live: Animator) {
        self.mode = mode; self.motion = motion; self.immediate = immediate; self.ghost = ghost; self.live = live
    }

    public func move(_ window: WindowPort, to target: Rect, from: Rect?) {
        settleAll()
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
        guard visual != from else { immediate.move(window, to: target, from: from); return }
        let immediate = self.immediate
        let run = Run(animator: animator) { immediate.move(window, to: target, from: from) }
        running = run
        animator.animate(window: window, from: from, to: visual) { [weak self, weak run] in
            guard let run else { return }
            self?.complete(run)
        }
    }

    public func settleAll() {
        guard let run = running else { return }
        run.animator.finishNow()
        complete(run)  // guarantees the final frame even if the animator did not call back
    }

    private func complete(_ run: Run) {
        if running === run { running = nil }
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
}
