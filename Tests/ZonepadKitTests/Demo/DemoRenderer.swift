import AppKit
import QuartzCore
import ZonepadCore
@testable import ZonepadKit

/// One key press for the keycap strip: the caps (modifiers first) and when it went down and up.
struct DemoKeyPress {
    let caps: [String]
    let down: Millis
    let up: Millis

    static func caps(_ key: PhysicalKey, _ mods: Modifiers) -> [String] {
        var caps: [String] = []
        if mods.contains(.control) { caps.append("⌃") }
        if mods.contains(.option) { caps.append("⌥") }
        if mods.contains(.shift) { caps.append("⇧") }
        if mods.contains(.command) { caps.append("⌘") }
        switch key {
        case .tab: caps.append("⇥")
        case .escape: caps.append("esc")
        case .space: caps.append("space")
        case .returnKey: caps.append("↩")
        case .grave: caps.append("`")
        case .left: caps.append("←")
        case .right: caps.append("→")
        case .up: caps.append("↑")
        case .down: caps.append("↓")
        default: caps.append(key.name.uppercased())  // printed as on the keycap (`l` would read as `I` or `1`)
        }
        return caps
    }

    /// Key downs of `events` with their matching key ups (still down at the end = up at `end`).
    static func presses(_ events: [InputEvent], end: Millis) -> [DemoKeyPress] {
        var out: [DemoKeyPress] = []
        for (i, e) in events.enumerated() {
            guard case .keyDown(let s, let t) = e else { continue }
            let up = events[(i + 1)...].first { if case .keyUp(s.key, _) = $0 { return true }; return false }?.at ?? end
            out.append(DemoKeyPress(caps: caps(s.key, s.modifiers), down: t, up: up))
        }
        return out
    }
}

/// spec §28.1: draws a recorded scene — a plain gradient desktop with a menu bar, the window boxes, the real preview
/// plate (`PlateLayer`) and the real overlay (`OverlayHostView`, as `OverlayController` lays it on each display), and
/// the keycap strip under it — 800 px wide.
enum DemoRenderer {
    static let width = 800
    static let stripHeight = 64

    /// One picture per 1 / `fps` s over the scene.
    static func frames(_ run: DemoRun, fps: Int) -> [CGImage] {
        let presses = DemoKeyPress.presses(run.scene.events, end: run.duration)
        let count = run.duration * fps / 1000
        return (0...count).map { k in frame(run, at: Millis(k) * 1000 / Millis(fps), presses: presses) }
    }

    static func frame(_ run: DemoRun, at t: Millis, presses: [DemoKeyPress]) -> CGImage {
        let scene = run.scene
        let canvas = Canvas(viewport: viewport(scene))
        let ctx = canvas.context()
        let snap = run.snapshot(at: t)
        for d in scene.displays { drawDesktop(d, canvas: canvas, ctx: ctx, menuIcon: d.id == scene.displays[0].id) }
        let focused = snap?.focused ?? scene.focused
        let order = scene.windows.filter { $0.id != focused } + scene.windows.filter { $0.id == focused }
        for w in order {
            let frame = snap?.frames[w.id] ?? w.frame
            drawWindow(title: w.title, kind: w.id, frame: canvas.rect(frame), active: w.id == focused, ctx: ctx)
        }
        for p in [run.plate] + run.extraPlates {  // §17.8: a batch's windows travel side by side
            if let plate = p.state(at: t) { drawPlate(plate.frame, opacity: plate.opacity, canvas: canvas, ctx: ctx) }
        }
        if let overlay = snap?.overlay {
            for d in scene.displays { drawOverlay(overlay, on: d, configuration: run.configuration, canvas: canvas, ctx: ctx) }
        }
        if scene.displays.count > 1 { for d in scene.displays { drawBezel(canvas.rect(d.frame), ctx: ctx) } }
        drawStrip(presses, at: t, width: canvas.width, ctx: ctx)
        return ctx.makeImage()!
    }

    // MARK: - canvas

