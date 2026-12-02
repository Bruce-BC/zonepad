import AppKit
import QuartzCore
import ZonepadCore

struct OverlayStyle {
    var dim: Double
    var labelWhite: Double
    var borderScale: Double
    var cardAlpha: Double
    var outlinePercent: Double
    var labelAlpha: Double

    init(configuration c: ZonepadConfiguration) {
        let ws = NSWorkspace.shared
        let strong = ws.accessibilityDisplayShouldReduceTransparency || ws.accessibilityDisplayShouldIncreaseContrast
        dim = strong ? min(0.85, c.overlayDim * 2) : c.overlayDim
        labelWhite = c.labelWhite
        borderScale = strong ? 2 : 1
        cardAlpha = strong ? 0.85 : 0.55
        outlinePercent = c.outlineWidthPercent
        labelAlpha = c.labelAlpha
    }
}

/// Soft dark outline around every overlay number and label (spec §16.6a ZP-36): `[overlay] outline_width`
/// percent of the font size (default 0.5, 0 = none), gray 0.18 at alpha 0.75 (not pure black). Drawn as a
/// stroke-only pass under the fill, so the outline sits outside the glyph.
enum LabelOutline {
    static let alpha = 0.75
    static let gray = 0.18
    static func width(fontSize: Double, percent: Double) -> Double { fontSize * percent / 100 }
    /// Stroke-only attributes; `strokeWidth` is a percentage of the font size and the stroke is centred on the
    /// glyph edge, hence twice the outline width.
    static func strokeAttributes(fontSize: Double, percent: Double, alpha: Double) -> [NSAttributedString.Key: Any] {
        [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
            .strokeColor: NSColor(deviceRed: gray, green: gray, blue: gray, alpha: Self.alpha * alpha),
            .strokeWidth: 2 * width(fontSize: fontSize, percent: percent) / fontSize * 100,
        ]
    }
}

/// Recent-preset tile look (§16.9 ZP-38): rounded soft highlight and a `⇥ tab` keycap on its bottom edge.
enum RecentTileStyle {
    static let cornerRatio = 0.08
    static let keycapText = "⇥ tab"
    /// Capsule centred on the tile's bottom edge (half inside, half below), 0.46 × 0.17 of the tile.
    static func keycapRect(under t: CGRect, tile: Double) -> CGRect {
        let w = tile * 0.46, h = tile * 0.17
        return CGRect(x: t.midX - w / 2, y: t.maxY - h / 2, width: w, height: h)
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
        case .presets(let display, let presets, let recent):
            guard display.id == displayID else { return }
            drawPresetCard(presets, recent: recent)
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
        let origin = CGPoint(x: r.midX - s.width / 2, y: r.midY - s.height / 2)
        // outline + fill go into one transparency layer at `label_alpha`, so the label is translucent as a whole
        // and the outline's inner half never shows through a translucent fill
        let ctx = NSGraphicsContext.current?.cgContext
        ctx?.saveGState()
        ctx?.setAlpha(style.labelAlpha)
        ctx?.beginTransparencyLayer(auxiliaryInfo: nil)
        if style.outlinePercent > 0 {
            ctx?.setLineJoin(.round)  // a miter join spikes at sharp glyph corners (the foot of "2")
            NSAttributedString(string: text, attributes: LabelOutline.strokeAttributes(
                fontSize: size, percent: style.outlinePercent, alpha: alpha)).draw(at: origin)
        }
        attributed.draw(at: origin)
        ctx?.endTransparencyLayer()
        ctx?.restoreGState()
    }

    /// 3×3 miniature of the presets in key order `1 2 3 / q w e / a s d`, centred on the display. The `recent`
    /// tile (§16.9: what tab picks) gets a soft rounded highlight and a `⇥ tab` keycap on its bottom edge
    /// centred in the gap just under it, inside the card.
    private func drawPresetCard(_ presets: [PresetKey: PresetGrid], recent: PresetKey?) {
        let side = min(bounds.width, bounds.height) * 0.45
        let pad = side * 0.04, tile = (side - pad * 4) / 3
        // one extra pad at the bottom keeps a bottom-row keycap inside the card
        let card = CGRect(x: bounds.midX - side / 2, y: bounds.midY - (side + pad) / 2, width: side, height: side + pad)
        NSColor(white: 0, alpha: style.cardAlpha).setFill()
        NSBezierPath(roundedRect: card, xRadius: 18, yRadius: 18).fill()
        for (i, key) in PresetKey.allCases.enumerated() {
            let t = CGRect(x: card.minX + pad + Double(i % 3) * (tile + pad),
                           y: card.minY + pad + Double(i / 3) * (tile + pad), width: tile, height: tile)
            let mini = t.insetBy(dx: tile * 0.08, dy: tile * 0.14)
            if key == recent, presets[key] != nil {
                // soft highlight: rounded tile, faint fill, thin translucent border (no hard white square)
                let r = tile * RecentTileStyle.cornerRatio
                NSColor(white: 1, alpha: 0.10).setFill()
                NSBezierPath(roundedRect: t, xRadius: r, yRadius: r).fill()
                let border = NSBezierPath(roundedRect: t.insetBy(dx: 0.75, dy: 0.75), xRadius: r, yRadius: r)
                border.lineWidth = 1.5 * style.borderScale
                NSColor(white: style.labelWhite, alpha: 0.55 * style.labelAlpha).setStroke()
                border.stroke()
            }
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
            if key == recent, presets[key] != nil { drawTabKeycap(under: t, tile: tile) }
        }
    }

    /// §16.9 ZP-38: a small macOS-style keycap `⇥ tab` straddling the bottom edge of the recent tile.
    private func drawTabKeycap(under t: CGRect, tile: Double) {
        let cap = RecentTileStyle.keycapRect(under: t, tile: tile)
        let pill = NSBezierPath(roundedRect: cap, xRadius: cap.height / 2, yRadius: cap.height / 2)
        NSColor(white: 0.10, alpha: 0.92 * style.labelAlpha).setFill()
        pill.fill()
        pill.lineWidth = 0.75 * style.borderScale
        NSColor(white: style.labelWhite, alpha: 0.45 * style.labelAlpha).setStroke()
        pill.stroke()
        label(RecentTileStyle.keycapText, in: cap, size: cap.height * 0.56)
    }
}

private extension Double {
    func clamped(to r: ClosedRange<Double>) -> Double { Swift.min(Swift.max(self, r.lowerBound), r.upperBound) }
}
