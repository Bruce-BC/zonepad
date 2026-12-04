import Foundation
import ZonepadCore
@testable import ZonepadKit

/// spec §28.1–28.2: one README demo — a fake desktop (displays), window boxes named only 「Editor」「Browser」
/// 「Terminal」 (no real app, logo or user data) and the key events typed, with their times. `DemoRecorder` plays the
/// events through the real `SessionController`; `DemoRenderer` draws what it recorded.
struct DemoScene {
    struct Window {
        let id: Int
        let title: String
        let frame: Rect
    }

    let name: String
    let displays: [DisplayInfo]
    /// Back to front; the focused window is drawn on top.
    let windows: [Window]
    let focused: Int
    /// Time-ordered (equal times keep their order).
    let events: [InputEvent]
    /// The GIF's length; the last picture holds until then.
    let duration: Millis
    /// The configuration the scene runs with (the defaults, or the defaults plus what the scene's feature needs).
    var configuration: ZonepadConfiguration = .defaults
    /// Placed through zonepad before the scene starts (so they are pinned, §12): window id → zone address.
    var placedBefore: [(id: Int, address: String)] = []

    static let editor = 1, browser = 2, terminal = 3

    /// The chords the scenes type — `DemoGIFTests` holds them to the defaults, so a changed default fails there.
    static let prefix = KeyChord(modifiers: .option, key: .tab)
    static let focusWest = KeyChord(modifiers: .option, key: .h)
    static let focusEast = KeyChord(modifiers: .option, key: .l)
    static let pickerChord = KeyChord(modifiers: .option, key: .grave)

    // MARK: - displays (AX coordinates; a 25 pt menu bar on each)

    static func display(_ id: String, x: Double, width: Double = 1440, height: Double = 900) -> DisplayInfo {
        DisplayInfo(id: id, frame: Rect(x: x, y: 0, width: width, height: height),
                    visibleFrame: Rect(x: x, y: 25, width: width, height: height - 25))
    }

    // MARK: - events

    static func chord(_ c: KeyChord, at t: Millis, hold: Millis = 140) -> [InputEvent] {
        var e: [InputEvent] = [.keyDown(KeyStroke(key: c.key, modifiers: c.modifiers), at: t), .keyUp(c.key, at: t + hold)]
        if !c.modifiers.isEmpty { e.append(.modifiers([], at: t + hold + 60)) }
        return e
    }

    static func tap(_ k: PhysicalKey, at t: Millis, hold: Millis = 140) -> [InputEvent] {
        [.keyDown(KeyStroke(key: k, modifiers: []), at: t), .keyUp(k, at: t + hold)]
    }

    static func sorted(_ groups: [[InputEvent]]) -> [InputEvent] {
        groups.flatMap { $0 }.enumerated().sorted { ($0.element.at, $0.offset) < ($1.element.at, $1.offset) }.map(\.element)
    }

    // MARK: - the scenes

    /// §28.2 `place.gif`: prefix → monitor `2` → 4-way split `3` → zone `q`: the editor goes to the bottom left of
    /// monitor 2.
    static let place = DemoScene(
        name: "place",
        displays: [display("A", x: 0), display("B", x: 1440)],
        windows: [
            Window(id: terminal, title: "Terminal", frame: Rect(x: 930, y: 330, width: 440, height: 470)),
            Window(id: browser, title: "Browser", frame: Rect(x: 2150, y: 80, width: 660, height: 420)),
            Window(id: editor, title: "Editor", frame: Rect(x: 130, y: 110, width: 860, height: 620)),
        ],
        focused: editor,
        events: sorted([
            chord(prefix, at: 700),
            tap(.digit2, at: 1_600),
            tap(.digit3, at: 2_500),
            tap(.q, at: 3_400, hold: 600),
        ]),
        duration: 5_400)

