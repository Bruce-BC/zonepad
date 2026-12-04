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
        // the fade starts now, not at the end of this run-loop turn: the picker may wait on main for Mission
        // Control right after (§20.2), and the labels must not stay drawn over it meanwhile
        CATransaction.flush()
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
        // §17.3: picker cards spring from their windows unless animation is `none` or Reduce Motion is on
        let cardSettling = configuration.animationMode == .none || reduceMotion ? 0 : settling
        let h = Double(primary.frame.height)
        for (screen, id, panel) in all {
            panel.setFrame(screen.frame, display: false)
            panel.host.apply(scene: scene, displayID: id,
                             displayFrame: Coordinates.axRect(fromCocoa: screen.frame, primaryHeight: h), style: style,
                             appearing: !visible || !panel.isVisible, reduceMotion: reduceMotion,
                             settling: settling, cardSettling: cardSettling, scale: screen.backingScaleFactor)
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

/// Layer-hosting view: `dim` (even-odd shape, the lock-on hole) under `content` (labels, borders, card), and the
/// window picker's card layers (§17.3) on top.
final class OverlayHostView: NSView {
    private let root = CALayer()
    let dim = CAShapeLayer()  // internal for tests
    /// §30.10: the hotswap glow (under the labels), faded in and out on its own.
    let glow = CALayer()  // internal for tests
    private let glowPainter = HotswapGlowPainter()
    private let content = CALayer()
    private let cards = CALayer()
    /// Picker card layers by window id (internal for the offscreen render).
    private(set) var cardLayers: [Int: PickerCardLayer] = [:]
    private let painter = OverlayPainter()
    private var state: OverlayPanelState?

    override init(frame: NSRect) {
        super.init(frame: frame)
        layer = root
        wantsLayer = true
        dim.fillRule = .evenOdd
        content.delegate = painter
        content.needsDisplayOnBoundsChange = true
        glow.delegate = glowPainter
        glow.needsDisplayOnBoundsChange = true
        glow.opacity = 0
        root.addSublayer(dim)
        root.addSublayer(glow)
        root.addSublayer(content)
        root.addSublayer(cards)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func apply(scene: OverlayScene, displayID: String, displayFrame: Rect, style: OverlayStyle,
               appearing: Bool, reduceMotion: Bool, settling: TimeInterval, cardSettling: TimeInterval = 0, scale: CGFloat) {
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
        let lit = HotswapStyle.glows(scene, displayID: displayID)
        let wasLit = !appearing && glow.opacity > 0
        let glowFrom = glow.presentation()?.opacity ?? glow.opacity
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
        if glow.frame != root.bounds || glow.contentsScale != scale || glowPainter.scale != style.borderScale {
            glow.frame = root.bounds
            glow.contentsScale = scale
            glowPainter.scale = style.borderScale
            glow.setNeedsDisplay()
        }
        glow.opacity = lit ? Float(style.glowStrength) : 0
        cards.frame = root.bounds
        // Task 5 review: a panel that appears again starts without old cards, so they spring from their windows
        if appearing { removeAllCards() }
        let changes = syncCards(scene: scene, displayFrame: displayFrame, style: style, scale: scale)
        CATransaction.commit()
        if cardSettling > 0 {
            for (layer, from) in changes.appeared { Self.springCard(layer, from: from, settling: cardSettling) }
            for (layer, from) in changes.moved { Self.springCard(layer, from: from, settling: cardSettling) }
            for (layer, from) in changes.faded { Self.fadeCard(layer, from: from, duration: cardSettling) }
        }

        if lit != wasLit || (appearing && lit) {
            glow.removeAnimation(forKey: "glow")
            if !reduceMotion {  // §30.10 수정 3차: at once, but easing in (no step to full brightness)
                let a = CABasicAnimation(keyPath: "opacity")
                a.fromValue = appearing ? 0 : glowFrom
                a.toValue = lit ? Float(style.glowStrength) : 0
                a.duration = lit ? HotswapStyle.rise : style.glowFall
                a.timingFunction = lit ? HotswapStyle.riseTiming : CAMediaTimingFunction(name: .easeIn)
                glow.add(a, forKey: "glow")
            }
        }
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

    /// Draws the label layer (and the picker cards) now instead of at the next display pass.
    func displayNow() {
        content.displayIfNeeded()
        glow.displayIfNeeded()
        for layer in cardLayers.values { layer.displayIfNeeded() }
    }

    private func removeAllCards() {
        for layer in cardLayers.values { layer.removeFromSuperlayer() }
        cardLayers = [:]
    }

    /// Cards this display shows: the picker's (§17.3) or the batch deck's on the zone screen (§17.8: the visible
    /// cards head first, then the departing card), whose centre is on this display.
    static func cards(in scene: OverlayScene, displayFrame: Rect) -> [PickerCardView] {
        let all: [PickerCardView]
        switch scene {
        case .windowPicker(let cards, _): all = cards
        case .zones(_, _, _, _, _, _, _, _, let deck?, _): all = deck.cards + (deck.departing.map { [$0] } ?? [])
        default: all = []
        }
        return all.filter { displayFrame.contains(x: $0.frame.midX, y: $0.frame.midY) }
    }

    /// One layer per card (layer coordinates, y up), keyed by window id. Returns the layers that just appeared with
    /// the frame they spring from (their window / the deck's slide-in), the existing ones that moved with their
    /// on-screen frame (deck advance, a card flying to its zone) and the ones whose opacity dropped (the departing
    /// card) with the opacity they fade from.
    private func syncCards(scene: OverlayScene, displayFrame: Rect, style: OverlayStyle, scale: CGFloat)
        -> (appeared: [(PickerCardLayer, CGRect)], moved: [(PickerCardLayer, CGRect)], faded: [(PickerCardLayer, Float)]) {
        let mine = Self.cards(in: scene, displayFrame: displayFrame)
        guard !mine.isEmpty else { removeAllCards(); return ([], [], []) }
        let ids = Set(mine.map(\.id))
        for (id, layer) in cardLayers where !ids.contains(id) { layer.removeFromSuperlayer(); cardLayers[id] = nil }
        var appeared: [(PickerCardLayer, CGRect)] = [], moved: [(PickerCardLayer, CGRect)] = []
        var faded: [(PickerCardLayer, Float)] = []
        let h = displayFrame.height
        func layerRect(_ r: Rect) -> CGRect {
            CGRect(x: r.x - displayFrame.x, y: h - (r.maxY - displayFrame.y), width: r.width, height: r.height)
        }
        for (i, card) in mine.enumerated() {
            let layer: PickerCardLayer
            let target = layerRect(card.frame)
            if let existing = cardLayers[card.id] {
                layer = existing
                // a new place (deck advance, flight to the zone) springs from where the card is on screen now;
                // a redraw in place (titles, previews, selection) leaves a running spring alone
                if existing.frame != target {
                    moved.append((layer, existing.presentation()?.frame ?? existing.frame))
                    layer.removeAnimation(forKey: "card.move"); layer.removeAnimation(forKey: "card.scale")
                }
                let wasOpacity = existing.presentation()?.opacity ?? existing.opacity
                if Float(card.alpha) < wasOpacity - 0.01 { faded.append((layer, wasOpacity)) }
            } else {
                layer = PickerCardLayer()
                layer.actions = ["position": NSNull(), "bounds": NSNull(), "transform": NSNull(), "opacity": NSNull(),
                                 "contents": NSNull(), "zPosition": NSNull()]
                cards.addSublayer(layer)
                cardLayers[card.id] = layer
                appeared.append((layer, layerRect(card.from)))
            }
            layer.overlayStyle = style
            layer.contentsScale = scale
            layer.frame = target
            layer.opacity = Float(card.alpha)
            layer.zPosition = CGFloat(mine.count - i)  // the deck's head in front (picker cards never overlap)
            layer.card = card
        }
        // back to front as sublayers too (the head last): `zPosition` alone is not honoured by every renderer.
        // Only when the order changed, and before this pass's springs are added
        let backToFront = mine.reversed().compactMap { cardLayers[$0.id] }
        if (cards.sublayers ?? []).compactMap({ $0 as? PickerCardLayer }) != backToFront {
            for layer in backToFront { cards.addSublayer(layer) }
        }
        return (appeared, moved, faded)
    }

    /// Springs a card from `from` (on-screen frame) to its model frame: position and scale (Mission Control style).
    private static func springCard(_ layer: PickerCardLayer, from: CGRect, settling: TimeInterval) {
        let to = layer.frame
        guard to.width > 0, to.height > 0, from.width > 0, from.height > 0 else { return }
        let move = SpringTuning.critical(keyPath: "position", settling: settling)
        move.fromValue = NSValue(point: CGPoint(x: from.midX, y: from.midY))
        move.toValue = NSValue(point: layer.position)
        layer.add(move, forKey: "card.move")
        let grow = SpringTuning.critical(keyPath: "transform", settling: settling)
        grow.fromValue = NSValue(caTransform3D: CATransform3DMakeScale(from.width / to.width, from.height / to.height, 1))
        grow.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        layer.add(grow, forKey: "card.scale")
    }

    /// §17.8: the departing card fades out over its flight.
    private static func fadeCard(_ layer: PickerCardLayer, from: Float, duration: TimeInterval) {
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = from
        a.toValue = layer.opacity
        a.duration = duration
        a.timingFunction = CAMediaTimingFunction(name: .easeIn)
        layer.add(a, forKey: "card.fade")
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
