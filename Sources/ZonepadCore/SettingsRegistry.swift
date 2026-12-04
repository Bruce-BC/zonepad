/// spec §24.4 ZP-88: the settings registry — one entry per `config.toml` key: table, key, type, default, range, the
/// settings window tab, the field title and a one-line help. The settings window draws its fields from it, the MANUAL
/// settings table is generated from it, and the default is the parser's own (read from `ZonepadConfiguration.defaults`
/// through the same accessor the window shows). A test checks registry ⇔ `ConfigurationLoader.knownKeys` ⇔ fields.
///
/// Rule for every later task: a new option lands with its registry entry, its settings field and its MANUAL line in
/// the same commit (the tests fail otherwise).

/// The settings window tabs (§24.1), in order: `cmd+1` … `cmd+8`.
public enum SettingsTab: String, CaseIterable, Sendable {
    case general, keys, layouts, windowModes = "window_modes", monitors, appearance, advanced, support
}

/// A field's value as the window shows and edits it.
public enum SettingValue: Equatable, Sendable {
    case bool(Bool)
    case int(Int)
    case double(Double)
    /// A choice, a chord (`alt+tab`), a key name (`space`), free text; `""` = off for the optional chords and keys.
    case text(String)
    /// Favourites (`1.3.12`), reserved chords, the four session focus keys, the preset slots config.toml sets.
    case list([String])
}

public enum SettingKind: Equatable, Sendable {
    case bool
    /// The window steps by `step` inside `range` (the parser may accept more; the value read is shown as is).
    case int(ClosedRange<Int>, step: Int)
    case double(ClosedRange<Double>, step: Double)
    case choice([String])
    /// A global chord (ctrl, alt or cmd + key), recorded. `optional`: `""` turns it off.
    case chord(optional: Bool)
    /// One key inside a session (no modifier), recorded. `optional`: `""` turns it off.
    case key(optional: Bool)
    /// `count` keys recorded one after another (west, south, north, east).
    case keyList(count: Int)
    /// Typed text (labels, `owner/name`).
    case text
    /// Chords typed as a list (`ctrl+a, cmd+space`).
    case chordList
    /// Zone addresses, a list moved and deleted by keyboard (favourites).
    case addressList
    /// `[monitors] order`: `custom` (the order list) or a fixed rule; a UUID array written by hand shows as `uuids`.
    case monitorOrder
    /// `[presets.<key>]` tables: the splits are edited in `layouts.toml` (the Layouts tab); a slot config.toml sets is
    /// shown locked, and the window can remove that table.
    case presetTables
    /// An old name read for compatibility (`[multi] key`): no field of its own; writing `of` removes it.
    case alias(of: String)
}

public struct SettingEntry: Sendable {
    public let table: String?
    public let key: String
    public let kind: SettingKind
    /// nil = no field of its own (an alias).
    public let tab: SettingsTab?
    /// English: the MANUAL table and the table's `en` column (§24.5 — Korean beside it in `Strings.swift`).
    public let englishTitle: String
    public let englishHelp: String
    private let read: @Sendable (ZonepadConfiguration) -> SettingValue

    init(_ table: String?, _ key: String, _ kind: SettingKind, _ tab: SettingsTab?, _ title: String, _ help: String,
         _ read: @escaping @Sendable (ZonepadConfiguration) -> SettingValue) {
        self.table = table; self.key = key; self.kind = kind; self.tab = tab; self.englishTitle = title; self.englishHelp = help
        self.read = read
    }

    /// `table.key` (`prefix` at the root, `presets.*` for the preset tables).
    public var id: String { (table.map { $0 + "." } ?? "") + key }

    /// §24.5 ZP-89: the field's title and help in the language in effect (the string table's `setting.<id>.*`).
    public var title: String { L10n.t("setting.\(id).title") }
    public var help: String { L10n.t("setting.\(id).help") }

    /// The value in effect in `configuration`.
    public func value(in configuration: ZonepadConfiguration) -> SettingValue { read(configuration) }

    /// The parser's default.
    public var defaultValue: SettingValue { read(.defaults) }