    /// Every display of the scene (AX points).
    static func viewport(_ scene: DemoScene) -> Rect {
        let f = scene.displays.map(\.frame)
        let x0 = f.map(\.minX).min()!, y0 = f.map(\.minY).min()!
        return Rect(x: x0, y: y0, width: f.map(\.maxX).max()! - x0, height: f.map(\.maxY).max()! - y0)
    }

    /// AX points of `viewport` → output pixels (y up), the strip below.
    struct Canvas {
        let viewport: Rect
        var scale: Double { Double(DemoRenderer.width) / viewport.width }
        var width: Int { DemoRenderer.width }
        var sceneHeight: Int { Int((viewport.height * scale).rounded()) }
        var height: Int { sceneHeight + DemoRenderer.stripHeight }

        func rect(_ r: Rect) -> CGRect {
            CGRect(x: (r.x - viewport.x) * scale, y: Double(DemoRenderer.stripHeight) + (viewport.maxY - r.maxY) * scale,
                   width: r.width * scale, height: r.height * scale)
        }

        func context() -> CGContext {
            CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        }
    }

    static func rgb(_ hex: UInt32, _ alpha: Double = 1) -> CGColor {
        CGColor(srgbRed: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255,
                blue: Double(hex & 0xff) / 255, alpha: alpha)
    }

    /// Draws AppKit text and images into `ctx`.
    static func withAppKit(_ ctx: CGContext, _ body: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        body()
        NSGraphicsContext.restoreGraphicsState()
    }

