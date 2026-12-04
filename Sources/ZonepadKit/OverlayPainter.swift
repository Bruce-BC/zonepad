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
    /// §32 ZP-110 (Advanced): the hotswap glow's peak opacity (`[hotswap] glow_strength`) and fade-out (`glow_fall_ms`).
    var glowStrength: Double = HotswapSettings().glowStrength
    var glowFall: TimeInterval = HotswapStyle.fall

    init(configuration c: ZonepadConfiguration) {
        let ws = NSWorkspace.shared
        let strong = ws.accessibilityDisplayShouldReduceTransparency || ws.accessibilityDisplayShouldIncreaseContrast
        dim = strong ? min(0.85, c.overlayDim * 2) : c.overlayDim
        labelWhite = c.labelWhite
        borderScale = strong ? 2 : 1
        cardAlpha = strong ? 0.85 : 0.55
        outlinePercent = c.outlineWidthPercent
        labelAlpha = c.labelAlpha
        glowStrength = c.hotswap.glowStrength
        glowFall = Double(c.hotswap.glowFallMs) / 1000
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

/// The preset card (§16.9, §16.17 ZP-46): 3 columns × 4 rows of tiles in key order `1 2 3 / q w e / a s d / z x c`,
/// centred on the display; one extra pad at the bottom keeps a bottom-row keycap inside the card.
struct PresetCardLayout {
    var card: CGRect
    var tile: Double
    var tiles: [PresetKey: CGRect]

    static func layout(in bounds: CGRect) -> PresetCardLayout {
        let side = min(bounds.width, bounds.height) * 0.45
        let pad = side * 0.04, tile = (side - pad * 4) / 3
        let rows = SpatialCursor.presetLayout.count
        let height = Double(rows) * tile + Double(rows + 1) * pad + pad
        let card = CGRect(x: bounds.midX - side / 2, y: bounds.midY - height / 2, width: side, height: height)
        var tiles: [PresetKey: CGRect] = [:]
        for (r, row) in SpatialCursor.presetLayout.enumerated() {
            for (c, key) in row.enumerated() {
                tiles[key] = CGRect(x: card.minX + pad + Double(c) * (tile + pad), y: card.minY + pad + Double(r) * (tile + pad),
                                    width: tile, height: tile)
            }
        }
        return PresetCardLayout(card: card, tile: tile, tiles: tiles)
    }
}

/// The name plate at the top centre of a display (§16.3 favourites, §16.17 / §16.18 editor hints): a dark capsule.
enum CaptionPainter {
    static func draw(_ text: String, bounds: CGRect, style: OverlayStyle) {
        let size = (min(bounds.width, bounds.height) * 0.04).clamped(to: 16...44)
        let font = NSFont.systemFont(ofSize: size, weight: .semibold)
        let textWidth = NSAttributedString(string: text, attributes: [.font: font]).size().width
        let h = size * 1.8, w = min(textWidth + size * 1.6, bounds.width - 16)
        let cap = CGRect(x: bounds.midX - w / 2, y: bounds.height * 0.06, width: w, height: h)
        let pill = NSBezierPath(roundedRect: cap, xRadius: h / 2, yRadius: h / 2)
        NSColor(white: 0.10, alpha: 0.85 * style.labelAlpha).setFill()
        pill.fill()
        pill.lineWidth = 0.75 * style.borderScale
        NSColor(white: style.labelWhite, alpha: 0.45 * style.labelAlpha).setStroke()
        pill.stroke()
        LabelPainter.draw(text, in: cap, size: size, style: style)
    }
}

/// Monitor cursor look on the monitor numbers (§16.14 커서 표시, lock-on §5.5): a rounded ring around the cursor
/// monitor's number, that monitor brighter and the others darker; the wildcard `⇥ tab` keycap (§16.12) straddles
/// the bottom of the same box while no cursor is shown.
/// §30.10 ③ (2026-12-04 사용자 지시): the two monitors of a hotswap chord are marked softly while the chord is held
/// (the choosing only — not the swap's move): a warm amber glow along the display edges, fading inward like indirect
/// (cove) lighting — no hard line, drawn once (still: no pulse, no flash).
enum HotswapStyle {
    /// Warm amber (sRGB), the glow's opacity at its strongest, and how far inward it fades (pt × scale).
    static let glowRed = 1.0, glowGreen = 0.72, glowBlue = 0.38
    /// §32: the glow colour is opaque; its peak opacity is the layer's (`OverlayStyle.glowStrength`, default 0.55).
    static let glowAlpha = 1.0
    static func glowDepth(scale: Double) -> Double { 44 * scale }

    /// §30.10 수정 3차 (2026-12-04 사용자 지시): the glow rises at once but softly — opacity 0 → 1 over `rise` s on
    /// an ease-out curve (a quarter of the way in the first frame, no step to full); it goes out over `fall` s.
    static let rise: TimeInterval = 0.2
    static let fall: TimeInterval = 0.12
    static var riseTiming: CAMediaTimingFunction { CAMediaTimingFunction(controlPoints: 0.15, 0.6, 0.3, 1) }

    /// Whether the display `displayID` glows in `scene`: one of the two monitors of a held hotswap chord.
    static func glows(_ scene: OverlayScene, displayID: String) -> Bool {
        guard case .observation(let displays, _, _, let swap) = scene, !swap.isEmpty,
              let i = displays.firstIndex(where: { $0.id == displayID }) else { return false }
        return swap.contains(i + 1)
    }

    static var glowColor: NSColor {
        NSColor(srgbRed: glowRed, green: glowGreen, blue: glowBlue, alpha: glowAlpha)
    }

    /// The glow is the blurred shadow of a band just outside `bounds`, clipped to `bounds`: brightest at the edge,
    /// fading inward evenly, corners included.
    static func frame(_ bounds: CGRect, scale: Double) {
        let depth = glowDepth(scale: scale)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(rect: bounds).addClip()
        let shadow = NSShadow()
        shadow.shadowColor = glowColor
        shadow.shadowBlurRadius = depth
        shadow.shadowOffset = .zero
        shadow.set()
        let band = NSBezierPath(rect: bounds.insetBy(dx: -depth * 2, dy: -depth * 2))
        band.append(NSBezierPath(rect: bounds).reversed)
        band.windingRule = .evenOdd
        NSColor(srgbRed: glowRed, green: glowGreen, blue: glowBlue, alpha: 1).setFill()
        band.fill()
    }
}

enum MonitorCursorStyle {
    /// Label opacity of the monitors the cursor is not on.
    static let otherLabelAlpha = 0.5
    /// Rounded square of 1.25 × the number's font size, centred on the number.
    static func ringRect(center c: CGPoint, fontSize: Double) -> CGRect {
        let side = fontSize * 1.25
        return CGRect(x: c.x - side / 2, y: c.y - side / 2, width: side, height: side)
    }
    static func keycapRect(center c: CGPoint, fontSize: Double) -> CGRect {
        let box = ringRect(center: c, fontSize: fontSize)
        return RecentTileStyle.keycapRect(under: box, tile: box.height)
    }
    /// Dim of one display: `cursor` nil = no cursor shown (unchanged), true = the cursor monitor (half), false = the
    /// others (+0.2, at most 0.85).
    static func dim(base: Double, cursor: Bool?) -> Double {
        switch cursor {
        case nil: base
        case true?: base * 0.5
        case false?: min(0.85, base + 0.2)
        }
    }
    /// Whether `displayID` is the cursor monitor of an observation scene with a cursor; nil otherwise.
    /// §30.10 ③: during a hotswap chord both chord monitors are locked on like the cursor monitor (the rest darker).
    static func cursorFlag(scene: OverlayScene, displayID: String) -> Bool? {
        guard case .observation(let displays, _, let cursor, let swap) = scene,
              let i = displays.firstIndex(where: { $0.id == displayID }) else { return nil }
        if !swap.isEmpty { return swap.contains(i + 1) }
        guard let cursor else { return nil }
        return i + 1 == cursor
    }
}

/// §16.20: zone labels are the characters the grid wrote (`1 2 3 q w e`), in reading order.
enum ZoneLabelStyle {
    static func labels(_ grid: PresetGrid) -> [(zone: Int, text: String)] {
        grid.readingOrder.map { ($0, String(grid.label(for: $0))) }
    }
}

/// Locked zone look (§16.6): heavier dim than the overlay's, and a lock glyph sized to the zone.
enum LockedZoneStyle {
    static func dim(base: Double) -> Double { min(0.85, base + 0.3) }
    static func glyphSize(zone r: CGRect) -> Double { (min(r.width, r.height) * 0.12).clamped(to: 14...48) }
}

/// How one zone of the zone screen is drawn (§16.6 · §16.23 · §17.8). Batch-filled wins, then the lock (`block`);
/// under `swap` / `overlap` a pinned zone is drawn like a free one plus its mark, with the extra dim only while it is
/// neither lit nor pending — the target of the lock-on is always the brightest (review I1).
enum ZoneLook: Equatable {
    case filled
    case locked
    case occupied(PinMark, dimmed: Bool)
    case free

    static func of(zone: Int, lit: Set<Int>, pending: Set<Int>, locked: Set<Int>, pinMark: PinMark, filled: Set<Int>) -> ZoneLook {
        if filled.contains(zone) { return .filled }
        guard locked.contains(zone) else { return .free }
        if pinMark == .lock { return .locked }
        return .occupied(pinMark, dimmed: !lit.contains(zone) && !pending.contains(zone))
    }
}

/// §16.23 ZP-69: a pinned zone that still takes the window (`swap` / `overlap`): a dim between the overlay's and the
/// lock's, and the mark centred just under the number (y grows downwards in the painter).
enum OccupiedZoneStyle {
    static func dim(base: Double) -> Double { min(0.85, base + 0.15) }
    /// The ⇄ mark uses the numbers' opacity (`LabelPainter` applies `label_alpha` and the outline itself).
    static let swapMarkAlpha = 1.0
    static func swapMarkSize(glyph: Double) -> Double { glyph * 1.3 }
    static func markCenter(zone r: CGRect, labelSize: Double) -> CGPoint {
        CGPoint(x: r.midX, y: min(r.maxY - LockedZoneStyle.glyphSize(zone: r), r.midY + labelSize * 0.75))
    }
}

/// Window hint badge (§16.4): a square with rounded corners, 5 % of the display's shorter side (36...72 pt).
enum HintBadgeStyle {
    static func side(display: CGRect) -> Double { (min(display.width, display.height) * 0.05).clamped(to: 36...72) }
}

/// The overlay's text and badge drawing (§16.6a): shared by the painter and the picker cards (§17.3).
enum LabelPainter {
    /// `text` centred in `r` in the label white with the soft outline (`outline_width`), at `label_alpha`.
    static func draw(_ text: String, in r: CGRect, size: Double, alpha: Double = 1, style: OverlayStyle) {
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

    /// §16.4: a rounded dark badge with a thin label-white border, the label key in the label white on top.
    static func badge(_ text: String, center c: CGPoint, side: Double, style: OverlayStyle) {
        let r = CGRect(x: c.x - side / 2, y: c.y - side / 2, width: side, height: side)
        let badge = NSBezierPath(roundedRect: r, xRadius: side * 0.22, yRadius: side * 0.22)
        NSColor(white: 0.10, alpha: 0.85 * style.labelAlpha).setFill()
        badge.fill()
        badge.lineWidth = 1.5 * style.borderScale
        NSColor(white: style.labelWhite, alpha: 0.7 * style.labelAlpha).setStroke()
        badge.stroke()
        draw(text, in: r, size: side * 0.58, style: style)
    }
}

/// Draws labels, zone borders and the preset card into the content layer (flipped, display-local).
/// §23: the mode / lock HUD capsule.
enum HUDStyle {
    static let backgroundAlpha = 0.78
    static func fontSize(display: CGRect) -> Double { (min(display.width, display.height) * 0.028).clamped(to: 18...34) }
    static func padding(fontSize: Double) -> Double { fontSize * 0.9 }
    /// Centred horizontally, its centre at two thirds of the display's height.
    static func capsule(contentWidth: Double, fontSize: Double, display: CGRect) -> CGRect {
        let w = contentWidth + 2 * padding(fontSize: fontSize), h = fontSize * 2.2
        return CGRect(x: display.midX - w / 2, y: display.minY + display.height * 2 / 3 - h / 2, width: w, height: h)
    }
}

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
        case .observation(let displays, let wildcard, let cursor, let swap):
            guard let i = displays.firstIndex(where: { $0.id == displayID }) else { return }
            let n = i + 1, size = min(bounds.width, bounds.height) * 0.25
            let centre = CGPoint(x: bounds.midX, y: bounds.midY)
            if cursor == n { drawCursorRing(MonitorCursorStyle.ringRect(center: centre, fontSize: size)) }
            let dimmed = (cursor != nil && cursor != n) || (!swap.isEmpty && !swap.contains(n))  // §30.10 ③ lock-on
            label("\(n)", in: bounds, size: size, alpha: dimmed ? MonitorCursorStyle.otherLabelAlpha : 1)
            // §16.12: where the first tab goes; once the cursor shows, tab means "next" and the keycap goes
            if swap.contains(n) {
                // §30.10 ③: the warm edge glow is its own layer (`OverlayHostView.glow`), which eases in
                // §30.7 ZP-108: the hotswap chord — ⇄ under both numbers (the §16.23 swap mark), no keycap
                let mark = MonitorCursorStyle.keycapRect(center: centre, fontSize: size)
                drawSwapMark(center: CGPoint(x: mark.midX, y: mark.midY), size: mark.height)
            } else if cursor == nil, wildcard == n {
                drawKeycap(MonitorCursorStyle.keycapRect(center: centre, fontSize: size))
            }
        case .presets(let display, let presets, let recent, let cursor):
            guard display.id == displayID else { return }
            drawPresetCard(presets, recent: recent, cursor: cursor)
        case .zones(let display, let grid, let frames, let lit, let pending, let rejected, let locked, let caption, let deck, let pinMark):
            guard display.id == displayID else { return }
            for (zone, text) in ZoneLabelStyle.labels(grid) {
                guard let f = frames[zone] else { continue }
                let r = local(f)
                let look = ZoneLook.of(zone: zone, lit: lit, pending: pending, locked: locked, pinMark: pinMark,
                                       filled: deck?.filled ?? [])
                switch look {
                case .filled:
                    // §17.8: filled in this batch (a pinned zone of the batch looks the same) — dimmer, the app icon small
                    DeckPainter.drawFilled(r, text: text, icon: deck?.filledIcons[zone], style: style)
                    continue
                case .locked:
                    // §16.6: a pinned window holds it — dimmer than the rest, a lock instead of the number
                    NSColor(white: 0, alpha: LockedZoneStyle.dim(base: style.dim)).setFill()
                    NSBezierPath(rect: r).fill()
                    stroke(r, color: NSColor(white: style.labelWhite, alpha: 0.3), width: style.borderScale)
                    drawLock(center: CGPoint(x: r.midX, y: r.midY), size: LockedZoneStyle.glyphSize(zone: r))
                    continue
                case .occupied(_, let dimmed):
                    // §16.23: a pinned window holds it but the zone takes the window — a lighter dim only while it is
                    // not the target (lock-on: the lit / pending target stays the brightest, review I1)
                    if dimmed {
                        NSColor(white: 0, alpha: OccupiedZoneStyle.dim(base: style.dim)).setFill()
                        NSBezierPath(rect: r).fill()
                    }
                case .free:
                    break
                }
                if rejected.contains(zone) {
                    stroke(r, color: .systemRed, width: 3 * style.borderScale)
                } else if pending.contains(zone) {
                    stroke(r, color: NSColor(white: style.labelWhite, alpha: 0.9), width: 2 * style.borderScale, dashed: true)
                } else {
                    stroke(r, color: NSColor(white: style.labelWhite, alpha: 0.6), width: style.borderScale)
                }
                let size = (min(r.width, r.height) * 0.3).clamped(to: 18...160)
                label(text, in: r, size: size)
                if case .occupied(let mark, _) = look {
                    // ⇄ (swap) or two overlapping squares (overlap) under the number
                    let centre = OccupiedZoneStyle.markCenter(zone: r, labelSize: size)
                    let glyph = LockedZoneStyle.glyphSize(zone: r)
                    if mark == .swap { drawSwapMark(center: centre, size: glyph) } else { drawOverlapMark(center: centre, size: glyph) }
                }
            }
            if let caption { drawCaption(caption) }
            if let deck, deck.more > 0, let badge = deck.badge {
                DeckPainter.drawMore(DeckLayout.badgeText(more: deck.more), in: local(badge), style: style)
            }
        case .hints(let marks):
            let size = HintBadgeStyle.side(display: bounds)
            for mark in marks {
                let r = local(mark.frame)
                // each badge is drawn by the display holding the window's centre
                guard bounds.contains(CGPoint(x: r.midX, y: r.midY)) else { continue }
                drawHintBadge(mark.label, center: CGPoint(x: r.midX, y: r.midY), side: size)
            }
        case .windowPicker:
            break  // §17.3: each card is its own layer (`PickerCardLayer`) so it can spring from its window
        case .missionControl(let badges, _):
            for b in badges {
                let r = local(b.frame)
                // each badge is drawn by the display holding the thumbnail's centre
                guard bounds.contains(CGPoint(x: r.midX, y: r.midY)) else { continue }
                MissionControlBadgeStyle.draw(b, in: r, style: style)
            }
        case .splitSlots(let display, let presets):
            guard display.id == displayID else { return }
            drawPresetCard(presets, recent: nil, cursor: nil)
            drawCaption(EditorCaption.slots)
        case .splitEditor(let display, let preset, let editor):
            guard display.id == displayID else { return }
            EditorPainter.drawSplitEditor(editor, preset: preset, usable: display.visibleFrame, displayFrame: displayFrame,
                                          bounds: bounds, style: style)
        case .monitorOrder(let displays, let editor):
            EditorPainter.drawMonitorOrder(editor, displays: displays, displayID: displayID, bounds: bounds, style: style)
        case .hud(let display, let text, let lock):
            guard display.id == displayID else { return }
            drawHUD(text, lock: lock)
        }
    }

    /// §23: a dark capsule at the lower third of the display, the text in the label white (a lock before it).
    private func drawHUD(_ text: String, lock: Bool) {
        let size = HUDStyle.fontSize(display: bounds)
        let font = NSFont.systemFont(ofSize: size, weight: .semibold)
        let textWidth = (text as NSString).size(withAttributes: [.font: font]).width
        let glyph = lock ? size * 1.1 : 0
        let gap = lock ? size * 0.5 : 0
        let r = HUDStyle.capsule(contentWidth: textWidth + glyph + gap, fontSize: size, display: bounds)
        let path = NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2)
        NSColor(white: 0.08, alpha: HUDStyle.backgroundAlpha).setFill()
        path.fill()
        NSColor(white: style.labelWhite, alpha: 0.35).setStroke()
        path.lineWidth = style.borderScale
        path.stroke()
        var x = r.minX + HUDStyle.padding(fontSize: size)
        if lock {
            drawLock(center: CGPoint(x: x + glyph / 2, y: r.midY), size: glyph)
            x += glyph + gap
        }
        LabelPainter.draw(text, in: CGRect(x: x, y: r.minY, width: textWidth, height: r.height), size: size, style: style)
    }

    /// §16.3: the favourite name plate (`★1 1.3.12`) in a dark capsule at the top centre of the display.
    private func drawCaption(_ text: String) {
        CaptionPainter.draw(text, bounds: bounds, style: style)
    }

    /// §16.4: a rounded dark badge with a thin label-white border, the label key in the label white on top.
    private func drawHintBadge(_ text: String, center c: CGPoint, side: Double) {
        LabelPainter.badge(text, center: c, side: side, style: style)
    }

    /// §16.23 swap mark: ⇄ drawn like the numbers (label white, `label_alpha`, the soft outline), so it reads on light
    /// windows too (review minor).
    private func drawSwapMark(center c: CGPoint, size s: Double) {
        let size = OccupiedZoneStyle.swapMarkSize(glyph: s)
        let r = CGRect(x: c.x - size, y: c.y - size / 2, width: 2 * size, height: size)
        LabelPainter.draw("⇄", in: r, size: size, alpha: OccupiedZoneStyle.swapMarkAlpha, style: style)
    }

    /// §16.23 overlap mark: two overlapping rounded squares (the back one outlined, the front one filled).
    private func drawOverlapMark(center c: CGPoint, size s: Double) {
        let ctx = NSGraphicsContext.current?.cgContext
        ctx?.saveGState()
        ctx?.setAlpha(0.8 * style.labelAlpha)
        ctx?.beginTransparencyLayer(auxiliaryInfo: nil)
        NSColor(white: style.labelWhite, alpha: 1).set()
        let side = s * 0.7, shift = s * 0.3
        let back = NSBezierPath(roundedRect: CGRect(x: c.x - side / 2 - shift / 2, y: c.y - side / 2 - shift / 2,
                                                    width: side, height: side), xRadius: s * 0.1, yRadius: s * 0.1)
        back.lineWidth = s * 0.1
        back.stroke()
        NSBezierPath(roundedRect: CGRect(x: c.x - side / 2 + shift / 2, y: c.y - side / 2 + shift / 2, width: side, height: side),
                     xRadius: s * 0.1, yRadius: s * 0.1).fill()
        ctx?.endTransparencyLayer()
        ctx?.restoreGState()
    }

    /// Small padlock (shackle + body) in the label white at `labelAlpha`, one transparency layer.
    private func drawLock(center c: CGPoint, size s: Double) {
        let ctx = NSGraphicsContext.current?.cgContext
        ctx?.saveGState()
        ctx?.setAlpha(0.8 * style.labelAlpha)
        ctx?.beginTransparencyLayer(auxiliaryInfo: nil)
        NSColor(white: style.labelWhite, alpha: 1).set()
        let body = CGRect(x: c.x - s / 2, y: c.y - s * 0.1, width: s, height: s * 0.6)  // y grows downwards
        let shackleW = s * 0.6
        let shackle = NSBezierPath(roundedRect: CGRect(x: c.x - shackleW / 2, y: body.minY - s * 0.45,
                                                       width: shackleW, height: s * 0.75),
                                   xRadius: shackleW / 2, yRadius: shackleW / 2)
        shackle.lineWidth = s * 0.12
        shackle.stroke()
        NSBezierPath(roundedRect: body, xRadius: s * 0.1, yRadius: s * 0.1).fill()
        ctx?.endTransparencyLayer()
        ctx?.restoreGState()
    }

    private func stroke(_ r: CGRect, color: NSColor, width: Double, dashed: Bool = false) {
        let path = NSBezierPath(rect: r.insetBy(dx: width / 2, dy: width / 2))
        path.lineWidth = width
        if dashed { path.setLineDash([8, 6], count: 2, phase: 0) }
        color.setStroke()
        path.stroke()
    }

    private func label(_ text: String, in r: CGRect, size: Double, alpha: Double = 1) {
        LabelPainter.draw(text, in: r, size: size, alpha: alpha, style: style)
    }

    /// Miniature of the presets in key order `1 2 3 / q w e / a s d / z x c` (`PresetCardLayout`), centred on the
    /// display. The `recent` tile (§16.9: what tab picks) gets a soft rounded highlight and a `⇥ tab` keycap on its
    /// bottom edge centred in the gap just under it, inside the card. §16.17: an empty custom slot is a dashed tile.
    private func drawPresetCard(_ presets: [PresetKey: PresetGrid], recent: PresetKey?, cursor: PresetKey?) {
        let layout = PresetCardLayout.layout(in: bounds)
        let card = layout.card, tile = layout.tile
        NSColor(white: 0, alpha: style.cardAlpha).setFill()
        NSBezierPath(roundedRect: card, xRadius: 18, yRadius: 18).fill()
        for key in PresetKey.allCases {
            guard let t = layout.tiles[key] else { continue }
            let mini = t.insetBy(dx: tile * 0.08, dy: tile * 0.14)
            if key == cursor, presets[key] != nil {
                drawCursorRing(t)  // §16.13: the arrow cursor, same family as the recent tile, heavier border
            } else if key == recent, presets[key] != nil {
                // soft highlight: rounded tile, faint fill, thin translucent border (no hard white square)
                drawHighlight(t, fillAlpha: 0.10, borderWidth: 1.5, borderAlpha: 0.55)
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
                if PresetKey.custom.contains(key) { drawEmptySlot(t) }
                label(key.rawValue, in: t, size: tile * 0.32, alpha: 0.3)
            }
            if key == recent, presets[key] != nil { drawKeycap(RecentTileStyle.keycapRect(under: t, tile: tile)) }
        }
    }

    /// §16.17 「비어 있으면 점선 빈 칸」: a dashed rounded outline, label white, faint.
    private func drawEmptySlot(_ t: CGRect) {
        let r = t.insetBy(dx: t.width * 0.06, dy: t.height * 0.06)
        let radius = min(r.width, r.height) * RecentTileStyle.cornerRatio
        let path = NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
        path.lineWidth = 1.5 * style.borderScale
        path.setLineDash([6, 5], count: 2, phase: 0)
        NSColor(white: style.labelWhite, alpha: 0.35 * style.labelAlpha).setStroke()
        path.stroke()
    }

    /// Rounded highlight shared by the recent tile (§16.9) and the cursors (§16.13 / §16.14): corner
    /// `RecentTileStyle.cornerRatio` of the box, a faint white fill and a label-white border.
    private func drawHighlight(_ r: CGRect, fillAlpha: Double, borderWidth: Double, borderAlpha: Double) {
        let radius = min(r.width, r.height) * RecentTileStyle.cornerRatio
        NSColor(white: 1, alpha: fillAlpha).setFill()
        NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius).fill()
        let w = borderWidth * style.borderScale
        let border = NSBezierPath(roundedRect: r.insetBy(dx: w / 2, dy: w / 2), xRadius: radius, yRadius: radius)
        border.lineWidth = w
        NSColor(white: style.labelWhite, alpha: borderAlpha * style.labelAlpha).setStroke()
        border.stroke()
    }

    /// The cursor ring (§16.13 「더 진한 테두리」): the recent highlight with a stronger fill and border.
    private func drawCursorRing(_ r: CGRect) {
        drawHighlight(r, fillAlpha: 0.16, borderWidth: 3, borderAlpha: 0.95)
    }

    /// §16.9 ZP-38 / §16.12: a small macOS-style keycap `⇥ tab` in `cap` (straddling the bottom of its box).
    private func drawKeycap(_ cap: CGRect) {
        let pill = NSBezierPath(roundedRect: cap, xRadius: cap.height / 2, yRadius: cap.height / 2)
        NSColor(white: 0.10, alpha: 0.92 * style.labelAlpha).setFill()
        pill.fill()
        pill.lineWidth = 0.75 * style.borderScale
        NSColor(white: style.labelWhite, alpha: 0.45 * style.labelAlpha).setStroke()
        pill.stroke()
        label(RecentTileStyle.keycapText, in: cap, size: cap.height * 0.56)
    }
}