    /// The TOML literal of `value`, nil = the key's line is removed (the value is the default, `custom`, or empty).
    public func literal(for value: SettingValue) -> String? {
        guard let text = Self.literal(value, kind: kind) else { return nil }
        if let d = Self.literal(defaultValue, kind: kind), d == text { return nil }
        if case .monitorOrder = kind, value == .text("custom") { return nil }
        return text
    }

    private static func literal(_ value: SettingValue, kind: SettingKind) -> String? {
        switch (kind, value) {
        case (.presetTables, _), (.alias, _): return nil
        case (.monitorOrder, .text(let s)): return s == "uuids" ? nil : ConfigEditor.string(s)
        case (_, .bool(let b)): return b ? "true" : "false"
        case (_, .int(let n)): return String(n)
        case (_, .double(let d)): return ConfigEditor.number(d)
        case (_, .text(let s)): return ConfigEditor.string(s)
        case (_, .list(let l)): return ConfigEditor.array(l.map(ConfigEditor.string))
        }
    }

    /// The default as the MANUAL table shows it.
    public var defaultText: String {
        switch defaultValue {
        case .bool(let b): return b ? "true" : "false"
        case .int(let n): return String(n)
        case .double(let d): return ConfigEditor.number(d)
        case .text(let s): return s.isEmpty ? "(off)" : s
        case .list(let l): return l.isEmpty ? "(none)" : l.joined(separator: ", ")
        }
    }

    /// Range, choices or format for the MANUAL table.
    public var rangeText: String {
        switch kind {
        case .bool: return "true · false"
        case .int(let r, _): return "\(r.lowerBound)–\(r.upperBound)"
        case .double(let r, _): return "\(ConfigEditor.number(r.lowerBound))–\(ConfigEditor.number(r.upperBound))"
        case .choice(let c): return c.joined(separator: " · ")
        case .chord(let o): return "ctrl/alt/cmd + key" + (o ? " · \"\" = off" : "")
        case .key(let o): return "one key" + (o ? " · \"\" = off" : "")
        case .keyList(let n): return "\(n) keys"
        case .text: return "text"
        case .chordList: return "chords"
        case .addressList: return "zone addresses"
        case .monitorOrder: return "custom · left-to-right · top-to-bottom · UUID array"
        case .presetTables: return "name · grid · cols · rows"
        case .alias(let of): return "old name of \(of)"
        }
    }
}