    /// §28.2 `merge.gif`: the 4-way split, `1` held, then `w` — the whole-screen preview — both released together:
    /// the editor fills the screen (diagonal merge, §16.24 ZP-98).
    static let merge = DemoScene(
        name: "merge",
        displays: [display("A", x: 0)],
        windows: [
            Window(id: terminal, title: "Terminal", frame: Rect(x: 940, y: 470, width: 440, height: 360)),
            Window(id: editor, title: "Editor", frame: Rect(x: 260, y: 150, width: 780, height: 540)),
        ],
        focused: editor,
        events: sorted([
            chord(prefix, at: 700),
            tap(.digit1, at: 1_500),
            tap(.digit3, at: 2_300),
            [.keyDown(KeyStroke(key: .digit1, modifiers: []), at: 3_100)],
            [.keyDown(KeyStroke(key: .w, modifiers: []), at: 3_800)],
            [.keyUp(.w, at: 4_600), .keyUp(.digit1, at: 4_600)],  // together: inside merge_release_grace_ms
        ]),
        duration: 5_900)

    /// §28.2 `focus.gif`: three windows side by side (thirds), focus moved with `alt+h` and `alt+l`.
    static let focus: DemoScene = {
        let d = display("A", x: 0)
        let grid = DefaultPresets.all[.a]!  // thirds
        func third(_ zone: Int) -> Rect {
            LayoutEngine.frame(for: grid.cells(of: zone)!, in: grid, usable: d.visibleFrame,
                               gap: ZonepadConfiguration.defaults.gap)
        }
        return DemoScene(
            name: "focus",
            displays: [d],
            windows: [
                Window(id: editor, title: "Editor", frame: third(1)),
                Window(id: browser, title: "Browser", frame: third(2)),
                Window(id: terminal, title: "Terminal", frame: third(3)),
            ],
            focused: browser,
            events: sorted([
                chord(focusWest, at: 900),
                chord(focusEast, at: 1_900),
                chord(focusEast, at: 2_900),
            ]),
            duration: 4_100)
    }()
}

// MARK: - the feature tour (README 「How it works」, one GIF per feature of the installed build)

extension DemoScene {
    static func hold(_ k: PhysicalKey, at t: Millis, mods: Modifiers = []) -> [InputEvent] {
        [.keyDown(KeyStroke(key: k, modifiers: mods), at: t)]
    }

    /// Three windows piled on monitor 1, Editor on top; labels follow the window order (top → bottom): 1 = Editor,
    /// 2 = Browser, 3 = Terminal.
    static func pile(x: Double = 0) -> [Window] {
        [
            Window(id: terminal, title: "Terminal", frame: Rect(x: x + 820, y: 420, width: 520, height: 400)),
            Window(id: browser, title: "Browser", frame: Rect(x: x + 470, y: 210, width: 700, height: 470)),
            Window(id: editor, title: "Editor", frame: Rect(x: x + 110, y: 90, width: 760, height: 560)),
        ]
    }

    /// §11.2 ZP-55 `multi.gif`: prefix → `g` (several windows at once) → labels `1` `2` `3` → `space` → monitor `2` →
    /// thirds `a` → zones `1` `2` `3`: each zone key gives the deck's head its place (nothing moves); after the last
    /// one the three windows move together (§17.8, 2026-12-03).
    static let multi = DemoScene(
        name: "multi",
        displays: [display("A", x: 0), display("B", x: 1440)],
        windows: pile(),
        focused: editor,
        events: sorted([
            chord(prefix, at: 600),
            tap(.g, at: 1_400),
            tap(.digit1, at: 2_200), tap(.digit2, at: 2_800), tap(.digit3, at: 3_400),
            tap(.space, at: 4_300),
            tap(.digit2, at: 5_200),
            tap(.a, at: 6_000),
            tap(.digit1, at: 7_000), tap(.digit2, at: 7_900), tap(.digit3, at: 8_800),
        ]),
        duration: 10_400,
        configuration: nativeOff)

    /// The window picker drawn as zonepad's own card grid — the real Mission Control (`[look] native`, default) cannot
    /// be drawn offscreen; the labels, keys and the rest of the flow are the same.
    static let nativeOff: ZonepadConfiguration = {
        var c = ZonepadConfiguration.defaults
        c.lookNative = false
        return c
    }()

