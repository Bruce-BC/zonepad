import AppKit
import QuartzCore
import SwiftUI
import ZonepadCore

/// Frame clock for `live`: calls `tick(frameBudget)` once per display refresh on main until `stop()`.
public protocol FrameSource: AnyObject {
    /// Returns false when no display can drive frames (the animator then ends at once).
    func start(near target: Rect, tick: @escaping (TimeInterval) -> Void) -> Bool
    func stop()
}

/// `NSScreen.displayLink(target:selector:)` (macOS 14) on the screen holding the target's centre.
public final class DisplayLinkFrameSource: NSObject, FrameSource {
    private var link: CADisplayLink?
    private var tick: ((TimeInterval) -> Void)?

    public func start(near target: Rect, tick: @escaping (TimeInterval) -> Void) -> Bool {
        stop()
        let screens = NSScreen.screens
        guard let primary = screens.first else { return false }
        let c = Coordinates.cocoaRect(fromAX: target, primaryHeight: Double(primary.frame.height))
        let screen = screens.first { $0.frame.contains(CGPoint(x: c.midX, y: c.midY)) } ?? primary
        self.tick = tick
        let link = screen.displayLink(target: self, selector: #selector(frame(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
        return true
    }

    public func stop() {
        link?.invalidate()  // releases the link's strong reference to self
        link = nil
        tick = nil
    }

    @objc private func frame(_ link: CADisplayLink) {
        let budget = link.targetTimestamp - link.timestamp
        tick?(budget > 0 ? budget : 1.0 / 60)
    }
}

/// `live` mode (§5.10): moves the real window a little every display frame along SwiftUI's
/// `Spring(duration:bounce: 0)`. A frame whose AX update takes more than 1.5 × the frame budget twice
/// in a row ends the animation at once (the coordinator then sets the target). Main thread only.
public final class LiveWindowAnimator: Animator {
    private let spring: Spring
    private let clock: () -> TimeInterval
    private let frames: FrameSource
    private let after: (TimeInterval, @escaping () -> Void) -> Void
    private var run: Run?
    private var token = 0

    private struct Run {
        let window: WindowPort
        let from: Rect, to: Rect
        let resizable: Bool
        let start: TimeInterval
        let token: Int
        let completion: () -> Void
        var slowFrames = 0
    }

    public init(durationMs: Int, clock: @escaping () -> TimeInterval = { CACurrentMediaTime() },
                frames: FrameSource = DisplayLinkFrameSource(),
                after: @escaping (TimeInterval, @escaping () -> Void) -> Void = LiveWindowAnimator.mainAfter) {
        self.spring = Spring(duration: max(Double(durationMs), 1) / 1000, bounce: 0)
        self.clock = clock
        self.frames = frames
        self.after = after
    }

    public static func mainAfter(_ delay: TimeInterval, _ work: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    public func animate(window: WindowPort, from: Rect, to: Rect, completion: @escaping () -> Void) {
        finishNow()
        token += 1
        let current = token
        run = Run(window: window, from: from, to: to, resizable: window.isResizable, start: clock(), token: current,
                  completion: completion)
        let started = frames.start(near: to) { [weak self] budget in self?.step(budget: budget) }
        if !started { finishNow(); return }
        // safety net (as in ghost): the target is set even if the display link stops delivering frames
        after(spring.settlingDuration + 0.5) { [weak self] in
            guard let self, self.run?.token == current else { return }
            self.finishNow()
        }
    }

    public func finishNow() {
        guard let r = run else { return }
        run = nil
        frames.stop()
        r.completion()
    }

    private func step(budget: TimeInterval) {
        guard var r = run else { return }
        let t = clock() - r.start
        if t >= spring.settlingDuration { finishNow(); return }
        let p = spring.value(target: 1.0, initialVelocity: 0.0, time: t)
        let f = Rect(x: r.from.x + (r.to.x - r.from.x) * p, y: r.from.y + (r.to.y - r.from.y) * p,
                     width: r.from.width + (r.to.width - r.from.width) * p,
                     height: r.from.height + (r.to.height - r.from.height) * p)
        let before = clock()
        if r.resizable { r.window.setFrame(f) } else { r.window.setOrigin(x: f.x, y: f.y) }
        if clock() - before > 1.5 * budget {
            r.slowFrames += 1
            if r.slowFrames >= 2 { finishNow(); return }  // §5.10: jump to the final position
        } else {
            r.slowFrames = 0
        }
        run = r
    }
}
