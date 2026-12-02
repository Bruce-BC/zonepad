import AppKit
import QuartzCore
import ZonepadCore

/// One borderless, non-activating, click-through panel per screen, on all Spaces (§5.5).
/// Lock-on: black dim at `overlay.dim` with an even-odd hole for the lit area; labels white at
/// `label_white` with a 1 px dark shadow; rejected cells get a red border.
/// Transitions (§5.10): the dim fades in/out over 150 ms, the lit hole springs whole display → zones,
/// labels grow 0.9 → 1.0 on a stage change; Reduce Motion → fades only. Nothing here blocks input, and
/// `hide()` makes the dim transparent at once (model value) before the panels are ordered out.
public final class OverlayController: OverlayPort {
    static let fade: TimeInterval = 0.15

    public var configuration: ZonepadConfiguration
    public var motion: MotionSettings = SystemMotionSettings()
    private var panels: [String: OverlayPanel] = [:]
    private var screensDirty = true
    private var visible = false
    private let delay = OverlayDelay()
    private var hideWork: DispatchWorkItem?

    public init(configuration: ZonepadConfiguration) { self.configuration = configuration }

    /// Call on `didChangeScreenParametersNotification`; panels are rebuilt at the next show.
    public func screensChanged() { screensDirty = true }

    public func show(_ scene: OverlayScene) {
        delay.request(scene, delayMs: configuration.overlayDelayMs, showNow: visible) { [weak self] in self?.render($0) }
    }

