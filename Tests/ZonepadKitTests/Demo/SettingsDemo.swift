import AppKit
import ZonepadCore
@testable import ZonepadKit

/// spec §28.2 `settings.gif`: zonepad's menu is open → `⌘,` opens the settings window → `tab` moves the focus →
/// a value changes by key → `esc` closes it. The window is the real one (`SettingsWindowController.render`, the
/// settings PNG path), driven through `SettingsModel.handle` — the window's own keyboard path — with no mouse cursor.
enum SettingsDemo {
    enum Step: Equatable {
        /// `⌘,` — the 「Settings…」 item's key equivalent in zonepad's menu.
        case open
        case key(PhysicalKey, Modifiers)
    }

    static let steps: [(at: Millis, step: Step)] = [
        (800, .open),
        (1_700, .key(.tab, [])),  // Numbers on the first prefix
        (2_400, .key(.tab, [])),  // Start at login
        (3_100, .key(.tab, [])),  // Wildcard
        (4_000, .key(.space, [])),  // Wildcard off
        (5_200, .key(.escape, [])),
    ]
    static let duration: Millis = 6_500
    /// The value the scene changes (`DemoGIFTests` checks it is the only one).
    static let field = "wildcard.enabled"

    /// A small desktop: the window and the menu fill most of it.
    static let display = DisplayInfo(id: "S", frame: Rect(x: 0, y: 0, width: 900, height: 770),
                                     visibleFrame: Rect(x: 0, y: 25, width: 900, height: 745))
    static let titleBar = 28.0
    static let window = Rect(x: 90, y: 62, width: SettingsWindowController.size.width,
                             height: titleBar + SettingsWindowController.size.height)

    struct State {
        let at: Millis
        let menuOpen: Bool
        /// nil = the window is closed.
        let picture: CGImage?
    }

    struct Run {
        let states: [State]
        let changed: [String]
        let closed: Bool
        let duration: Millis
        let presses: [DemoKeyPress]
    }

    static func run(render: Bool) throws -> Run {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zp-demo-settings-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let config = dir.appendingPathComponent("config.toml")
        try "# demo\nprefix = \"alt+tab\"\n".write(to: config, atomically: true, encoding: .utf8)
        var env = SettingsEnvironment()
        env.displays = { [display] }
        env.sponsorsURL = nil
        env.koFiURL = nil
        let model = SettingsModel(configURL: config, layoutsURL: dir.appendingPathComponent("layouts.toml"), environment: env)
        var open = false, closed = false
        model.onClose = { open = false; closed = true }
        let before = Dictionary(uniqueKeysWithValues: SettingsRegistry.entries.map { ($0.id, model.value($0.id)) })

        func picture() -> CGImage? {
            guard render, open else { return nil }
            return SettingsWindowController.render(model: model, appearance: .aqua)?.cgImage
        }
        var states = [State(at: 0, menuOpen: true, picture: nil)]
        for (t, step) in steps {
            switch step {
            case .open:
                model.refresh()
                model.select(tab: .general)
                open = true
            case .key(let k, let mods):
                model.handle(k, mods)
            }
            states.append(State(at: t, menuOpen: false, picture: picture()))
        }
        let changed = SettingsRegistry.entries.map(\.id).filter { model.value($0) != before[$0] }
        let presses = steps.map { t, step -> DemoKeyPress in
            switch step {
            case .open: return DemoKeyPress(caps: ["⌘", ","], down: t, up: t + 140)
            case .key(let k, let m): return DemoKeyPress(caps: DemoKeyPress.caps(k, m), down: t, up: t + 140)
            }
        }
        return Run(states: states, changed: changed, closed: closed && !open, duration: duration, presses: presses)
    }

    static func frames(fps: Int) throws -> [CGImage] {
        let run = try run(render: true)
        let canvas = DemoRenderer.Canvas(viewport: display.frame)
        let count = run.duration * fps / 1000
        return (0...count).map { k in
            let t = Millis(k) * 1000 / Millis(fps)
            let state = run.states.last { $0.at <= t } ?? run.states[0]
            let ctx = canvas.context()
            DemoRenderer.drawDesktop(display, canvas: canvas, ctx: ctx, menuIcon: true)
            if state.menuOpen { drawMenu(canvas: canvas, ctx: ctx) }
            if let picture = state.picture { drawWindow(picture, canvas: canvas, ctx: ctx) }
            DemoRenderer.drawStrip(run.presses, at: t, width: canvas.width, ctx: ctx)
            return ctx.makeImage()!
        }
    }

