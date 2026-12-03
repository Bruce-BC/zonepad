import Foundation
import ZonepadCore
@testable import ZonepadKit

/// What the screen holds right after one event of a demo scene.
struct DemoSnapshot {
    let at: Millis
    /// nil = the overlay is hidden.
    let overlay: OverlayScene?
    let frames: [Int: Rect]
    let focused: Int
}

/// A scene played through the real `SessionController` (and so the real `InputMachine` and `PlacementService`) on
/// fake displays and windows.
struct DemoRun {
    let scene: DemoScene
    let timeline: [DemoSnapshot]
    let plate: DemoPlate
    let configuration: ZonepadConfiguration
    let beeps: Int
    /// The focused window at the start and after every focus change.
    let focusHistory: [Int]
    var finalFrames: [Int: Rect] { timeline.last?.frames ?? [:] }
    var duration: Millis { scene.duration }

    /// The last snapshot at or before `t`.
    func snapshot(at t: Millis) -> DemoSnapshot? { timeline.last { $0.at <= t } ?? timeline.first }
}

/// The preview / ghost plate (§5.4 · §5.10) as a record of timed moves, drawn later along `SpringTuning.progress` —
/// the curve `PlateController` gives Core Animation. A ghost travel ends (and lets the window jump) once the
/// recorder's clock has passed its settling time.
final class DemoPlate: PlatePort {
    struct Move {
        let at: Millis
        let from: Rect?
        let to: Rect
        let settling: TimeInterval
    }
    enum Event {
        case move(Move)
        case hide(at: Millis, fade: TimeInterval)
    }

    private(set) var events: [Event] = []
    private var pending: (end: Millis, completion: () -> Void)?
    let clock: () -> Millis

    init(clock: @escaping () -> Millis) { self.clock = clock }

    /// Frame and opacity on screen at `t`; nil = not shown.
    func state(at t: Millis) -> (frame: Rect, opacity: Double)? {
        guard let i = events.lastIndex(where: { e in
            switch e { case .move(let m): return m.at <= t; case .hide(let at, _): return at <= t }
        }) else { return nil }
        switch events[i] {
        case .move(let m):
            guard let from = m.from, m.settling > 0 else { return (m.to, 1) }
            let p = SpringTuning.progress(at: Double(t - m.at) / 1000, settling: m.settling)
            return (Self.mix(from, m.to, p), 1)
        case .hide(let at, let fade):
            guard fade > 0, let before = state(at: at - 1) else { return nil }
            let left = 1 - Double(t - at) / 1000 / fade
            return left > 0 ? (before.frame, left) : nil
        }
    }

    static func mix(_ a: Rect, _ b: Rect, _ p: Double) -> Rect {
        Rect(x: a.x + (b.x - a.x) * p, y: a.y + (b.y - a.y) * p,
             width: a.width + (b.width - a.width) * p, height: a.height + (b.height - a.height) * p)
    }

    var plateFrame: Rect? { state(at: clock()).map { $0.opacity >= 1 ? $0.frame : nil } ?? nil }

    func showPlate(_ frame: Rect, appearFrom: Rect?, settling: TimeInterval) {
        let start = plateFrame ?? appearFrom  // as `PlateController`: from where the plate is on screen
        events.append(.move(Move(at: clock(), from: start, to: frame, settling: settling)))
    }

    func travel(from: Rect, to: Rect, settling: TimeInterval, completion: @escaping () -> Void) {
        events.append(.move(Move(at: clock(), from: from, to: to, settling: settling)))
        pending = (clock() + Millis((settling * 1000).rounded()), completion)
    }

    func hidePlate(fade: TimeInterval) {
        pending = nil
        events.append(.hide(at: clock(), fade: fade))
    }

    /// Ends a travel whose spring is over by `t`; returns its end time.
    func finishTravel(by t: Millis) -> Millis? {
        guard let p = pending, p.end <= t else { return nil }
        pending = nil
        p.completion()
        return p.end
    }
}

private struct StillMotion: MotionSettings { var reduceMotion: Bool { false } }

enum DemoRecorder {
    static func run(_ scene: DemoScene, configuration c: ZonepadConfiguration = .defaults) -> DemoRun {
        final class Clock { var now: Millis = 0 }
        let clock = Clock()
        let ax = FakeAccessibility()
        ax.liveFrames = true
        let displays = FakeDisplays()
        displays.list = scene.displays
        let feedback = FakeFeedback()
        let scheduler = ManualScheduler()
        let plate = DemoPlate(clock: { clock.now })
        let service = PlacementService(accessibility: ax, displays: displays, feedback: feedback, mover: ImmediateMover(),
                                       configuration: c)
        service.schedule = { delay, work in scheduler.schedule(delay, work) }
        service.now = { scheduler.now }
        let ghost = GhostWindowAnimator(durationMs: c.animationDurationMs, plate: plate)
        service.mover = AnimationCoordinator(mode: c.animationMode, motion: StillMotion(), immediate: ImmediateMover(),
                                             ghost: ghost, live: ghost)
        var windows: [Int: FakeWindow] = [:]
        for w in scene.windows {
            let fake = FakeWindow(frame: w.frame, pid: Int32(100 + w.id))
            windows[w.id] = fake
            ax.add(id: w.id, app: w.title, fake)
        }
        var focused = scene.focused
        ax.focused = windows[focused]
        let overlay = FakeOverlay()
        let session = SessionController(service: service, overlay: overlay, feedback: feedback, clock: { clock.now },
                                        configuration: c)
        session.plate = plate
        session.motion = StillMotion()

        var timeline: [DemoSnapshot] = []
        var history = [focused]
        func snapshot(_ t: Millis) {
            let shown: OverlayScene?
            if case .show(let s)? = overlay.events.last { shown = s } else { shown = nil }
            timeline.append(DemoSnapshot(at: t, overlay: shown, frames: windows.compactMapValues(\.frame), focused: focused))
        }
        func settleTravel(by t: Millis) {
            if let end = plate.finishTravel(by: t) { scheduler.runAll(); snapshot(end) }
        }
        snapshot(0)
        for event in scene.events {
            settleTravel(by: event.at)
            clock.now = event.at
            let calls = windows.mapValues(\.focusCalls)
            session.handle(event)
            scheduler.runAll()
            // the window `PlacementService` focused becomes the system's focused window
            if let (id, w) = windows.first(where: { $0.value.focusCalls > calls[$0.key] ?? 0 }) {
                focused = id
                ax.focused = w
                history.append(id)
            }
            snapshot(event.at)
        }
        settleTravel(by: scene.duration)
        return DemoRun(scene: scene, timeline: timeline, plate: plate, configuration: c, beeps: feedback.beeps,
                       focusHistory: history)
    }
}
