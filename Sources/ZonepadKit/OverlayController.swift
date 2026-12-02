import AppKit
import QuartzCore
import ZonepadCore

/// One borderless, non-activating, click-through panel per screen, on all Spaces (§5.5).
/// Lock-on: black dim at `overlay.dim` with an even-odd hole for the lit area; labels white at
/// `label_white` with a 1 px dark shadow; rejected cells get a red border.
/// Transitions (§5.10): the dim fades in over 60 ms (§16.2) and out over 150 ms, the lit hole springs whole display → zones,
/// labels grow 0.9 → 1.0 on a stage change; Reduce Motion → fades only. Nothing here blocks input, and
/// `hide()` makes the dim transparent at once (model value) before the panels are ordered out.
public final class OverlayController: OverlayPort {
    static let fade: TimeInterval = 0.15
    /// §16.2: the overlay appears faster than it leaves or changes stage (150 ms → 60 ms).
    static let appearFade: TimeInterval = 0.06

    public var configuration: ZonepadConfiguration
    public var motion: MotionSettings = SystemMotionSettings()
    private var panels: [String: OverlayPanel] = [:]
    private var screensDirty = true
    private var visible = false
    private let delay = OverlayDelay()
    private var hideWork: DispatchWorkItem?

    public init(configuration: ZonepadConfiguration) { self.configuration = configuration }

    public var isPresented: Bool { visible }

    /// Call on `didChangeScreenParametersNotification`; panels are rebuilt at the next show (or `prepare()`).
    public func screensChanged() { screensDirty = true }

    /// §16.2: builds one panel per screen without showing it, so the first prefix only draws. Call at launch and
    /// after `screensChanged()`; while the overlay is on screen it waits for the next show instead.
    public func prepare() {
        guard !visible else { return }
        _ = syncPanels()
    }

    /// Screens with their panels, rebuilt when the screen set changed.
    private func syncPanels() -> [(screen: NSScreen, id: String, panel: OverlayPanel)] {
        let screens = NSScreen.screens
        let ids = screens.map(SystemDisplays.identifier(of:))
        if screensDirty || Set(ids) != Set(panels.keys) {
            for p in panels.values { p.orderOut(nil) }
            panels = [:]
            screensDirty = false
        }
        return zip(screens, ids).map { screen, id in
            let panel = panels[id] ?? OverlayPanel(frame: screen.frame)
            panels[id] = panel
            return (screen, id, panel)
        }
    }

    public func show(_ scene: OverlayScene) {
        delay.request(scene, delayMs: configuration.overlayDelayMs, showNow: visible) { [weak self] in self?.render($0) }
    }

    /// §16.2: draws the shown panels' labels and commits the Core Animation transaction at once. No-op while
    /// hidden or still held back by `overlay_delay_ms`.
    public func flush() {
        guard visible else { return }
        for p in panels.values where p.isVisible { p.host.displayNow() }
        CATransaction.flush()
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
        guard let primary = NSScreen.screens.first else { return }
        let all = syncPanels()
        let style = OverlayStyle(configuration: configuration)
        let reduceMotion = motion.reduceMotion
        let settling = Double(configuration.animationDurationMs) / 1000
        let h = Double(primary.frame.height)
        for (screen, id, panel) in all {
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
    let dim = CAShapeLayer()  // internal for tests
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
        // §16.14 lock-on: with a monitor cursor its display is lighter and the others darker
        let fill = NSColor(white: 0, alpha: MonitorCursorStyle.dim(
            base: style.dim, cursor: MonitorCursorStyle.cursorFlag(scene: scene, displayID: displayID))).cgColor
        let fillFrom = dim.presentation()?.fillColor ?? dim.fillColor
        state = next
        painter.update(scene: scene, displayID: displayID, displayFrame: displayFrame, style: style)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.frame = CGRect(origin: .zero, size: size)
        root.opacity = 1
        dim.frame = root.bounds
        dim.contentsScale = scale
        dim.fillColor = fill
        content.bounds = root.bounds
        content.position = CGPoint(x: size.width / 2, y: size.height / 2)
        content.contentsScale = scale
        // an in-flight spring would keep drawing its own end path over the new one; it may stay only when
        // the hole is unchanged on a visible panel (it is already heading there), and a new spring replaces it
        if plan.fadeIn || plan.hole == .crossfade || settling <= 0 { dim.removeAnimation(forKey: "hole.spring") }
        if plan.hole == .crossfade { dim.add(Self.crossfade(), forKey: "hole.fade") }
        if plan.labels == .fade { content.add(Self.crossfade(), forKey: "labels.fade") }
        dim.path = toPath
        content.setNeedsDisplay()
        CATransaction.commit()

        if plan.fadeIn {
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = fadeFrom
            a.toValue = 1
            a.duration = OverlayController.appearFade
            root.add(a, forKey: "fade")
        }
        if !plan.fadeIn, !reduceMotion, let fillFrom, fillFrom != fill {
            let a = CABasicAnimation(keyPath: "fillColor")
            a.fromValue = fillFrom
            a.toValue = fill
            a.duration = OverlayController.fade
            dim.add(a, forKey: "dim.fill")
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
            o.duration = plan.fadeIn ? OverlayController.appearFade : OverlayController.fade
            content.add(o, forKey: "labels.opacity")
        }
    }

    /// Draws the label layer now instead of at the next display pass.
    func displayNow() { content.displayIfNeeded() }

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