public enum SettingsRegistry {
    /// Every key, in the order the window shows them inside a tab.
    public static let entries: [SettingEntry] = [
        // General
        SettingEntry(nil, "prefix", .chord(optional: false), .general, "Prefix",
                     "The chord that starts a zonepad session (shows the monitor numbers).") { .text($0.prefix.text) },
        SettingEntry("overlay", "show_on_prefix", .bool, .general, "Numbers on the first prefix",
                     "Off: the first prefix arms silently and a second one shows the numbers.") { .bool($0.showOnPrefix) },
        SettingEntry("wildcard", "enabled", .bool, .general, "Wildcard",
                     "First tab on the monitor numbers jumps to an empty monitor; preset tab falls back to its orientation default.") {
            .bool($0.wildcardEnabled)
        },
        SettingEntry("placement", "target_fullscreen", .choice(TargetFullScreenMode.allCases.map(\.rawValue)), .general,
                     "Full-screen app on the target", "exit: pop the full-screen app out and place · refuse: leave both as they are.") {
            .text($0.targetFullScreen.rawValue)
        },
        SettingEntry(nil, "gap", .double(0...40, step: 1), .general, "Gap",
                     "Points between placed windows and the screen edge.") { .double($0.gap) },
        SettingEntry(nil, "cursor_follows_focus", .bool, .general, "Cursor follows focus",
                     "The mouse pointer moves to the window zonepad focuses.") { .bool($0.cursorFollowsFocus) },
        SettingEntry(nil, "modal_timeout_ms", .int(500...30_000, step: 250), .general, "Session timeout (ms)",
                     "A session with no key for this long ends by itself.") { .int($0.modalTimeoutMs) },
        SettingEntry("look", "native", .bool, .general, "Label the real Mission Control",
                     "Off: the window picker always uses zonepad's own replica.") { .bool($0.lookNative) },
        SettingEntry("multi", "enabled", .bool, .general, "Multi-mapping",
                     "The multi key on the monitor numbers picks several windows to place one by one.") { .bool($0.multi.enabled) },
        SettingEntry("multi", "allow_same_zone", .bool, .general, "Multi: same zone twice",
                     "A zone already filled in this batch may take another window.") { .bool($0.multi.allowSameZone) },
        SettingEntry("multi", "visible_cards", .int(MultiSettings.visibleCardsRange, step: 1), .general, "Multi: cards shown",
                     "Cards in the right-edge deck; the rest show as +N.") { .int($0.multi.visibleCards) },
        SettingEntry("hotswap", "enabled", .bool, .general, "Monitor hotswap",
                     "Two monitor keys pressed together on the monitor numbers swap the two monitors' windows.") {
            .bool($0.hotswap.enabled)
        },
        SettingEntry("general", "language", .choice(Language.allCases.map(\.rawValue)), .general, "Language",
                     "Language of menus, overlay notes, notices and this window (CLI, doctor and logs stay English).") { .text($0.language.rawValue) },

        // Keys
        SettingEntry("focus_control", "prefix", .chord(optional: false), .keys, "Window picker",
                     "The chord that opens the window picker (focus-control).") { .text($0.focusControlPrefix.text) },
        SettingEntry("focus", "west", .chord(optional: true), .keys, "Focus west", "Global chord: focus the window to the west.") {
            .text($0.focus[.west]?.text ?? "")
        },
        SettingEntry("focus", "south", .chord(optional: true), .keys, "Focus south", "Global chord: focus the window below.") {
            .text($0.focus[.south]?.text ?? "")
        },
        SettingEntry("focus", "north", .chord(optional: true), .keys, "Focus north", "Global chord: focus the window above.") {
            .text($0.focus[.north]?.text ?? "")
        },
        SettingEntry("focus", "east", .chord(optional: true), .keys, "Focus east", "Global chord: focus the window to the east.") {
            .text($0.focus[.east]?.text ?? "")
        },
        SettingEntry("keys", "mode_cycle", .chord(optional: true), .keys, "Cycle window mode",
                     "Global chord: every monitor goes normal → magnet → locked.") { .text($0.keys.modeCycle?.text ?? "") },
        SettingEntry("keys", "confirm", .key(optional: false), .keys, "Confirm",
                     "Confirms inside a session, like return.") { .text($0.keys.confirm.name) },
        SettingEntry("keys", "multi", .key(optional: false), .keys, "Multi-mapping key",
                     "On the monitor numbers: open the multi picker.") { .text($0.keys.multi.name) },
        SettingEntry("keys", "order", .key(optional: false), .keys, "Monitor order key",
                     "On the monitor numbers: open the monitor order editor.") { .text($0.keys.order.name) },
        SettingEntry("keys", "split_editor", .key(optional: false), .keys, "Split editor key",
                     "On the preset screen: open the split editor.") { .text($0.keys.splitEditor.name) },
        SettingEntry("keys", "session_focus", .keyList(count: 4), .keys, "Session focus keys",
                     "On the monitor numbers: focus west, south, north, east (a s w d also work unless a key you set takes one).") { .list($0.keys.sessionFocus.map(\.name)) },
        SettingEntry("keys", "notice", .key(optional: true), .keys, "Notice answer key",
                     "On the monitor numbers: select a pending notice.") { .text($0.keys.notice?.name ?? "") },
        SettingEntry("keys", "unlock", .key(optional: true), .keys, "Unlock key",
                     "On the monitor numbers: release the window from the locked mode.") { .text($0.keys.unlock?.name ?? "") },
        SettingEntry("multi", "skip_key", .key(optional: false), .keys, "Multi: skip key",
                     "On the zone screen: drop the deck's top window.") { .text($0.multi.skipKey.name) },
        SettingEntry("multi", "finish_key", .key(optional: false), .keys, "Multi: finish key",
                     "On the zone or preset screen: move the windows placed so far, all at once, and end.") {
            .text($0.multi.finishKey.name)
        },
        SettingEntry("focus_control", "labels", .text, .keys, "Window labels",
                     "Label keys of the window picker and hints, front to back (1–20 distinct keys).") {
            .text($0.focusControlLabels.map(\.name).joined())
        },
        SettingEntry(nil, "reserved", .chordList, .keys, "Reserved chords",
                     "Chords doctor checks zonepad's own chords against.") { .list($0.reserved.map(\.text)) },
        SettingEntry("multi", "key", .alias(of: "keys.multi"), nil, "Multi-mapping key (old name)",
                     "Read for older files; the Keys tab writes keys.multi and removes this line.") { .text($0.keys.multi.name) },

        // Layouts
        SettingEntry("presets", "*", .presetTables, .layouts, "Splits",
                     "The 12 slots: edit, rename, copy or clear a split.") {
            .list(PresetKey.allCases.filter($0.presetsInConfigFile.contains).map(\.rawValue))
        },
        SettingEntry("favorites", "list", .addressList, .layouts, "Favourites",
                     "Zone addresses the grave key cycles through (monitor.preset.zones, e.g. 1.3.12).") {
            c in
            // §16.24 (Task 3j review I1): as config.toml writes them, so an untouched entry goes back verbatim (an old
            // digit address keeps its digits and its warning); the grid's letters only when no written form is kept
            if let written = c.favoriteTexts, written.count == c.favorites.count { return .list(written) }
            return .list(c.favorites.map { $0.text(using: c.presets[$0.preset]) })  // `2.q.1w`: the grid's letters
        },

        // Window modes
        SettingEntry("window_mode", "default", .choice(WindowMode.allCases.map(\.rawValue)), .windowModes, "Window mode",
                     "Every monitor: normal = move freely · magnet = snap to zones · locked = stay where placed.") {
            .text($0.windowMode.rawValue)
        },
        SettingEntry("pinning", "on_occupied", .choice(OccupiedPolicy.allCases.map(\.rawValue)), .windowModes,
                     "Placing onto a pinned zone", "swap: trade places · overlap: on top · block: refuse.") {
            .text($0.pinningOnOccupied.rawValue)
        },

        // Monitors
        SettingEntry("monitors", "order", .monitorOrder, .monitors, "Monitor numbers",
                     "custom: the order list below · left-to-right or top-to-bottom: fixed (the list is locked).") {
            guard $0.monitorOrderInConfigFile else { return .text("custom") }
            switch $0.monitorOrder {
            case .leftToRight: return .text("left-to-right")
            case .topToBottom: return .text("top-to-bottom")
            case .uuids: return .text("uuids")
            }
        },

        // Appearance
        SettingEntry("animation", "mode", .choice(["ghost", "live", "none"]), .appearance, "Animation",
                     "ghost: a plate travels · live: the window moves · none: at once.") { .text($0.animationMode.rawValue) },
        SettingEntry("animation", "duration_ms", .int(0...2_000, step: 25), .appearance, "Animation time (ms)",
                     "How long a move takes.") { .int($0.animationDurationMs) },
        SettingEntry("overlay", "dim", .double(0...1, step: 0.05), .appearance, "Dim",
                     "How much the rest of the screen darkens.") { .double($0.overlayDim) },
        SettingEntry("overlay", "label_white", .double(0...1, step: 0.02), .appearance, "Number white",
                     "How white the numbers are.") { .double($0.labelWhite) },
        SettingEntry("overlay", "label_alpha", .double(0.3...1, step: 0.05), .appearance, "Number opacity",
                     "Opacity of the numbers and labels.") { .double($0.labelAlpha) },
        SettingEntry("overlay", "outline_width", .double(0...10, step: 0.1), .appearance, "Number outline (%)",
                     "Outline width as a percentage of the font size; 0 = none.") { .double($0.outlineWidthPercent) },
        SettingEntry(nil, "overlay_delay_ms", .int(0...2_000, step: 10), .appearance, "Overlay delay (ms)",
                     "Wait before the numbers show; a session finished sooner shows nothing.") { .int($0.overlayDelayMs) },

        // Advanced
        SettingEntry("pinning", "enabled", .bool, .advanced, "Pin placed zones",
                     "Zones a placed window covers are locked for the next placements.") { .bool($0.pinningEnabled) },
        SettingEntry(nil, "merge_release_grace_ms", .int(0...500, step: 10), .advanced, "Merge release grace (ms)",
                     "Keys released within this time count as released together.") { .int($0.mergeReleaseGraceMs) },
        // §32 ZP-110: guessed tuning values (defaults = the [제안] values) sit here instead of waiting for a decision
        SettingEntry("hotswap", "chord_ms", .int(HotswapSettings.chordMsRange, step: 10), .advanced, "Hotswap: together within (ms)",
                     "The second monitor key counts as pressed together when it goes down this soon after the first.") {
            .int($0.hotswap.chordMs)
        },
        SettingEntry("hotswap", "release_ms", .int(HotswapSettings.releaseMsRange, step: 10), .advanced,
                     "Hotswap: let go together within (ms)",
                     "Both monitor keys let go within this time swap; a later release goes to the preset screen.") {
            .int($0.hotswap.releaseMs)
        },
        SettingEntry("hotswap", "fullscreen_timeout_ms", .int(HotswapSettings.fullScreenTimeoutMsRange, step: 250), .advanced,
                     "Hotswap: full-screen wait (ms)",
                     "How long a window may take to leave full screen before the hotswap gives up.") {
            .int($0.hotswap.fullScreenTimeoutMs)
        },
        SettingEntry("hotswap", "fullscreen_revealed", .choice(HotswapRevealed.allCases.map(\.rawValue)), .advanced,
                     "Hotswap: windows behind full screen",
                     "keep: windows that show once full screen ends stay · swap: they go too.") {
            .text($0.hotswap.revealed.rawValue)
        },
        SettingEntry("hotswap", "glow_strength", .double(HotswapSettings.glowStrengthRange, step: 0.05), .advanced,
                     "Hotswap: glow strength", "Peak opacity of the warm edge glow while two monitors are chosen.") {
            .double($0.hotswap.glowStrength)
        },
        SettingEntry("hotswap", "glow_fall_ms", .int(HotswapSettings.glowFallMsRange, step: 10), .advanced,
                     "Hotswap: glow fade-out (ms)", "How long the edge glow takes to go out.") { .int($0.hotswap.glowFallMs) },
        SettingEntry("animation", "plate_cover", .double(0...1, step: 0.05), .advanced, "Plate cover",
                     "Plate opacity while it hides a hotswap's windows landing.") { .double($0.plateCover) },
        SettingEntry("animation", "reveal_fade_ms", .int(0...500, step: 10), .advanced, "Reveal fade (ms)",
                     "How long the plates fade once a hotswap's windows are all set.") { .int($0.revealFadeMs) },
        SettingEntry("debug", "placement_trace", .bool, .advanced, "Placement trace",
                     "Log each placement's frames to ~/Library/Logs/Zonepad/placement.log (no titles).") { .bool($0.placementTrace) },
        SettingEntry("debug", "log_level", .choice(["info", "debug"]), .advanced, "Log level",
                     "debug: more lines in the app log.") { .text($0.logLevel == .debug ? "debug" : "info") },
        SettingEntry("report", "issues_repo", .text, .advanced, "Issue repository",
                     "owner/name of the GitHub repository bug reports open; empty = the guideline only.") { .text($0.reportIssuesRepo) },
    ]

    public static func entry(_ id: String) -> SettingEntry? { entries.first { $0.id == id } }

    /// The entries a tab shows, in order.
    public static func entries(in tab: SettingsTab) -> [SettingEntry] { entries.filter { $0.tab == tab } }

    /// The parser keys an entry stands for (`presets.*` covers the four keys of every preset table).
    public static func coveredKeys(_ e: SettingEntry) -> [String] {
        if case .presetTables = e.kind { return ["name", "grid", "cols", "rows"].map { "presets.*.\($0)" } }
        return [e.id]
    }

    /// The MANUAL settings table (markdown), generated from the entries.
    public static func manualTable() -> String {
        var lines = ["| key | tab | default | values | help |", "|---|---|---|---|---|"]
        for e in entries {
            let tab = e.tab?.rawValue ?? "—"
            lines.append("| `\(e.id)` | \(tab) | \(e.defaultText.replacingOccurrences(of: "|", with: "\\|")) | "
                         + "\(e.rangeText) | \(e.englishHelp.replacingOccurrences(of: "|", with: "\\|")) |")
        }
        return lines.joined(separator: "\n")
    }
}
