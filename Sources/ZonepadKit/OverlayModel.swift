import Foundation
import ZonepadCore

/// `overlay_delay_ms` (§5.5): holds the latest scene until the delay elapses; `cancel()` drops it.
final class OverlayDelay {
    /// Runs `work` after `ms`; returns a cancel action.
    typealias After = (_ ms: Int, _ work: @escaping () -> Void) -> () -> Void

    private let after: After
    private var pending: OverlayScene?
    private var cancelPending: (() -> Void)?

    init(after: @escaping After = OverlayDelay.mainQueue) { self.after = after }

    static func mainQueue(_ ms: Int, _ work: @escaping () -> Void) -> () -> Void {
        let item = DispatchWorkItem(block: work)
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(ms), execute: item)
        return { item.cancel() }
    }

    func request(_ scene: OverlayScene, delayMs: Int, showNow: Bool, render: @escaping (OverlayScene) -> Void) {
        if showNow || delayMs <= 0 {
            cancel()
            render(scene)
            return
        }
        pending = scene
        guard cancelPending == nil else { return }
        cancelPending = after(delayMs) { [weak self] in
            guard let self, let s = self.pending else { return }
            self.pending = nil
            self.cancelPending = nil
            render(s)
        }
    }

    func cancel() {
        cancelPending?()
        cancelPending = nil
        pending = nil
    }
}

/// What one display's panel shows, for transition planning. `hole` is display-local (AX, y down):
/// nil = the whole display dimmed, the full display = nothing dimmed.
struct OverlayPanelState: Equatable {
    enum Stage: Equatable { case observation, presets, zones, hints, picker, missionControl, editor, hud }
    var stage: Stage
    var hole: Rect?

    init(stage: Stage, hole: Rect?) { self.stage = stage; self.hole = hole }

    init(scene: OverlayScene, displayID: String, displayFrame: Rect) {
        let full = Rect(x: 0, y: 0, width: displayFrame.width, height: displayFrame.height)
        switch scene {
        case .observation:
            self.init(stage: .observation, hole: nil)
        case .presets(let display, _, _, _):
            self.init(stage: .presets, hole: display.id == displayID ? full : nil)
        case .zones(let display, _, let frames, let lit, _, _, _, _, _, _):
            guard display.id == displayID else { self.init(stage: .zones, hole: nil); return }
            let rects = lit.compactMap { frames[$0] }
            guard !rects.isEmpty else { self.init(stage: .zones, hole: full); return }
            let minX = rects.map(\.minX).min()!, minY = rects.map(\.minY).min()!
            let maxX = rects.map(\.maxX).max()!, maxY = rects.map(\.maxY).max()!
            self.init(stage: .zones, hole: Rect(x: minX - displayFrame.x, y: minY - displayFrame.y,
                                                width: maxX - minX, height: maxY - minY))
        case .hints:
            self.init(stage: .hints, hole: nil)  // every display dimmed whole; the labels mark the windows
        case .windowPicker:
            self.init(stage: .picker, hole: nil)  // §17.3: every display dimmed whole under its cards
        case .missionControl:
            self.init(stage: .missionControl, hole: full)  // §20.2: Mission Control is the picture — nothing dimmed
        case .splitSlots(let display, _), .splitEditor(let display, _, _):
            // §16.17: the edited monitor lit (its cells are the preview), the others dimmed
            self.init(stage: .editor, hole: display.id == displayID ? full : nil)
        case .monitorOrder:
            self.init(stage: .editor, hole: nil)  // §16.18: every monitor dimmed under its numbers, like the numbers
        case .hud:
            self.init(stage: .hud, hole: full)  // §23: a capsule only — nothing dimmed, the windows stay in view
        }
    }
}

/// How one panel moves from its previous state to the next (§5.10 overlay 전환).
struct OverlayTransitionPlan: Equatable {
    enum Hole: Equatable { case set, spring(from: Rect, to: Rect), crossfade }
    enum Labels: Equatable { case none, pop, fade }
    var fadeIn: Bool
    var hole: Hole
    var labels: Labels

    /// `old` nil = the panel is appearing. Reduce Motion → fades only (no spring, no scale).
    static func make(from old: OverlayPanelState?, to new: OverlayPanelState, reduceMotion: Bool) -> Self {
        guard let old else { return Self(fadeIn: true, hole: .set, labels: reduceMotion ? .none : .pop) }
        let hole: Hole
        if old.hole == new.hole {
            hole = .set
        } else if let a = old.hole, let b = new.hole, !reduceMotion {
            hole = .spring(from: a, to: b)
        } else {
            hole = .crossfade
        }
        let labels: Labels = old.stage == new.stage ? .none : (reduceMotion ? .fade : .pop)
        return Self(fadeIn: false, hole: hole, labels: labels)
    }
}
