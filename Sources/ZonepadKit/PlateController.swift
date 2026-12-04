import AppKit
import QuartzCore
import ZonepadCore

/// The one translucent window-shaped plate (§5.4 미리보기 판 = §5.10 ghost 판), shared by the zone preview
/// (`SessionController`) and the `ghost` travel (`GhostWindowAnimator`). One click-through panel per screen;
/// every panel runs the same spring in its own local coordinates, so a plate crossing a monitor boundary is
/// drawn continuously. Owned by `AppController`, so it outlives window-mover rebuilds. Main thread only.
public final class PlateController: PlatePort {
    /// Preview: just below the overlay, so zone borders and labels stay on top of the plate.
    static let previewLevel = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue - 1)
    /// Travel: above the overlay while it fades out.
    static let travelLevel = NSWindow.Level.screenSaver

    private var panels: [String: PlatePanel] = [:]
    private var screensDirty = true
    private var hideWork: DispatchWorkItem?
    /// Model frame (AX) while shown; nil = hidden or fading out.
    private var target: Rect?
    private var token = 0
    private var completion: (() -> Void)?
    /// §32 ZP-110 (Advanced): `[animation] plate_cover` — the fill while a plate covers its window's frame writes.
    public var coverAlpha: CGFloat = PlateLayer.coverAlpha

    public init() {}

    /// Call on `didChangeScreenParametersNotification`: the plate is hidden at once, panels rebuilt at next use.
    public func screensChanged() {
        hidePlate(fade: 0)
        screensDirty = true
    }

    public var plateFrame: Rect? {
        guard let target, let primary = NSScreen.screens.first else { return nil }
        for p in panels.values where p.isVisible && p.plate.animation(forKey: PlateLayer.positionKey) != nil {
            guard let pres = p.plate.presentation() else { continue }
            let local = CGRect(x: pres.position.x - pres.bounds.width / 2, y: pres.position.y - pres.bounds.height / 2,
                               width: pres.bounds.width, height: pres.bounds.height)
            return Coordinates.axRect(fromCocoa: local.offsetBy(dx: p.frame.minX, dy: p.frame.minY),
                                      primaryHeight: Double(primary.frame.height))
        }
        return target  // no spring in flight: the plate is at its model frame
    }

    public func showPlate(_ frame: Rect, appearFrom: Rect?, settling: TimeInterval) {
        let start = plateFrame ?? appearFrom  // every change springs from where the plate is on screen
        place(from: start, to: frame, level: Self.previewLevel, settling: settling, cover: false, completion: nil)
    }

    public func travel(from: Rect, to: Rect, settling: TimeInterval, completion: @escaping () -> Void) {
        travel(from: from, to: to, settling: settling, cover: false, completion: completion)
    }

    public func travel(from: Rect, to: Rect, settling: TimeInterval, cover: Bool, completion: @escaping () -> Void) {
        place(from: from, to: to, level: Self.travelLevel, settling: settling, cover: cover, completion: completion)
    }

    public func hidePlate(fade: TimeInterval) {
        let wasShown = target != nil
        target = nil
        token += 1
        completion = nil  // a travel's owner settles itself (finishNow / safety net)
        if fade > 0 {
            guard wasShown else { return }  // already hidden or fading
            hideWork?.cancel()
            for p in panels.values where p.isVisible { p.plate.fadeOut(duration: fade) }
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.target == nil else { return }
                for p in self.panels.values { p.orderOut(nil) }
            }
            hideWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + fade + 0.02, execute: work)
        } else {
            hideWork?.cancel()
            hideWork = nil
            for p in panels.values {
                p.plate.removeAllAnimations()
                p.orderOut(nil)
            }
        }
    }

    private func place(from: Rect?, to: Rect, level: NSWindow.Level, settling: TimeInterval, cover: Bool,
                       completion: (() -> Void)?) {
        let screens = NSScreen.screens
        token += 1
        let current = token
        self.completion = completion
        guard let primary = screens.first else { target = nil; ended(token: current); return }
        syncPanels(screens)
        hideWork?.cancel()
        hideWork = nil
        target = to
        let h = Double(primary.frame.height)
        let toC = Coordinates.cocoaRect(fromAX: to, primaryHeight: h)
        let fromC = settling > 0 ? from.map { Coordinates.cocoaRect(fromAX: $0, primaryHeight: h) } : nil
        let union = fromC.map { $0.union(toC) } ?? toC
        let spring = fromC != nil ? SpringTuning.critical(keyPath: "position", settling: settling) : nil

        CATransaction.begin()
        if spring != nil { CATransaction.setCompletionBlock { [weak self] in self?.ended(token: current) } }
        for (screen, panel) in panelsByScreen(screens) {
            guard screen.frame.intersects(union) else {
                panel.plate.removeAllAnimations()
                panel.orderOut(nil)
                continue
            }
            panel.level = level
            panel.setFrame(screen.frame, display: false)
            panel.orderFrontRegardless()
            panel.plate.move(from: fromC.map { local($0, in: screen) }, to: local(toC, in: screen), spring: spring,
                             cover: cover ? settling : nil, coverAlpha: coverAlpha)
        }
        CATransaction.commit()
        if spring == nil { ended(token: current) }
    }

    private func ended(token t: Int) {
        guard t == token, let c = completion else { return }
        completion = nil
        c()
    }

    private func syncPanels(_ screens: [NSScreen]) {
        let ids = Set(screens.map(SystemDisplays.identifier(of:)))
        guard screensDirty || ids != Set(panels.keys) else { return }
        for p in panels.values { p.orderOut(nil) }
        panels = [:]
        screensDirty = false
        for s in screens { panels[SystemDisplays.identifier(of: s)] = PlatePanel(frame: s.frame) }
    }

    private func panelsByScreen(_ screens: [NSScreen]) -> [(NSScreen, PlatePanel)] {
        screens.compactMap { s in panels[SystemDisplays.identifier(of: s)].map { (s, $0) } }
    }

    private func local(_ r: CGRect, in screen: NSScreen) -> CGRect {
        r.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
    }
}