    // MARK: - drawing

    static func drawWindow(_ content: CGImage, canvas: DemoRenderer.Canvas, ctx: CGContext) {
        let outer = canvas.rect(window)
        let radius = 10 * canvas.scale
        let path = CGPath(roundedRect: outer, cornerWidth: radius, cornerHeight: radius, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 30, color: DemoRenderer.rgb(0x000000, 0.5))
        ctx.addPath(path)
        ctx.setFillColor(DemoRenderer.rgb(0xececec))
        ctx.fillPath()
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        let bar = CGRect(x: outer.minX, y: outer.maxY - titleBar * canvas.scale, width: outer.width, height: titleBar * canvas.scale)
        ctx.setFillColor(DemoRenderer.rgb(0xe6e6e6))
        ctx.fill(bar)
        ctx.setFillColor(DemoRenderer.rgb(0x000000, 0.12))
        ctx.fill(CGRect(x: bar.minX, y: bar.minY, width: bar.width, height: 1))
        ctx.interpolationQuality = .high
        ctx.draw(content, in: CGRect(x: outer.minX, y: outer.minY, width: outer.width, height: bar.minY - outer.minY))
        ctx.restoreGState()
        DemoRenderer.text(SettingsText.windowTitle, size: 13 * canvas.scale, color: NSColor(white: 0.15, alpha: 1),
                          centredIn: bar, ctx: ctx)
    }

    /// zonepad's menu bar menu as it opens (its real first items, from `MenuBarController`'s titles).
    static func drawMenu(canvas: DemoRenderer.Canvas, ctx: CGContext) {
        let s = canvas.scale
        let bar = canvas.rect(Rect(x: 0, y: 0, width: display.frame.width, height: display.visibleFrame.y))
        let rows: [(String, String?, Bool)] = [  // title, shortcut, enabled
            (MenuBarIcon.modeLine(.normal), nil, false),
            ("-", nil, false),
            (MenuBarController.settingsMenuTitle, "⌘,", true),
            (L10n.t("menu.reloadConfig"), nil, true),
            (L10n.t("menu.openConfig"), nil, true),
            (L10n.t("menu.startAtLogin"), nil, true),
        ]
        let rowH = 22 * s, sepH = 10 * s, width = 250 * s, pad = 6 * s
        let height = rows.reduce(2 * pad) { $0 + ($1.0 == "-" ? sepH : rowH) }
        let menu = CGRect(x: bar.maxX - width - 40 * s, y: bar.minY - height - 2, width: width, height: height)
        let path = CGPath(roundedRect: menu, cornerWidth: 8 * s, cornerHeight: 8 * s, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 20, color: DemoRenderer.rgb(0x000000, 0.45))
        ctx.addPath(path)
        ctx.setFillColor(DemoRenderer.rgb(0xf2f2f4, 0.97))
        ctx.fillPath()
        ctx.restoreGState()
        var y = menu.maxY - pad
        for (title, shortcut, enabled) in rows {
            if title == "-" {
                y -= sepH
                ctx.setFillColor(DemoRenderer.rgb(0x000000, 0.12))
                ctx.fill(CGRect(x: menu.minX + 10 * s, y: y + sepH / 2, width: menu.width - 20 * s, height: 1))
                continue
            }
            y -= rowH
            let row = CGRect(x: menu.minX + pad, y: y, width: menu.width - 2 * pad, height: rowH)
            let selected = shortcut != nil
            if selected {
                ctx.addPath(CGPath(roundedRect: row, cornerWidth: 5 * s, cornerHeight: 5 * s, transform: nil))
                ctx.setFillColor(DemoRenderer.rgb(0x3d7bf5))
                ctx.fillPath()
            }
            let colour = selected ? NSColor.white : NSColor(white: 0.1, alpha: enabled ? 1 : 0.45)
            DemoRenderer.withAppKit(ctx) {
                let font = NSFont.systemFont(ofSize: 13 * s)
                let a = NSAttributedString(string: title, attributes: [.font: font, .foregroundColor: colour])
                a.draw(at: CGPoint(x: row.minX + 10 * s, y: row.midY - a.size().height / 2))
                if let shortcut {
                    let b = NSAttributedString(string: shortcut, attributes: [.font: font, .foregroundColor: colour])
                    b.draw(at: CGPoint(x: row.maxX - 10 * s - b.size().width, y: row.midY - b.size().height / 2))
                }
            }
        }
    }
}
