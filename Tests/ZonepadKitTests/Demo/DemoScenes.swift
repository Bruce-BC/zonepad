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

    static let editor = 1, browser = 2, terminal = 3

    /// The chords the scenes type — `DemoGIFTests` holds them to the defaults, so a changed default fails there.
    static let prefix = KeyChord(modifiers: .option, key: .tab)
    static let focusWest = KeyChord(modifiers: .option, key: .h)
    static let focusEast = KeyChord(modifiers: .option, key: .l)

    // MARK: - displays (AX coordinates; a 25 pt menu bar on each)

    static func display(_ id: String, x: Double) -> DisplayInfo {
        DisplayInfo(id: id, frame: Rect(x: x, y: 0, width: 1440, height: 900),
                    visibleFrame: Rect(x: x, y: 25, width: 1440, height: 875))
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