    /// §11.1 ZP-40 `picker.gif`: ``alt+` `` → label `3` (Terminal, at the back) → monitor `1` → halves `2` → zone `2`.
    static let picker = DemoScene(
        name: "picker",
        displays: [display("A", x: 0)],
        windows: pile(),
        focused: editor,
        events: sorted([
            chord(pickerChord, at: 700),
            tap(.digit3, at: 1_800),
            tap(.digit1, at: 2_800),
            tap(.digit2, at: 3_600),
            tap(.digit2, at: 4_400),
        ]),
        duration: 6_000,
        configuration: nativeOff)

    /// §11 `hints.gif`: prefix → `f` (a label on every window) → `3`: the Terminal gets the focus, nothing moves.
    static let hints = DemoScene(
        name: "hints",
        displays: [display("A", x: 0)],
        windows: pile(),
        focused: editor,
        events: sorted([
            chord(prefix, at: 700),
            tap(.f, at: 1_600),
            tap(.digit3, at: 2_800),
        ]),
        duration: 4_200)

    /// The favourites of `favorites.gif`.
    static let favoriteList = ["1.2.1", "2.3.1w", "2.a.3"]

    /// §10 `favorites.gif`: prefix → `` ` `` (favourite 1 previewed) → `tab` → `tab` → `return`: favourite 3 placed.
    static let favorites: DemoScene = {
        var c = ZonepadConfiguration.defaults
        c.favorites = favoriteList.map { ZoneAddress.parse($0)! }
        return DemoScene(
            name: "favorites",
            displays: [display("A", x: 0), display("B", x: 1440)],
            windows: [
                Window(id: terminal, title: "Terminal", frame: Rect(x: 820, y: 420, width: 520, height: 400)),
                Window(id: editor, title: "Editor", frame: Rect(x: 130, y: 110, width: 760, height: 560)),
            ],
            focused: editor,
            events: sorted([
                chord(prefix, at: 700),
                tap(.grave, at: 1_600),
                tap(.tab, at: 2_700),
                tap(.tab, at: 3_800),
                tap(.returnKey, at: 4_900),
            ]),
            duration: 6_600,
            configuration: c)
    }()

    /// §9 + §5 `wildcard.gif`: hold `alt`, `tab` `tab` (the cursor jumps to the empty monitor 2), let go of `alt` → the
    /// preset screen marks the recent split with `⇥ tab` → `tab` → zone `1`.
    static let wildcard = DemoScene(
        name: "wildcard",
        displays: [display("A", x: 0), display("B", x: 1440)],
        windows: [
            Window(id: terminal, title: "Terminal", frame: Rect(x: 820, y: 420, width: 520, height: 400)),
            Window(id: editor, title: "Editor", frame: Rect(x: 130, y: 110, width: 760, height: 560)),
        ],
        focused: editor,
        events: sorted([
            hold(.tab, at: 700, mods: .option), [.keyUp(.tab, at: 840)],
            hold(.tab, at: 1_600, mods: .option), [.keyUp(.tab, at: 1_740)],
            [.modifiers([], at: 2_500)],
            tap(.tab, at: 3_500),
            tap(.digit1, at: 4_500),
        ]),
        duration: 6_200)

    /// §12 + §16.23 ZP-69 `swap.gif`: the Browser was placed in zone 1 (pinned, `⇄` on the zone screen); prefix → `1`
    /// → `3` → `1` puts the Editor there and the Browser takes the Editor's old place.
    static let swap = DemoScene(
        name: "swap",
        displays: [display("A", x: 0)],
        windows: [
            Window(id: browser, title: "Browser", frame: Rect(x: 300, y: 200, width: 700, height: 470)),
            Window(id: editor, title: "Editor", frame: Rect(x: 760, y: 330, width: 600, height: 470)),
        ],
        focused: editor,
        events: sorted([
            chord(prefix, at: 700),
            tap(.digit1, at: 1_500),
            tap(.digit3, at: 2_300),
            tap(.digit1, at: 3_600),
        ]),
        duration: 5_600,
        placedBefore: [(browser, "1.3.1")])