    public func hide() {
        delay.cancel()  // a session that ends inside `overlay_delay_ms` never shows the overlay
        guard visible else { return }
        visible = false
        for p in panels.values { p.host.fadeOut(duration: Self.fade) }
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.visible else { return }
            for p in self.panels.values { p.orderOut(nil) }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.fade, execute: work)
    }

    private func render(_ scene: OverlayScene) {
        hideWork?.cancel()
        hideWork = nil
        let screens = NSScreen.screens
        guard let primary = screens.first else { return }
        let ids = screens.map(SystemDisplays.identifier(of:))
        if screensDirty || Set(ids) != Set(panels.keys) {
            for p in panels.values { p.orderOut(nil) }
            panels = [:]
            screensDirty = false
        }
        let style = OverlayStyle(configuration: configuration)
        let reduceMotion = motion.reduceMotion
        let settling = Double(configuration.animationDurationMs) / 1000
        let h = Double(primary.frame.height)
        for (screen, id) in zip(screens, ids) {
            let panel = panels[id] ?? OverlayPanel(frame: screen.frame)
            panels[id] = panel
            panel.setFrame(screen.frame, display: false)
            panel.host.apply(scene: scene, displayID: id,
                             displayFrame: Coordinates.axRect(fromCocoa: screen.frame, primaryHeight: h), style: style,
                             appearing: !visible || !panel.isVisible, reduceMotion: reduceMotion,
                             settling: settling, scale: screen.backingScaleFactor)
            panel.orderFrontRegardless()
        }
        visible = true
    }
}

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
    enum Stage: Equatable { case observation, presets, zones }
    var stage: Stage
    var hole: Rect?

    init(stage: Stage, hole: Rect?) { self.stage = stage; self.hole = hole }

    init(scene: OverlayScene, displayID: String, displayFrame: Rect) {
        let full = Rect(x: 0, y: 0, width: displayFrame.width, height: displayFrame.height)
        switch scene {
        case .observation:
            self.init(stage: .observation, hole: nil)
        case .presets(let display, _):
            self.init(stage: .presets, hole: display.id == displayID ? full : nil)
        case .zones(let display, _, let frames, let lit, _, _):
            guard display.id == displayID else { self.init(stage: .zones, hole: nil); return }
            let rects = lit.compactMap { frames[$0] }
            guard !rects.isEmpty else { self.init(stage: .zones, hole: full); return }
            let minX = rects.map(\.minX).min()!, minY = rects.map(\.minY).min()!
            let maxX = rects.map(\.maxX).max()!, maxY = rects.map(\.maxY).max()!
            self.init(stage: .zones, hole: Rect(x: minX - displayFrame.x, y: minY - displayFrame.y,
                                                width: maxX - minX, height: maxY - minY))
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

struct OverlayStyle {
    var dim: Double
    var labelWhite: Double
    var borderScale: Double
    var cardAlpha: Double

    init(configuration c: ZonepadConfiguration) {
        let ws = NSWorkspace.shared
        let strong = ws.accessibilityDisplayShouldReduceTransparency || ws.accessibilityDisplayShouldIncreaseContrast
        dim = strong ? min(0.85, c.overlayDim * 2) : c.overlayDim
        labelWhite = c.labelWhite
        borderScale = strong ? 2 : 1
        cardAlpha = strong ? 0.85 : 0.55
    }
}

final class OverlayPanel: NSPanel {
    let host: OverlayHostView

    init(frame: NSRect) {
        host = OverlayHostView(frame: NSRect(origin: .zero, size: frame.size))
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        contentView = host
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Layer-hosting view: `dim` (even-odd shape, the lock-on hole) under `content` (labels, borders, card).
final class OverlayHostView: NSView {
    private let root = CALayer()
    private let dim = CAShapeLayer()
    private let content = CALayer()
    private let painter = OverlayPainter()
    private var state: OverlayPanelState?

    override init(frame: NSRect) {
        super.init(frame: frame)
        layer = root
        wantsLayer = true
        dim.fillRule = .evenOdd
        content.delegate = painter
        content.needsDisplayOnBoundsChange = true
        root.addSublayer(dim)
        root.addSublayer(content)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func apply(scene: OverlayScene, displayID: String, displayFrame: Rect, style: OverlayStyle,
               appearing: Bool, reduceMotion: Bool, settling: TimeInterval, scale: CGFloat) {
        let next = OverlayPanelState(scene: scene, displayID: displayID, displayFrame: displayFrame)
        let plan = OverlayTransitionPlan.make(from: appearing ? nil : state, to: next, reduceMotion: reduceMotion)
        let size = CGSize(width: displayFrame.width, height: displayFrame.height)
        let fromPath = dim.presentation()?.path ?? dim.path  // in-flight value → interrupted springs stay smooth
        let toPath = Self.dimPath(size: size, hole: next.hole)
        let fadeFrom: Float = root.opacity < 1 ? (root.presentation()?.opacity ?? 0) : 0
        state = next
        painter.update(scene: scene, displayID: displayID, displayFrame: displayFrame, style: style)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.frame = CGRect(origin: .zero, size: size)
        root.opacity = 1
        dim.frame = root.bounds
        dim.contentsScale = scale
        dim.fillColor = NSColor(white: 0, alpha: style.dim).cgColor
        content.bounds = root.bounds
        content.position = CGPoint(x: size.width / 2, y: size.height / 2)
        content.contentsScale = scale
        if plan.hole == .crossfade { dim.add(Self.crossfade(), forKey: "hole.fade") }
        if plan.labels == .fade { content.add(Self.crossfade(), forKey: "labels.fade") }
        dim.path = toPath
        content.setNeedsDisplay()
        CATransaction.commit()

        if plan.fadeIn {
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = fadeFrom
            a.toValue = 1
            a.duration = OverlayController.fade
            root.add(a, forKey: "fade")
        }
        if case .spring = plan.hole, let fromPath, settling > 0 {
            let a = SpringTuning.critical(keyPath: "path", settling: settling)
            a.fromValue = fromPath
            a.toValue = toPath
            dim.add(a, forKey: "hole.spring")
        }
        if plan.labels == .pop, settling > 0 {
            let s = SpringTuning.critical(keyPath: "transform.scale", settling: settling)
            s.fromValue = 0.9
            s.toValue = 1.0
            content.add(s, forKey: "labels.pop")
            let o = CABasicAnimation(keyPath: "opacity")
            o.fromValue = 0
            o.toValue = 1
            o.duration = OverlayController.fade
            content.add(o, forKey: "labels.opacity")
        }
    }

    /// The model opacity drops to 0 at once, so the screen is never left dark even if the animation is lost.
    func fadeOut(duration: TimeInterval) {
        let from = root.presentation()?.opacity ?? root.opacity
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.opacity = 0
        CATransaction.commit()
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = from
        a.toValue = 0
        a.duration = duration
        root.add(a, forKey: "fade")
        state = nil
    }

    private static func crossfade() -> CATransition {
        let t = CATransition()
        t.type = .fade
        t.duration = OverlayController.fade
        return t
    }

    /// Whole display minus the hole (layer coordinates, y up); same element count with or without a
    /// hole size change, so `path` interpolates.
    static func dimPath(size: CGSize, hole: Rect?) -> CGPath {
        let p = CGMutablePath()
        p.addRect(CGRect(origin: .zero, size: size))
        if let h = hole {
            p.addRect(CGRect(x: h.x, y: Double(size.height) - h.maxY, width: h.width, height: h.height))
        }
        return p
    }
}

/// Draws labels, zone borders and the preset card into the content layer (flipped, display-local).
final class OverlayPainter: NSObject, CALayerDelegate {
    private var scene: OverlayScene?
    private var displayID = ""
    private var displayFrame = Rect(x: 0, y: 0, width: 0, height: 0)
    private var style = OverlayStyle(configuration: .defaults)
    private var bounds = CGRect.zero

    func update(scene: OverlayScene, displayID: String, displayFrame: Rect, style: OverlayStyle) {
        self.scene = scene; self.displayID = displayID; self.displayFrame = displayFrame; self.style = style
    }

    func action(for layer: CALayer, forKey event: String) -> CAAction? { NSNull() }

    func draw(_ layer: CALayer, in ctx: CGContext) {
        bounds = layer.bounds
        ctx.saveGState()
        ctx.translateBy(x: 0, y: bounds.height)
        ctx.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        drawScene()
        NSGraphicsContext.restoreGraphicsState()
        ctx.restoreGState()
    }

    /// AX global → display-local (y down, origin at the display's top-left).
    private func local(_ r: Rect) -> CGRect {
        CGRect(x: r.x - displayFrame.x, y: r.y - displayFrame.y, width: r.width, height: r.height)
    }

    private func drawScene() {
        guard let scene else { return }
        switch scene {
        case .observation(let displays):
            if let i = displays.firstIndex(where: { $0.id == displayID }) {
                label("\(i + 1)", in: bounds, size: min(bounds.width, bounds.height) * 0.25)
            }
        case .presets(let display, let presets):
            guard display.id == displayID else { return }
            drawPresetCard(presets)
        case .zones(let display, let grid, let frames, _, let pending, let rejected):
            guard display.id == displayID else { return }
            for zone in grid.zones {
                guard let f = frames[zone] else { continue }
                let r = local(f)
                if rejected.contains(zone) {
                    stroke(r, color: .systemRed, width: 3 * style.borderScale)
                } else if pending.contains(zone) {
                    stroke(r, color: NSColor(white: style.labelWhite, alpha: 0.9), width: 2 * style.borderScale, dashed: true)
                } else {
                    stroke(r, color: NSColor(white: style.labelWhite, alpha: 0.6), width: style.borderScale)
                }
                label("\(zone)", in: r, size: (min(r.width, r.height) * 0.3).clamped(to: 18...160))
            }
        }
    }

    private func stroke(_ r: CGRect, color: NSColor, width: Double, dashed: Bool = false) {
        let path = NSBezierPath(rect: r.insetBy(dx: width / 2, dy: width / 2))
        path.lineWidth = width
        if dashed { path.setLineDash([8, 6], count: 2, phase: 0) }
        color.setStroke()
        path.stroke()
    }

    private func label(_ text: String, in r: CGRect, size: Double, alpha: Double = 1) {
        let shadow = NSShadow()
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.shadowBlurRadius = 1
        shadow.shadowColor = NSColor(white: 0, alpha: 0.75)
        let attributed = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: .semibold),
            .foregroundColor: NSColor(white: style.labelWhite, alpha: alpha),
            .shadow: shadow,
        ])
        let s = attributed.size()
        attributed.draw(at: CGPoint(x: r.midX - s.width / 2, y: r.midY - s.height / 2))
    }

    /// 3×3 miniature of the presets in key order `1 2 3 / q w e / a s d`, centred on the display.
    private func drawPresetCard(_ presets: [PresetKey: PresetGrid]) {
        let side = min(bounds.width, bounds.height) * 0.45
        let card = CGRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side)
        NSColor(white: 0, alpha: style.cardAlpha).setFill()
        NSBezierPath(roundedRect: card, xRadius: 18, yRadius: 18).fill()
        let pad = side * 0.04, tile = (side - pad * 4) / 3
        for (i, key) in PresetKey.allCases.enumerated() {
            let t = CGRect(x: card.minX + pad + Double(i % 3) * (tile + pad),
                           y: card.minY + pad + Double(i / 3) * (tile + pad), width: tile, height: tile)
            let mini = t.insetBy(dx: tile * 0.08, dy: tile * 0.14)
            if let grid = presets[key] {
                let usable = Rect(x: mini.minX, y: mini.minY, width: mini.width, height: mini.height)
                for zone in grid.zones {
                    guard let cells = grid.cells(of: zone) else { continue }
                    let f = LayoutEngine.frame(for: cells, in: grid, usable: usable, gap: 2)
                    stroke(CGRect(x: f.x, y: f.y, width: f.width, height: f.height),
                           color: NSColor(white: style.labelWhite, alpha: 0.45), width: style.borderScale)
                }
                label(key.rawValue, in: t, size: tile * 0.32)
            } else {
                label(key.rawValue, in: t, size: tile * 0.32, alpha: 0.3)
            }
        }
    }
}

private extension Double {
    func clamped(to r: ClosedRange<Double>) -> Double { Swift.min(Swift.max(self, r.lowerBound), r.upperBound) }
}