/// §17.8 batch deck drawing on the content layer (the cards themselves are `PickerCardLayer`s): filled zones and
/// the `+N` pill. Isolated so the deck can be restyled (Stage Manager look) without touching the geometry.
enum DeckPainter {
    /// A zone filled in this batch: heavier dim, the placed window's app icon small in the middle, the zone key
    /// faint above it (still a key with `allow_same_zone`).
    static func drawFilled(_ r: CGRect, text: String, icon: CGImage?, style: OverlayStyle) {
        NSColor(white: 0, alpha: LockedZoneStyle.dim(base: style.dim)).setFill()
        NSBezierPath(rect: r).fill()
        let border = NSBezierPath(rect: r.insetBy(dx: style.borderScale / 2, dy: style.borderScale / 2))
        border.lineWidth = style.borderScale
        NSColor(white: style.labelWhite, alpha: 0.3).setStroke()
        border.stroke()
        let side = iconSide(zone: r)
        let labelSize = (min(r.width, r.height) * 0.12).clamped(to: 14...40)
        let iconRect = CGRect(x: r.midX - side / 2, y: r.midY - side / 2 + labelSize * 0.6, width: side, height: side)
        if let icon {
            NSImage(cgImage: icon, size: .zero).draw(in: iconRect, from: .zero, operation: .sourceOver,
                                                     fraction: 0.9 * style.labelAlpha, respectFlipped: true, hints: nil)
        }
        let labelRect = CGRect(x: r.minX, y: (icon == nil ? r.midY : iconRect.minY - labelSize * 0.9) - labelSize / 2 - labelSize * 0.1,
                               width: r.width, height: labelSize * 1.2)
        LabelPainter.draw(text, in: labelRect, size: labelSize, alpha: 0.4, style: style)
    }