    /// §30 ZP-108 `hotswap.gif`: prefix → hold `1`, press `2` within 50 ms (⇄ under both numbers) → let both go: the
    /// windows of the two monitors trade places — the zoned Editor and Browser keep their zones, the Terminal keeps its
    /// place in proportion — all at once.
    static let hotswap = DemoScene(
        name: "hotswap",
        displays: [display("A", x: 0), display("B", x: 1440)],
        windows: [
            Window(id: terminal, title: "Terminal", frame: Rect(x: 2260, y: 380, width: 520, height: 420)),
            Window(id: browser, title: "Browser", frame: Rect(x: 1600, y: 120, width: 700, height: 500)),
            Window(id: editor, title: "Editor", frame: Rect(x: 130, y: 110, width: 760, height: 560)),
        ],
        focused: editor,
        events: sorted([
            chord(prefix, at: 700),
            hold(.digit1, at: 1_600), hold(.digit2, at: 1_630),
            [.keyUp(.digit1, at: 2_900), .keyUp(.digit2, at: 2_920)],
        ]),
        duration: 5_000,
        placedBefore: [(editor, "1.2.1"), (browser, "2.3.2")])

    /// §7 `esc.gif`: prefix → `1` → `3` → `esc` (back to the splits) → `esc` (back to the numbers) → `esc` (closed).
    static let esc = DemoScene(
        name: "esc",
        displays: [display("A", x: 0)],
        windows: [
            Window(id: terminal, title: "Terminal", frame: Rect(x: 820, y: 420, width: 520, height: 400)),
            Window(id: editor, title: "Editor", frame: Rect(x: 130, y: 110, width: 760, height: 560)),
        ],
        focused: editor,
        events: sorted([
            chord(prefix, at: 700),
            tap(.digit1, at: 1_500),
            tap(.digit3, at: 2_300),
            tap(.escape, at: 3_300),
            tap(.escape, at: 4_200),
            tap(.escape, at: 5_100),
        ]),
        duration: 6_200)

    /// §20 ZP-46 `split-editor.gif`: prefix → `1` → `t` (the slot card) → `z` (an empty slot) → `d` `d` (three
    /// columns) → `space` (zones as numbered) → `space` (widths) → `e` `e` `e` `e` (first column twice as wide) → `space`
    /// (saved, its zone screen) → `1`: the Editor fills the wide column.
    static let splitEditor = DemoScene(
        name: "split-editor",
        displays: [display("A", x: 0)],
        windows: [
            Window(id: terminal, title: "Terminal", frame: Rect(x: 820, y: 420, width: 520, height: 400)),
            Window(id: editor, title: "Editor", frame: Rect(x: 130, y: 110, width: 760, height: 560)),
        ],
        focused: editor,
        events: sorted([
            chord(prefix, at: 600),
            tap(.digit1, at: 1_300),
            tap(.t, at: 2_100),
            tap(.z, at: 2_900),
            tap(.d, at: 3_700), tap(.d, at: 4_300),
            tap(.space, at: 5_200),
            tap(.space, at: 6_200),
            tap(.e, at: 7_000), tap(.e, at: 7_400), tap(.e, at: 7_800), tap(.e, at: 8_200),
            tap(.space, at: 9_100),
            tap(.digit1, at: 10_100),
        ]),
        duration: 11_600)

    /// §20 ZP-47 `monitor-order.gif`: prefix → `r` (the order editor) → `2` → `1`: the right monitor is number 1 now,
    /// saved at the last press, and the monitor numbers come back in the new order → `esc`.
    static let monitorOrder = DemoScene(
        name: "monitor-order",
        displays: [display("A", x: 0), display("B", x: 1440)],
        windows: [
            Window(id: terminal, title: "Terminal", frame: Rect(x: 2200, y: 300, width: 520, height: 400)),
            Window(id: editor, title: "Editor", frame: Rect(x: 130, y: 110, width: 760, height: 560)),
        ],
        focused: editor,
        events: sorted([
            chord(prefix, at: 700),
            tap(.r, at: 1_600),
            tap(.digit2, at: 2_600),
            tap(.digit1, at: 3_500),
            tap(.escape, at: 5_000),
        ]),
        duration: 6_000)

    /// Every session scene of the README, in README order (`settings`, `modes`, `language` are `SettingsDemo`).
    static let tour: [DemoScene] = [place, merge, focus, multi, picker, hints, favorites, wildcard, swap, hotswap, esc,
                                    splitEditor, monitorOrder]
}
