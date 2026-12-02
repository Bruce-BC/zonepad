import AppKit
import ZonepadCore

/// One borderless, non-activating, click-through panel per screen, on all Spaces (§5.5).
/// Lock-on: black dim at `overlay.dim` with even-odd holes for lit areas; labels white at `label_white`
/// with a 1 px dark shadow; rejected cells get a red border. No animation yet (Task 9).
public final class OverlayController: OverlayPort {
    public var configuration: ZonepadConfiguration
    private var panels: [String: OverlayPanel] = [:]
    private var screensDirty = true
    private var visible = false
    private var pendingScene: OverlayScene?
    private var pendingWork: DispatchWorkItem?

    public init(configuration: ZonepadConfiguration) { self.configuration = configuration }

    /// Call on `didChangeScreenParametersNotification`; panels are rebuilt at the next show.
    public func screensChanged() { screensDirty = true }

    public func show(_ scene: OverlayScene) {
        let delay = configuration.overlayDelayMs
        if visible || delay <= 0 { render(scene); return }
        pendingScene = scene
        guard pendingWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, let s = self.pendingScene else { return }
            self.pendingWork = nil
            self.pendingScene = nil
            self.render(s)
        }
        pendingWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delay), execute: work)
    }

    public func hide() {
        pendingWork?.cancel()
        pendingWork = nil
        pendingScene = nil
        for p in panels.values { p.orderOut(nil) }
        visible = false
    }

    private func render(_ scene: OverlayScene) {
        let screens = NSScreen.screens
        guard let primary = screens.first else { return }
        let ids = screens.map(SystemDisplays.identifier(of:))
        if screensDirty || Set(ids) != Set(panels.keys) {
            for p in panels.values { p.orderOut(nil) }
            panels = [:]
            screensDirty = false
        }
        let style = OverlayStyle(configuration: configuration)
        let h = Double(primary.frame.height)
        for (screen, id) in zip(screens, ids) {
            let panel = panels[id] ?? OverlayPanel(frame: screen.frame)
            panels[id] = panel
            panel.setFrame(screen.frame, display: false)
            panel.view.update(scene: scene, displayID: id,
                              displayFrame: Coordinates.axRect(fromCocoa: screen.frame, primaryHeight: h), style: style)
            panel.orderFrontRegardless()
        }
        visible = true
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
    let view = OverlayView()

    init(frame: NSRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        contentView = view
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class OverlayView: NSView {
    private var scene: OverlayScene?
    private var displayID = ""
    private var displayFrame = Rect(x: 0, y: 0, width: 0, height: 0)
    private var style = OverlayStyle(configuration: .defaults)

    override var isFlipped: Bool { true }

    func update(scene: OverlayScene, displayID: String, displayFrame: Rect, style: OverlayStyle) {
        self.scene = scene; self.displayID = displayID; self.displayFrame = displayFrame; self.style = style
        needsDisplay = true
    }

    /// AX global → this view (flipped, origin at the display's top-left).
    private func local(_ r: Rect) -> CGRect {
        CGRect(x: r.x - displayFrame.x, y: r.y - displayFrame.y, width: r.width, height: r.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.set()
        bounds.fill()
        guard let scene else { return }
        switch scene {
        case .observation(let displays):
            dim(except: nil)
            if let i = displays.firstIndex(where: { $0.id == displayID }) {
                label("\(i + 1)", in: bounds, size: min(bounds.width, bounds.height) * 0.25)
            }
        case .presets(let display, let presets):
            guard display.id == displayID else { dim(except: nil); return }
            drawPresetCard(presets)
        case .zones(let display, let grid, let frames, let lit, let pending, let rejected):
            guard display.id == displayID else { dim(except: nil); return }
            if !lit.isEmpty {
                let union = lit.compactMap { frames[$0].map(local) }.reduce(CGRect.null) { $0.union($1) }
                dim(except: union.isNull ? nil : union)
            }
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

    private func dim(except hole: CGRect?) {
        let path = NSBezierPath(rect: bounds)
        if let hole { path.append(NSBezierPath(rect: hole)) }
        path.windingRule = .evenOdd
        NSColor(white: 0, alpha: style.dim).setFill()
        path.fill()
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