final class PlatePanel: NSPanel {
    let plate = PlateLayer()

    init(frame: NSRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        level = PlateController.previewLevel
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
final class PlateLayer: CALayer {
    static let positionKey = "plate.position"

    override init() {
        super.init()
        cornerRadius = 10
        borderWidth = 1.5
        backgroundColor = Self.fill(Self.fillAlpha)
        borderColor = NSColor(white: 1, alpha: 0.7).cgColor
        shadowColor = NSColor.black.cgColor
        shadowOpacity = 0.25
        shadowRadius = 12
        shadowOffset = CGSize(width: 0, height: -4)
    }

    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError("not used") }

    /// The plate's fill: the accent colour at `alpha`.
    static func fill(_ alpha: CGFloat) -> CGColor {
        let accent = NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? .systemBlue
        return accent.withAlphaComponent(alpha).cgColor
    }

    static let fillAlpha: CGFloat = 0.22
    /// §30.11 R4: the fill of a plate covering its window's frame writes.
    static let coverAlpha: CGFloat = 0.6
    /// §30.11 R4: the cover thickens over the travel's last 80 ms.
    static let coverRamp: TimeInterval = 0.08

    /// Sets `bounds` and `position` to `b` (layer coordinates, y up); with a spring and a start `a`, springs
    /// both from `a`. Any running spring or fade is replaced. §30.11 R4: `cover` (the travel's seconds) = the fill
    /// goes from 22 % to 60 % over the last `coverRamp` of the travel and stays there until the next move.
    func move(from a: CGRect?, to b: CGRect, spring template: CASpringAnimation?, cover: TimeInterval? = nil,
              coverAlpha: CGFloat = PlateLayer.coverAlpha) {
        removeAllAnimations()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        opacity = 1
        backgroundColor = Self.fill(cover == nil ? Self.fillAlpha : coverAlpha)
        bounds = CGRect(origin: .zero, size: b.size)
        position = CGPoint(x: b.midX, y: b.midY)
        CATransaction.commit()
        guard let a, let template else { return }
        let size = template.copy() as! CASpringAnimation
        size.keyPath = "bounds"
        size.fromValue = NSValue(rect: CGRect(origin: .zero, size: a.size))
        size.toValue = NSValue(rect: CGRect(origin: .zero, size: b.size))
        let pos = template.copy() as! CASpringAnimation
        pos.keyPath = "position"
        pos.fromValue = NSValue(point: CGPoint(x: a.midX, y: a.midY))
        pos.toValue = NSValue(point: CGPoint(x: b.midX, y: b.midY))
        add(size, forKey: "plate.bounds")
        add(pos, forKey: Self.positionKey)
        if let cover, cover > 0 {
            let ramp = CAKeyframeAnimation(keyPath: "backgroundColor")
            let start = max(0, (cover - Self.coverRamp) / cover)
            ramp.values = [Self.fill(Self.fillAlpha), Self.fill(Self.fillAlpha), Self.fill(coverAlpha)]
            ramp.keyTimes = [0, NSNumber(value: start), 1]
            ramp.timingFunctions = [CAMediaTimingFunction(name: .linear), CAMediaTimingFunction(name: .easeOut)]
            ramp.duration = cover
            add(ramp, forKey: "plate.cover")
        }
    }

    /// Model opacity 0 at once; the fade is only the presentation.
    func fadeOut(duration: TimeInterval) {
        let from = presentation()?.opacity ?? opacity
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        opacity = 0
        CATransaction.commit()
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = from
        a.toValue = 0
        a.duration = duration
        add(a, forKey: "plate.fade")
    }
}