    static func text(_ s: String, size: Double, weight: NSFont.Weight = .semibold, color: NSColor, centredIn r: CGRect,
                     ctx: CGContext) {
        withAppKit(ctx) {
            let a = NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight),
                                                                .foregroundColor: color])
            let b = a.size()
            a.draw(at: CGPoint(x: r.midX - b.width / 2, y: r.midY - b.height / 2))
        }
    }

    // MARK: - desktop

    static func drawDesktop(_ d: DisplayInfo, canvas: Canvas, ctx: CGContext, menuIcon: Bool, mode: WindowMode = .normal) {
        let r = canvas.rect(d.frame)
        ctx.saveGState()
        ctx.clip(to: r)
        let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [rgb(0x34507a), rgb(0x5a4a78)] as CFArray,
                           locations: [0, 1])!
        ctx.drawLinearGradient(g, start: CGPoint(x: r.minX, y: r.maxY), end: CGPoint(x: r.maxX, y: r.minY), options: [])
        let bar = canvas.rect(Rect(x: d.frame.x, y: d.frame.y, width: d.frame.width, height: d.visibleFrame.y - d.frame.y))
        ctx.setFillColor(rgb(0xffffff, 0.22))
        ctx.fill(bar)
        if menuIcon, bar.height >= 12 { drawMenuIcon(in: bar, mode: mode, ctx: ctx) }
        ctx.restoreGState()
    }

    /// zonepad's own menu bar icon for `mode` (§23.5: normal, magnet badge, lock), white, near the right end of the bar.
    static func drawMenuIcon(in bar: CGRect, mode: WindowMode = .normal, ctx: CGContext) {
        guard let image = MenuBarIcon.for(status: AppStatus(trusted: true, secureInput: false, configError: nil), mode: mode)
            .image() else { return }
        let side = bar.height * 0.72
        let r = CGRect(x: bar.maxX - side * 3.2, y: bar.midY - side / 2, width: side, height: side)
        withAppKit(ctx) {
            let tinted = NSImage(size: image.size, flipped: false) { box in
                image.draw(in: box)
                NSColor.white.set()
                box.fill(using: .sourceAtop)
                return true
            }
            tinted.draw(in: r)
        }
    }

    static func drawBezel(_ r: CGRect, ctx: CGContext) {
        ctx.setStrokeColor(rgb(0x0b0c10))
        ctx.setLineWidth(3)
        ctx.stroke(r.insetBy(dx: 1.5, dy: 1.5))
    }

    // MARK: - windows (boxes with a name only — no real app, content or logo)

    static func drawWindow(title: String, kind: Int, frame r: CGRect, active: Bool, ctx: CGContext) {
        let radius = min(10, r.width / 30 + 4)
        let path = CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
        ctx.saveGState()
        if active { ctx.setShadow(offset: CGSize(width: 0, height: -4), blur: 18, color: rgb(0x000000, 0.55)) }
        ctx.addPath(path)
        ctx.setFillColor(kind == DemoScene.terminal ? rgb(0x15181d) : rgb(0x23272f))
        ctx.fillPath()
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        let barHeight = max(18, r.height * 0.045)
        let bar = CGRect(x: r.minX, y: r.maxY - barHeight, width: r.width, height: barHeight)
        ctx.setFillColor(rgb(0x30353f))
        ctx.fill(bar)
        drawPlaceholder(kind: kind, body: CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height - barHeight), ctx: ctx)
        if !active {
            ctx.setFillColor(rgb(0x000000, 0.42))
            ctx.fill(r)
        }
        ctx.restoreGState()
        text(title, size: max(11, barHeight * 0.55), color: NSColor(white: 1, alpha: active ? 0.92 : 0.55), centredIn: bar, ctx: ctx)
        ctx.addPath(path)
        ctx.setStrokeColor(rgb(0xffffff, active ? 0.28 : 0.12))
        ctx.setLineWidth(1)
        ctx.strokePath()
    }

    /// Grey bars that only suggest each kind of window (no text).
    static func drawPlaceholder(kind: Int, body b: CGRect, ctx: CGContext) {
        let pad = max(6, b.width * 0.04), line = max(3, b.height * 0.028), gap = line * 1.25
        var y = b.maxY - pad - line
        func bar(_ x: Double, _ w: Double, _ c: CGColor) {
            let r = CGRect(x: b.minX + pad + x * (b.width - 2 * pad), y: y, width: w * (b.width - 2 * pad), height: line)
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: line / 2, cornerHeight: line / 2, transform: nil))
            ctx.setFillColor(c)
            ctx.fillPath()
        }
        switch kind {
        case DemoScene.browser:
            bar(0.15, 0.7, rgb(0xffffff, 0.14))  // the address field
            y -= gap * 2.2
            let block = CGRect(x: b.minX + pad, y: y - b.height * 0.28, width: b.width - 2 * pad, height: b.height * 0.28)
            ctx.setFillColor(rgb(0x6f8fbf, 0.28))
            ctx.fill(block)
            y = block.minY - gap * 1.6
            for w in [0.9, 0.75, 0.82, 0.6, 0.85, 0.7] where y > b.minY + pad { bar(0, w, rgb(0xffffff, 0.12)); y -= gap * 1.4 }
        case DemoScene.terminal:
            for w in [0.35, 0.62, 0.5, 0.28, 0.7, 0.44, 0.2] where y > b.minY + pad { bar(0, w, rgb(0x7fd18b, 0.45)); y -= gap * 1.4 }
        default:
            let colours: [UInt32] = [0xc792ea, 0x82aaff, 0xffcb6b, 0x89ddff, 0xf78c6c, 0xc3e88d]
            var i = 0
            for (x, w) in [(0.0, 0.42), (0.06, 0.55), (0.06, 0.34), (0.12, 0.48), (0.12, 0.3), (0.06, 0.2), (0.0, 0.12),
                           (0.0, 0.5), (0.06, 0.62), (0.06, 0.4)] where y > b.minY + pad {
                bar(x, w, rgb(colours[i % colours.count], 0.55))
                y -= gap * 1.4; i += 1
            }
        }
    }

    // MARK: - zonepad's own pictures

    /// The real plate layer (§5.4 · §5.10) at `frame`.
    static func drawPlate(_ frame: Rect, opacity: Double, canvas: Canvas, ctx: CGContext) {
        let r = canvas.rect(frame)
        let layer = PlateLayer()
        layer.move(from: nil, to: CGRect(x: 0, y: 0, width: frame.width, height: frame.height), spring: nil)
        layer.opacity = Float(opacity)
        ctx.saveGState()
        ctx.translateBy(x: r.minX, y: r.minY)
        ctx.scaleBy(x: canvas.scale, y: canvas.scale)
        ctx.setAlpha(opacity)
        layer.render(in: ctx)
        ctx.restoreGState()
    }

    /// The real overlay panel content for display `d`, as `OverlayController.render` applies it (Reduce Motion, so
    /// the picture is the settled one).
    static func drawOverlay(_ scene: OverlayScene, on d: DisplayInfo, configuration: ZonepadConfiguration, canvas: Canvas,
                            ctx: CGContext) {
        let view = OverlayHostView(frame: NSRect(x: 0, y: 0, width: d.frame.width, height: d.frame.height))
        view.apply(scene: scene, displayID: d.id, displayFrame: d.frame, style: OverlayStyle(configuration: configuration),
                   appearing: true, reduceMotion: true, settling: 0, scale: 2)
        view.displayNow()
        let r = canvas.rect(d.frame)
        ctx.saveGState()
        ctx.clip(to: r)
        ctx.translateBy(x: r.minX, y: r.minY)
        ctx.scaleBy(x: canvas.scale, y: canvas.scale)
        view.layer?.render(in: ctx)
        ctx.restoreGState()
    }

    // MARK: - keycap strip

    static func drawStrip(_ presses: [DemoKeyPress], at t: Millis, width: Int, ctx: CGContext) {
        let h = Double(stripHeight)
        ctx.setFillColor(rgb(0x14161b))
        ctx.fill(CGRect(x: 0, y: 0, width: Double(width), height: h))
        ctx.setFillColor(rgb(0xffffff, 0.08))
        ctx.fill(CGRect(x: 0, y: h - 1, width: Double(width), height: 1))
        let shown = presses.filter { $0.down <= t }
        guard !shown.isEmpty else { return }
        let capH = 34.0, font = 17.0, gapIn = 5.0, sep = 26.0
        func capFont(_ s: String) -> NSFont { NSFont.systemFont(ofSize: font, weight: .semibold) }
        func capWidth(_ s: String) -> Double {
            max(capH, NSAttributedString(string: s, attributes: [.font: capFont(s)]).size().width + 20)
        }
        func itemWidth(_ p: DemoKeyPress) -> Double {
            p.caps.map(capWidth).reduce(0, +) + gapIn * Double(p.caps.count - 1)
        }
        // keep the latest presses that fit
        var items: [DemoKeyPress] = []
        var total = 0.0
        for p in shown.reversed() {
            let w = itemWidth(p) + (items.isEmpty ? 0 : sep)
            if total + w > Double(width) - 40 { break }
            items.insert(p, at: 0); total += w
        }
        var x = (Double(width) - total) / 2
        let y = (h - capH) / 2
        let latest = shown.last!.down
        for (i, p) in items.enumerated() {
            if i > 0 {
                let together = items[i - 1].up > p.down  // pressed while the previous one is held
                text(together ? "+" : "→", size: 16, weight: .regular, color: NSColor(white: 1, alpha: 0.45),
                     centredIn: CGRect(x: x, y: y, width: sep, height: capH), ctx: ctx)
                x += sep
            }
            let held = p.down <= t && t < p.up
            let recent = held || p.down == latest || p.up > latest  // the last press, with any key held with it
            for cap in p.caps {
                let w = capWidth(cap)
                let r = CGRect(x: x, y: y, width: w, height: capH)
                let path = CGPath(roundedRect: r, cornerWidth: 7, cornerHeight: 7, transform: nil)
                ctx.addPath(path)
                ctx.setFillColor(held ? rgb(0x3d7bf5) : rgb(0xffffff, recent ? 0.16 : 0.07))
                ctx.fillPath()
                ctx.addPath(path)
                ctx.setStrokeColor(rgb(0xffffff, held ? 0.55 : (recent ? 0.35 : 0.14)))
                ctx.setLineWidth(1)
                ctx.strokePath()
                withAppKit(ctx) {
                    let a = NSAttributedString(string: cap, attributes: [
                        .font: capFont(cap), .foregroundColor: NSColor(white: 1, alpha: recent ? 1 : 0.5)])
                    let b = a.size()
                    a.draw(at: CGPoint(x: r.midX - b.width / 2, y: r.midY - b.height / 2))
                }
                x += w + gapIn
            }
            x -= gapIn
        }
    }
}
