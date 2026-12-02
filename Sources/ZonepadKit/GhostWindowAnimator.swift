import AppKit
import QuartzCore
import ZonepadCore

/// `ghost` mode (§5.10): a translucent rounded window-shaped plate springs from the window's frame to
/// the zone (`CASpringAnimation`, critically damped, settling ≈ `duration_ms`); the real window is set
/// once at the end by the coordinator. One click-through panel per screen, all driven by the same spring,
/// so a move to another monitor is drawn continuously across the boundary. Main thread only.
public final class GhostWindowAnimator: Animator {
    private let settling: TimeInterval
    private var panels: [String: GhostPanel] = [:]
    private var token = 0
    private var completion: (() -> Void)?
    private var hideWork: DispatchWorkItem?

    public init(durationMs: Int) { settling = Double(max(durationMs, 0)) / 1000 }

    public func animate(window: WindowPort, from: Rect, to: Rect, completion: @escaping () -> Void) {
        finishNow()
        let screens = NSScreen.screens
        guard settling > 0, let primary = screens.first else { completion(); return }
        let h = Double(primary.frame.height)
        let fromC = Coordinates.cocoaRect(fromAX: from, primaryHeight: h)
        let toC = Coordinates.cocoaRect(fromAX: to, primaryHeight: h)
        syncPanels(screens)
        hideWork?.cancel()
        hideWork = nil

        token += 1
        let current = token
        self.completion = completion
        let union = fromC.union(toC)
        let template = SpringTuning.critical(keyPath: "position", settling: settling)

        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in self?.finished(token: current) }
        for (screen, panel) in panelsByScreen(screens) {
            guard screen.frame.intersects(union) else { panel.orderOut(nil); continue }
            panel.setFrame(screen.frame, display: false)
            panel.orderFrontRegardless()
            panel.plate.move(from: local(fromC, in: screen), to: local(toC, in: screen), spring: template)
        }
        CATransaction.commit()
        // safety net: the real frame is set even if Core Animation never reports the end
        DispatchQueue.main.asyncAfter(deadline: .now() + template.duration + 0.5) { [weak self] in
            self?.finished(token: current)
        }
    }

    public func finishNow() {
        guard let c = completion else { return }
        completion = nil
        token += 1
        hideWork?.cancel()
        hideWork = nil
        for p in panels.values {
            p.plate.removeAllAnimations()
            p.orderOut(nil)
        }
        c()
    }

    private func finished(token t: Int) {
        guard t == token, let c = completion else { return }
        completion = nil
        c()
        // the real window is now in place: let the plate fade away instead of popping
        for p in panels.values where p.isVisible { p.plate.fadeOut(duration: 0.1) }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.completion == nil else { return }
            for p in self.panels.values { p.orderOut(nil) }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    private func syncPanels(_ screens: [NSScreen]) {
        let ids = Set(screens.map(SystemDisplays.identifier(of:)))
        guard ids != Set(panels.keys) else { return }
        for p in panels.values { p.orderOut(nil) }
        panels = [:]
        for s in screens { panels[SystemDisplays.identifier(of: s)] = GhostPanel(frame: s.frame) }
    }

    private func panelsByScreen(_ screens: [NSScreen]) -> [(NSScreen, GhostPanel)] {
        screens.compactMap { s in panels[SystemDisplays.identifier(of: s)].map { (s, $0) } }
    }

    private func local(_ r: CGRect, in screen: NSScreen) -> CGRect {
        r.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
    }
}

final class GhostPanel: NSPanel {
    let plate = GhostPlate()

    init(frame: NSRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        level = .screenSaver  // ordered after the overlay → drawn above it while the overlay fades out
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        let host = NSView(frame: NSRect(origin: .zero, size: frame.size))
        let root = CALayer()
        host.layer = root
        host.wantsLayer = true
        root.addSublayer(plate)
        contentView = host
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// The window-shaped translucent plate.
final class GhostPlate: CALayer {
    override init() {
        super.init()
        cornerRadius = 10
        borderWidth = 1.5
        let accent = NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? .systemBlue
        backgroundColor = accent.withAlphaComponent(0.22).cgColor
        borderColor = NSColor(white: 1, alpha: 0.7).cgColor
        shadowColor = NSColor.black.cgColor
        shadowOpacity = 0.25
        shadowRadius = 12
        shadowOffset = CGSize(width: 0, height: -4)
    }

    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Springs `bounds` and `position` together from `a` to `b` (layer coordinates, y up).
    func move(from a: CGRect, to b: CGRect, spring template: CASpringAnimation) {
        removeAllAnimations()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        opacity = 1
        bounds = CGRect(origin: .zero, size: b.size)
        position = CGPoint(x: b.midX, y: b.midY)
        CATransaction.commit()
        let size = template.copy() as! CASpringAnimation
        size.keyPath = "bounds"
        size.fromValue = NSValue(rect: CGRect(origin: .zero, size: a.size))
        size.toValue = NSValue(rect: CGRect(origin: .zero, size: b.size))
        let pos = template.copy() as! CASpringAnimation
        pos.keyPath = "position"
        pos.fromValue = NSValue(point: CGPoint(x: a.midX, y: a.midY))
        pos.toValue = NSValue(point: CGPoint(x: b.midX, y: b.midY))
        add(size, forKey: "ghost.bounds")
        add(pos, forKey: "ghost.position")
    }

    /// Model opacity 0 at once; the fade is only the presentation.
    func fadeOut(duration: TimeInterval) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        opacity = 0
        CATransaction.commit()
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = 1
        a.toValue = 0
        a.duration = duration
        add(a, forKey: "ghost.fade")
    }
}