    static func iconSide(zone r: CGRect) -> Double { (min(r.width, r.height) * 0.14).clamped(to: 24...48) }

    /// The `+N` pill under the deck: dark capsule, thin light border, label white.
    static func drawMore(_ text: String, in r: CGRect, style: OverlayStyle) {
        let pill = NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2)
        NSColor(white: 0.10, alpha: 0.85 * style.labelAlpha).setFill()
        pill.fill()
        pill.lineWidth = 0.75 * style.borderScale
        NSColor(white: style.labelWhite, alpha: 0.45 * style.labelAlpha).setStroke()
        pill.stroke()
        LabelPainter.draw(text, in: r, size: r.height * 0.6, style: style)
    }
}

/// Window picker card (§17.3): rounded 12 pt dark translucent card (`cardAlpha`), the window preview behind when
/// there is one, the app icon (64 pt, smaller on small cards) centred above a one-line title truncated at its end,
/// the label badge at the card's top centre; a card without a label is drawn at 0.4 alpha.
enum PickerCardStyle {
    static let corner = 12.0
    static let iconSide = 64.0
    static let unlabeledAlpha = PickerCardView.unlabeledAlpha
    static let inset = 10.0

    static func iconSide(card r: CGRect) -> Double { min(iconSide, r.height * 0.4, r.width * 0.5) }
    static func titleSize(card r: CGRect) -> Double { (min(r.width, r.height) * 0.07).clamped(to: 11...15) }
    static func badgeSide(card r: CGRect) -> Double { (min(r.width, r.height) * 0.22).clamped(to: 28...56) }
    /// Badge square at the top centre, inside the card.
    static func badgeRect(card r: CGRect) -> CGRect {
        let side = badgeSide(card: r)
        return CGRect(x: r.midX - side / 2, y: r.minY + min(inset, r.height * 0.06), width: side, height: side)
    }
    /// Icon square and one-line title rect (flipped, card-local). Without a preview the icon + title block is
    /// centred; with one it sits at the bottom, over a dark strip, so the preview stays visible.
    static func layout(card r: CGRect, titleHeight: Double, hasPreview: Bool) -> (icon: CGRect, title: CGRect) {
        let icon = iconSide(card: r), spacing = 6.0
        let titleRect: CGRect
        let iconRect: CGRect
        if hasPreview {
            // Task 5 review: the full-size icon (64 pt) with the title at the bottom, both over a dark strip
            titleRect = CGRect(x: r.minX + inset, y: r.maxY - inset - titleHeight, width: r.width - 2 * inset, height: titleHeight)
            iconRect = CGRect(x: r.midX - icon / 2, y: titleRect.minY - spacing - icon, width: icon, height: icon)
        } else {
            let block = icon + spacing + titleHeight
            let top = max(r.midY - block / 2, badgeRect(card: r).maxY + 4)
            iconRect = CGRect(x: r.midX - icon / 2, y: top, width: icon, height: icon)
            titleRect = CGRect(x: r.minX + inset, y: iconRect.maxY + spacing, width: r.width - 2 * inset, height: titleHeight)
        }
        return (iconRect, titleRect)
    }

    /// Draws `card` into `r` (flipped NSGraphicsContext, card-local).
    static func draw(_ card: PickerCardView, in r: CGRect, style: OverlayStyle) {
        let shape = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: corner, yRadius: corner)
        if card.solid {
            NSColor(white: 0.12, alpha: 0.94).setFill()  // §17.8 deck: the cards behind must not show through
        } else {
            NSColor(white: 0, alpha: style.cardAlpha).setFill()
        }
        shape.fill()
        let titleFont = NSFont.systemFont(ofSize: titleSize(card: r), weight: .medium)
        let titleHeight = ceil(titleFont.ascender - titleFont.descender + titleFont.leading) + 2
        let parts = layout(card: r, titleHeight: titleHeight, hasPreview: card.preview != nil)
        if let preview = card.preview {
            NSGraphicsContext.saveGraphicsState()
            shape.addClip()
            NSImage(cgImage: preview, size: .zero).draw(in: r, from: .zero, operation: .sourceOver, fraction: 1,
                                                        respectFlipped: true, hints: nil)
            // dark strip under the icon and the title so both read over any window content (bright pages included)
            let top = parts.icon.minY - inset / 2
            NSColor(white: 0, alpha: 0.6).setFill()
            NSBezierPath(rect: CGRect(x: r.minX, y: top, width: r.width, height: r.maxY - top)).fill()
            NSGraphicsContext.restoreGraphicsState()
        }
        if card.highlighted {
            // §17.8: a picked card / the deck's head — the cursor ring's family (§16.13), a bright heavier border
            let w = 3 * style.borderScale
            let ring = NSBezierPath(roundedRect: r.insetBy(dx: w / 2, dy: w / 2), xRadius: corner, yRadius: corner)
            ring.lineWidth = w
            NSColor(white: style.labelWhite, alpha: 0.95 * style.labelAlpha).setStroke()
            ring.stroke()
        } else {
            shape.lineWidth = 1 * style.borderScale
            NSColor(white: style.labelWhite, alpha: 0.28 * style.labelAlpha).setStroke()
            shape.stroke()
        }
        if let icon = card.icon {
            NSImage(cgImage: icon, size: .zero).draw(in: parts.icon, from: .zero, operation: .sourceOver, fraction: 1,
                                                     respectFlipped: true, hints: nil)
        }
        drawTitle(card.title, in: parts.title, font: titleFont, style: style)
        if let label = card.label {
            let b = badgeRect(card: r)
            LabelPainter.badge(label, center: CGPoint(x: b.midX, y: b.midY), side: b.width, style: style)
        }
        if let order = card.order { drawOrder(order, in: orderRect(card: r), style: style) }
    }

    /// §17.8 selection order badge: a circle at the card's top right corner, inside the card.
    static func orderRect(card r: CGRect) -> CGRect {
        let side = badgeSide(card: r) * 0.8
        let m = min(inset, r.height * 0.06)
        return CGRect(x: r.maxX - m - side, y: r.minY + m, width: side, height: side)
    }

    /// A bright circle (label white) with the number in dark gray: reads as "picked", unlike the dark label badge.
    static func drawOrder(_ n: Int, in r: CGRect, style: OverlayStyle) {
        let circle = NSBezierPath(ovalIn: r)
        NSColor(white: style.labelWhite, alpha: 0.95 * style.labelAlpha).setFill()
        circle.fill()
        let text = NSAttributedString(string: "\(n)", attributes: [
            .font: NSFont.systemFont(ofSize: r.height * 0.56, weight: .bold),
            .foregroundColor: NSColor(white: 0.12, alpha: 1),
        ])
        let size = text.size()
        text.draw(at: CGPoint(x: r.midX - size.width / 2, y: r.midY - size.height / 2))
    }

    /// One line, centred, truncated at the end, label white at `label_alpha` with a soft shadow.
    private static func drawTitle(_ title: String, in r: CGRect, font: NSFont, style: OverlayStyle) {
        guard r.width > 4 else { return }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail
        let shadow = NSShadow()
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.shadowBlurRadius = 2
        shadow.shadowColor = NSColor(white: 0, alpha: 0.8)
        let text = NSAttributedString(string: title, attributes: [
            .font: font, .foregroundColor: NSColor(white: style.labelWhite, alpha: 0.95 * style.labelAlpha),
            .paragraphStyle: paragraph, .shadow: shadow,
        ])
        text.draw(with: r, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}

/// §20.2 stage A look over a Mission Control thumbnail: the §16.6a label badge at its centre (the replica card's badge
/// size), a picked thumbnail's border and order circle as on the replica cards (§17.8); a dimmed badge at 40 %.
enum MissionControlBadgeStyle {
    static let dimmedAlpha = PickerCardView.unlabeledAlpha
    static let corner = 10.0

    /// `r`: the thumbnail, display-local (flipped).
    static func draw(_ b: MCBadgeView, in r: CGRect, style: OverlayStyle) {
        if b.highlighted {
            let w = 3 * style.borderScale
            let ring = NSBezierPath(roundedRect: r.insetBy(dx: -w / 2, dy: -w / 2), xRadius: corner, yRadius: corner)
            ring.lineWidth = w
            NSColor(white: style.labelWhite, alpha: 0.95 * style.labelAlpha).setStroke()
            ring.stroke()
        }
        if let label = b.label {
            let side = PickerCardStyle.badgeSide(card: r)
            let ctx = NSGraphicsContext.current?.cgContext
            ctx?.saveGState()
            if b.dimmed { ctx?.setAlpha(dimmedAlpha) }
            ctx?.beginTransparencyLayer(auxiliaryInfo: nil)
            LabelPainter.badge(label, center: CGPoint(x: r.midX, y: r.midY), side: side, style: style)
            ctx?.endTransparencyLayer()
            ctx?.restoreGState()
        }
        if let order = b.order { PickerCardStyle.drawOrder(order, in: PickerCardStyle.orderRect(card: r), style: style) }
    }
}

/// One picker card's layer: draws `PickerCardStyle` into its bounds; the host view springs its position and
/// scale from the window's frame (§17.3).
final class PickerCardLayer: CALayer {
    var card: PickerCardView? { didSet { if card != oldValue { setNeedsDisplay() } } }
    var overlayStyle = OverlayStyle(configuration: .defaults)

    override init() { super.init(); needsDisplayOnBoundsChange = true }
    override init(layer: Any) {
        super.init(layer: layer)
        if let other = layer as? PickerCardLayer { card = other.card; overlayStyle = other.overlayStyle }
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(in ctx: CGContext) {
        guard let card else { return }
        ctx.saveGState()
        ctx.translateBy(x: 0, y: bounds.height)
        ctx.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        PickerCardStyle.draw(card, in: bounds, style: overlayStyle)
        NSGraphicsContext.restoreGraphicsState()
        ctx.restoreGState()
    }
}

extension Double {
    func clamped(to r: ClosedRange<Double>) -> Double { Swift.min(Swift.max(self, r.lowerBound), r.upperBound) }
}

/// §30.10: draws the hotswap glow for the glow layer (display-local, y down like the label layer).
final class HotswapGlowPainter: NSObject, CALayerDelegate {
    var scale = 1.0
    func action(for layer: CALayer, forKey event: String) -> CAAction? { NSNull() }
    func draw(_ layer: CALayer, in ctx: CGContext) {
        let bounds = layer.bounds
        ctx.saveGState()
        ctx.translateBy(x: 0, y: bounds.height)
        ctx.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        HotswapStyle.frame(bounds, scale: scale)
        NSGraphicsContext.restoreGraphicsState()
        ctx.restoreGState()
    }
}
