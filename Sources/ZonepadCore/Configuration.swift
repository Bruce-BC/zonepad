import Foundation
import TOMLDecoder

public enum MonitorOrder: Equatable, Sendable {
    case leftToRight
    case uuids([String])
    /// §16.18 ZP-47: top to bottom by `frame.minY`, equal top → left first.
    case topToBottom
}

/// §17.8 ZP-55 `[multi]`: multi-mapping — pick several windows, place them one by one from a deck.
public struct MultiSettings: Equatable, Sendable {
    /// `[multi] enabled`: `[keys] multi` on the monitor numbers opens the multi picker.
    public var enabled: Bool
    /// `[multi] skip_key`: physical key on the zone screen that drops the deck's head (default `x`).
    public var skipKey: PhysicalKey
    /// `[multi] finish_key` (2026-12-03): physical key on the zone and preset screens that moves the windows placed so
    /// far, all at once, and ends the batch (default `f`).
    public var finishKey: PhysicalKey
    /// `[multi] allow_same_zone`: a zone already filled in this batch may take another window.
    public var allowSameZone: Bool
    /// `[multi] visible_cards`: cards shown in the right-edge deck (1…8); the rest are a `+N` badge.
    public var visibleCards: Int
    public static let visibleCardsRange = 1...8
    public init(enabled: Bool = true, skipKey: PhysicalKey = .x, allowSameZone: Bool = false, visibleCards: Int = 5,
                finishKey: PhysicalKey = .f) {
        self.enabled = enabled; self.skipKey = skipKey; self.allowSameZone = allowSameZone
        self.visibleCards = visibleCards; self.finishKey = finishKey
    }
}

/// §30 ZP-108 `[hotswap]`: two monitor keys pressed together on the monitor numbers swap the two monitors' windows.
public struct HotswapSettings: Equatable, Sendable {
    /// `[hotswap] enabled`: the overlap chord is read; off = the second key is a preset key, as before.
    public var enabled: Bool
    /// `[hotswap] chord_ms`: the second monitor key counts as the chord when it goes down this soon after the first
    /// (which is still held); later it is a preset key.
    public var chordMs: Int
    public static let chordMsRange = 20...200
    /// §32 ZP-110 (Advanced): `[hotswap] release_ms` — both keys let go within this many ms run the hotswap; a
    /// later second release goes on to the preset screen of the monitor let go last (was `chord_ms` × 2).
    public var releaseMs: Int = 100
    public static let releaseMsRange = 20...400
    /// §32 (Advanced): `[hotswap] fullscreen_timeout_ms` — how long a full-screen window may take to leave full
    /// screen before the hotswap gives up (beep, nothing moves). 3250 = the first check at 0.35 s + 29 more at 0.1 s.
    public var fullScreenTimeoutMs: Int = 3250
    public static let fullScreenTimeoutMsRange = 1000...10_000
    /// §32 (Advanced): `[hotswap] fullscreen_revealed` — windows that a full-screen window covered and that show
    /// once it leaves full screen: `keep` stay where they are, `swap` go with the rest.
    public var revealed: HotswapRevealed = .keep
    /// §32 (Advanced): `[hotswap] glow_strength` — the chord glow's peak opacity.
    public var glowStrength: Double = 0.55
    public static let glowStrengthRange = 0.1...1.0
    /// §32 (Advanced): `[hotswap] glow_fall_ms` — how long the chord glow takes to go out.
    public var glowFallMs: Int = 120
    public static let glowFallMsRange = 0...500
    public init(enabled: Bool = true, chordMs: Int = 50) { self.enabled = enabled; self.chordMs = chordMs }
}

/// §32: `[hotswap] fullscreen_revealed`.
public enum HotswapRevealed: String, CaseIterable, Equatable, Sendable { case keep, swap }

/// §20.1 ZP-56 `[keys]`: the left-hand keys of the session screens. Every action has a left-hand key; the right-hand
/// keys (return, arrows, delete, `o`, `=`) stay as fixed aliases of the same actions. §20.3 ZP-100 (the user's
/// directive over §20.1): direction focus is `h j k l` by default, with the left-hand `a s w d` as its aliases.
public struct KeyMap: Equatable, Sendable {
    /// `confirm`: confirms wherever return does inside a session (monitor / preset / zone cursor, favourites cycle,
    /// multi picker done). Never read outside a session.
    public var confirm: PhysicalKey
    /// `multi` (old name `[multi] key`): the multi picker on the monitor numbers (§17.8).
    public var multi: PhysicalKey
    /// `order`: the monitor order editor on the monitor numbers (§16.18).
    public var order: PhysicalKey
    /// `split_editor`: the split editor on the preset screen (§16.17).
    public var splitEditor: PhysicalKey
    /// `session_focus`: in-session direction focus on the monitor numbers, west, south, north, east (§20.3: `h j k l`).
    public var sessionFocus: [PhysicalKey]
    /// `notice` (§21.3, Task 9 fix round 3): on the monitor numbers, selects the pending notice (ZE901) — then
    /// return / `confirm` = its primary choice, `x` = close, esc = back. A notice never takes the keyboard itself (§27.2).
    /// Default `b` (left hand, §20.1; `n` of the §27.2 proposal is a right-hand key). nil = off: the default steps
    /// aside (with a load warning) when a config written before it binds `b` on the monitor numbers already.
    public var notice: PhysicalKey?
    /// `unlock` (§23.3 ZP-82): on the monitor numbers, releases the session's window from the locked mode and ends the
    /// session. Default none (§20.1: no right-hand `u`; the settings window assigns a left-hand key).
    public var unlock: PhysicalKey?
    /// `mode_cycle` (§23.1 ZP-80): the idle chord that cycles every monitor normal → magnet → locked (+ a short HUD).
    /// Default none; a global chord like the prefix (ctrl, alt or cmd), never equal to another zonepad chord.
    public var modeCycle: KeyChord?
    /// §20.3 (Task 11d review I1): the directions whose alias (`a s w d`) is off — it stepped aside for a key the user
    /// wrote on the monitor numbers (the written key wins; a warning says so). Set by the parser only.
    public var offAliases: Set<Direction> = []

    public init(confirm: PhysicalKey = .space, multi: PhysicalKey = .g, order: PhysicalKey = .r,
                splitEditor: PhysicalKey = .t, sessionFocus: [PhysicalKey] = [.h, .j, .k, .l], notice: PhysicalKey? = .b,
                unlock: PhysicalKey? = nil, modeCycle: KeyChord? = nil) {
        self.confirm = confirm; self.multi = multi; self.order = order; self.splitEditor = splitEditor
        self.sessionFocus = sessionFocus
        self.notice = notice
        self.unlock = unlock; self.modeCycle = modeCycle
    }

    /// §21.3 (fix round 4): closes the notice selected with `notice` (left hand; esc / delete go back instead).
    public static let noticeCloseKey = PhysicalKey.x
    /// Right-hand alias of `confirm`.
    public static let confirmAlias = PhysicalKey.returnKey
    /// §20.3 ZP-100: the left-hand aliases of `session_focus` (west, south, north, east) — the old defaults.
    public static let sessionFocusAliases: [PhysicalKey] = [.a, .s, .w, .d]
    /// Right-hand alias of `order`.
    public static let orderAlias = PhysicalKey.o
    /// Right-hand alias of `split_editor`.
    public static let splitEditorAlias = PhysicalKey.equal

    public func isConfirm(_ key: PhysicalKey) -> Bool { key == confirm || key == Self.confirmAlias }
    public func isOrder(_ key: PhysicalKey) -> Bool { key == order || key == Self.orderAlias }
    public func isSplitEditor(_ key: PhysicalKey) -> Bool { key == splitEditor || key == Self.splitEditorAlias }

    /// The direction `key` focuses on the monitor numbers (`session_focus` first, then `a s w d`); nil = none.
    public func sessionDirection(for key: PhysicalKey) -> Direction? {
        let directions = Direction.allCases
        if let j = sessionFocus.firstIndex(of: key), j < directions.count { return directions[j] }
        if let j = Self.sessionFocusAliases.firstIndex(of: key), !offAliases.contains(directions[j]) { return directions[j] }
        return nil
    }
}

/// §16.22 ZP-59: a monitor whose visible Space is a full-screen app (another window's) as a placement target.
public enum TargetFullScreenMode: String, Sendable, CaseIterable {
    /// 해석 A (default): pop the full-screen app out first, place once it has left.
    case exit
    /// 해석 B: refuse the placement; the window stays and the full-screen app stays.
    case refuse
}

public struct ZonepadConfiguration: Equatable, Sendable {
    public var prefix: KeyChord
    public var modalTimeoutMs: Int
    public var mergeReleaseGraceMs: Int
    public var overlayDelayMs: Int
    public var gap: Double
    public var cursorFollowsFocus: Bool
    public var reserved: [KeyChord]
    public var focus: [Direction: KeyChord]
    public var monitorOrder: MonitorOrder
    public var overlayDim: Double
    public var labelWhite: Double
    public var animationMode: AnimationMode
    public var animationDurationMs: Int
    public var presets: [PresetKey: PresetGrid]
    /// §16.2: the prefix keyDown shows the monitor numbers at once (false = silent armed stage first).
    public var showOnPrefix: Bool
    /// §16.6a ZP-36: outline width as a percentage of the label's font size (`[overlay] outline_width`, 0 = none).
    public var outlineWidthPercent: Double = 0.5
    /// §16.6a: opacity of the overlay numbers and labels (`[overlay] label_alpha`, 0.3...1) so they blend in.
    public var labelAlpha: Double = 0.85
    /// §32 ZP-110 (Advanced): `[animation] plate_cover` — the plate's opacity while it hides a hotswap's windows landing.
    public var plateCover: Double = 0.6
    /// §32 (Advanced): `[animation] reveal_fade_ms` — how long the held plates of a hotswap take to fade once every window is set.
    public var revealFadeMs: Int = 120
    /// §16.3: `[favorites] list`, in file order; the effect side filters them (automatic favourites were dropped).
    public var favorites: [ZoneAddress]
    /// §16.24 (Task 3j review I1): each favourite as config.toml writes it, same order (nil = none written). The settings
    /// window writes untouched entries back verbatim — an old digit address is never redrawn in the grid's letters.
    public var favoriteTexts: [String]? = nil
    /// §16.6: lock zones overlapping windows zonepad placed.
    public var pinningEnabled: Bool
    /// §16.23 ZP-69: `[pinning] on_occupied` — what a placement onto a zone a pinned window holds does.
    public var pinningOnOccupied: OccupiedPolicy = .swap
    /// §16.4 / §17.6: window hint label keys (`[focus_control] labels`), front-to-back order, 1–20 distinct keys.
    public var focusControlLabels: [PhysicalKey] = HintLabels.keys
    /// §17.3 ZP-40: `[focus_control] prefix` — the idle chord that opens the window picker (default alt+grave);
    /// never the same chord as `prefix` or a `[focus]` chord.
    public var focusControlPrefix: KeyChord = KeyChord(modifiers: .option, key: .grave)
    /// §16.12 ZP-42: `[wildcard] enabled` — the first tab on the monitor numbers jumps to an empty monitor and the
    /// preset tab falls back to the monitor's orientation default when nothing was placed yet.
    public var wildcardEnabled: Bool = true
    /// §16.19 ZP-48 step 0: `[debug] placement_trace` — log each placement's frames to
    /// `~/Library/Logs/Zonepad/placement.log` (diagnosis only; never window titles).
    public var placementTrace: Bool = false
    /// §21.2 ZP-71: `[debug] log_level` — `"info"` (default) or `"debug"`; DEBUG lines reach the app log only with debug.
    public var logLevel: LogLevel = .info
    /// §21.5 ZP-74 · §21.6: `[report] issues_repo` — `owner/name` of the GitHub repository whose bug form 「버그 보고…」
    /// opens; empty (default, §21.6 not decided yet) = the menu makes the zip and opens the guideline only.
    public var reportIssuesRepo: String = ""
    /// §24.5 ZP-89: `[general] language` — `"en"` (default) or `"ko"`; menus, overlay notes, notices and the settings
    /// window. CLI replies, doctor and logs stay English.
    public var language: Language = .en
    /// §17.8 ZP-55: `[multi]` multi-mapping settings.
    public var multi = MultiSettings()
    /// §20.1 ZP-56: `[keys]` left-hand keys of the session screens.
    public var keys = KeyMap()
    /// §30 ZP-108: `[hotswap]` monitor hotswap settings.
    public var hotswap = HotswapSettings()
    /// §20.2 ZP-57: `[look] native` — the window picker labels the real Mission Control (stage A); false = always the
    /// zonepad replica (stage C). The replica is also the fallback when Mission Control does not open or settle.
    public var lookNative: Bool = true
    /// §16.22 ZP-59: `[placement] target_fullscreen` — what a placement onto a monitor showing a full-screen app does.
    public var targetFullScreen: TargetFullScreenMode = .exit
    /// §23.1 ZP-80 · §23.6 ZP-99: `[window_mode] default` — normal / magnet / locked, one mode for every monitor.
    public var windowMode: WindowMode = .normal
    /// §16.17: preset keys `config.toml` itself sets (`[presets.<key>]`): they win over `layouts.toml`, so the split
    /// editor refuses them.
    public var presetsInConfigFile: Set<PresetKey> = []
    /// §16.18: `config.toml` sets `[monitors] order` to anything but `"custom"` (`"left-to-right"`, `"top-to-bottom"` or
    /// a UUID array): config.toml wins, so the order is locked and the editor is refused. Unset or `"custom"` = the
    /// editor's list from `layouts.toml`, else left to right.
    public var monitorOrderInConfigFile = false
    /// §16.18: the order without the editor's list: what reset goes back to (left to right unless config.toml locks it).
    public var monitorBaseOrder: MonitorOrder = .leftToRight

    public static let defaults = ZonepadConfiguration(
        prefix: KeyChord(modifiers: .option, key: .tab),
        modalTimeoutMs: 3000,
        mergeReleaseGraceMs: 80,
        overlayDelayMs: 0,
        gap: 1,
        cursorFollowsFocus: false,
        reserved: [
            KeyChord(modifiers: .control, key: .a),
            KeyChord(modifiers: .control, key: .space),
            KeyChord(modifiers: [.control, .option], key: .space),
            KeyChord(modifiers: .command, key: .space),
            KeyChord(modifiers: .option, key: .space),
        ],
        focus: [
            // §20.3 ZP-100: alt+h j k l (west, south, north, east; vim directions) — no alias for these global chords,
            // so macOS special characters are not blocked twice; a user's own [focus] table keeps its chords
            .west: KeyChord(modifiers: .option, key: .h),
            .south: KeyChord(modifiers: .option, key: .j),
            .north: KeyChord(modifiers: .option, key: .k),
            .east: KeyChord(modifiers: .option, key: .l),
        ],
        monitorOrder: .leftToRight,
        overlayDim: 0.25,
        labelWhite: 0.92,
        animationMode: .ghost,
        animationDurationMs: 250,
        presets: DefaultPresets.all,
        showOnPrefix: true,
        favorites: [],
        pinningEnabled: true
    )
}

// MARK: - Raw TOML mirror of spec 5.8

private struct RawConfig: Decodable {
    var prefix: String?
    var modalTimeoutMs: Int?
    var mergeReleaseGraceMs: Int?
    var overlayDelayMs: Int?
    var gap: Double?
    var cursorFollowsFocus: Bool?
    var reserved: [String]?
    var focus: RawFocus?
    var monitors: RawMonitors?
    var overlay: RawOverlay?
    var animation: RawAnimation?
    var presets: [String: RawPresetResult]?
    var favorites: RawFavorites?
    var pinning: RawPinning?
    var focusControl: RawFocusControl?
    var wildcard: RawWildcard?
    var general: RawGeneral?
    var debug: RawDebug?
    var multi: RawMulti?
    var hotswap: RawHotswap?
    var keys: RawKeys?
    var look: RawLook?
    var placement: RawPlacement?
    var report: RawReport?
    var windowMode: RawWindowMode?

    enum CodingKeys: String, CodingKey, CaseIterable {
        case prefix, reserved, focus, monitors, overlay, animation, presets, gap, favorites, pinning, wildcard, debug, multi, keys, look
        case hotswap
        case placement, report, general
        case windowMode = "window_mode"
        case focusControl = "focus_control"
        case modalTimeoutMs = "modal_timeout_ms"
        case mergeReleaseGraceMs = "merge_release_grace_ms"
        case overlayDelayMs = "overlay_delay_ms"
        case cursorFollowsFocus = "cursor_follows_focus"
    }
}

private struct RawFocus: Decodable {
    var west, south, north, east: String?
    enum CodingKeys: String, CodingKey, CaseIterable { case west, south, north, east }
}

private struct RawMonitors: Decodable {
    /// nil = not set or `custom` (the editor's list from `layouts.toml` over left to right).
    var order: MonitorOrder?
    enum CodingKeys: String, CodingKey, CaseIterable { case order }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if !c.contains(.order) { order = nil; return }
        if let s = try? c.decode(String.self, forKey: .order) {
            switch s {
            case "left-to-right": order = .leftToRight
            case "top-to-bottom": order = .topToBottom
            case "custom": order = nil
            default:
                throw DecodingError.dataCorruptedError(forKey: .order, in: c, debugDescription: "monitors.order must be \"left-to-right\", \"top-to-bottom\", \"custom\" or an array of display UUIDs, got '\(s)'")
            }
        } else {
            order = .uuids(try c.decode([String].self, forKey: .order))
        }
    }
}

private struct RawOverlay: Decodable {
    var dim: Double?
    var labelWhite: Double?
    var showOnPrefix: Bool?
    var outlineWidth: Double?
    var labelAlpha: Double?
    enum CodingKeys: String, CodingKey, CaseIterable {
        case dim; case labelWhite = "label_white"; case showOnPrefix = "show_on_prefix"; case outlineWidth = "outline_width"; case labelAlpha = "label_alpha"
    }
}

/// `auto` / `auto_count` (§16.3, dropped) are unknown keys now and are ignored like any other unknown key.
private struct RawFavorites: Decodable {
    var list: [String]?
    enum CodingKeys: String, CodingKey, CaseIterable { case list }
}

private struct RawPinning: Decodable {
    var enabled: Bool?
    var onOccupied: String?
    enum CodingKeys: String, CodingKey, CaseIterable { case enabled; case onOccupied = "on_occupied" }
}

private struct RawGeneral: Decodable {
    var language: String?
    enum CodingKeys: String, CodingKey, CaseIterable { case language }
}

private struct RawWildcard: Decodable {
    var enabled: Bool?
    enum CodingKeys: String, CodingKey, CaseIterable { case enabled }
}

/// §20.2: `[look]`.
private struct RawLook: Decodable {
    var native: Bool?
    enum CodingKeys: String, CodingKey, CaseIterable { case native }
}

/// §16.22: `[placement]`.
private struct RawPlacement: Decodable {
    var targetFullscreen: String?
    enum CodingKeys: String, CodingKey, CaseIterable { case targetFullscreen = "target_fullscreen" }
}

private struct RawDebug: Decodable {
    var placementTrace: Bool?
    var logLevel: String?
    enum CodingKeys: String, CodingKey, CaseIterable { case placementTrace = "placement_trace"; case logLevel = "log_level" }
}

/// §23.1: `[window_mode]`. §23.6 ZP-99: `per_monitor` was removed — its presence (any form, any value) is only noted
/// for a warning; it is not one of the keys (`CodingKeys`, the settings registry guard).
private struct RawWindowMode: Decodable {
    var defaultMode: String?
    var hasPerMonitor = false
    enum CodingKeys: String, CodingKey, CaseIterable { case defaultMode = "default" }
    private enum Removed: String, CodingKey { case perMonitor = "per_monitor" }
    init(from decoder: Decoder) throws {
        defaultMode = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(String.self, forKey: .defaultMode)
        hasPerMonitor = try decoder.container(keyedBy: Removed.self).contains(.perMonitor)
    }
}

/// §21.5: `[report]`.
private struct RawReport: Decodable {
    var issuesRepo: String?
    enum CodingKeys: String, CodingKey, CaseIterable { case issuesRepo = "issues_repo" }
}

/// §17.8: `[multi]`.
private struct RawMulti: Decodable {
    var enabled: Bool?
    var key: String?
    var skipKey: String?
    var finishKey: String?
    var allowSameZone: Bool?
    var visibleCards: Int?
    enum CodingKeys: String, CodingKey, CaseIterable {
        case enabled, key
        case skipKey = "skip_key"
        case finishKey = "finish_key"
        case allowSameZone = "allow_same_zone"
        case visibleCards = "visible_cards"
    }
}

/// §30: `[hotswap]`.
private struct RawHotswap: Decodable {
    var enabled: Bool?
    var chordMs: Int?
    var releaseMs: Int?
    var fullScreenTimeoutMs: Int?
    var fullScreenRevealed: String?
    var glowStrength: Double?
    var glowFallMs: Int?
    enum CodingKeys: String, CodingKey, CaseIterable {
        case enabled
        case chordMs = "chord_ms"
        case releaseMs = "release_ms"
        case fullScreenTimeoutMs = "fullscreen_timeout_ms"
        case fullScreenRevealed = "fullscreen_revealed"
        case glowStrength = "glow_strength"
        case glowFallMs = "glow_fall_ms"
    }
}

/// §20.1: `[keys]`.
private struct RawKeys: Decodable {
    var confirm: String?
    var multi: String?
    var order: String?
    var splitEditor: String?
    var sessionFocus: [String]?
    var notice: String?
    var unlock: String?
    var modeCycle: String?
    enum CodingKeys: String, CodingKey, CaseIterable {
        case confirm, multi, order, notice, unlock
        case modeCycle = "mode_cycle"
        case splitEditor = "split_editor"
        case sessionFocus = "session_focus"
    }
}

/// §17.3: the window picker's chord and the label keys it shares with the window hints (§17.6).
private struct RawFocusControl: Decodable {
    var labels: String?; var prefix: String?
    enum CodingKeys: String, CodingKey, CaseIterable { case labels, prefix }
}

private struct RawAnimation: Decodable {
    var mode: String?
    var durationMs: Int?
    var plateCover: Double?
    var revealFadeMs: Int?
    enum CodingKeys: String, CodingKey, CaseIterable {
        case mode; case durationMs = "duration_ms"; case plateCover = "plate_cover"; case revealFadeMs = "reveal_fade_ms"
    }
}

private struct RawPresetResult: Decodable {
    var value: RawPreset?
    var failure: String?
    init(from decoder: Decoder) throws {
        do { value = try RawPreset(from: decoder) } catch { failure = String(describing: error) }
    }
}

private struct RawPreset: Decodable {
    var name: String?
    var grid: [String]
    var cols: [Double]?
    var rows: [Double]?

    enum CodingKeys: String, CodingKey, CaseIterable { case name, grid, cols, rows }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        grid = try c.decode([String].self, forKey: .grid)
        cols = try Self.weights(c, .cols)
        rows = try Self.weights(c, .rows)
    }
    private static func weights(_ c: KeyedDecodingContainer<CodingKeys>, _ k: CodingKeys) throws -> [Double]? {
        guard c.contains(k) else { return nil }
        if let d = try? c.decode([Double].self, forKey: k) { return d }
        return try c.decode([Int].self, forKey: k).map(Double.init)
    }
}

// MARK: - Loader

public struct ConfigurationLoader {
    public static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/zonepad/config.toml")
    }

    /// §16.17 / §16.18: the app-managed `layouts.toml` next to `config` (`~/.config/zonepad/layouts.toml`).
    public static func layoutsURL(besides config: URL) -> URL {
        config.deletingLastPathComponent().appendingPathComponent("layouts.toml")
    }

    /// `config.toml` with the `layouts.toml` beside it merged under it.
    public static func load(url: URL) throws(ConfigError) -> (ZonepadConfiguration, warnings: [String]) {
        try load(url: url, layoutsURL: layoutsURL(besides: url))
    }

    /// `config.toml` (absent = defaults) with `layoutsURL` (nil = none) merged under it: a split there fills its slot
    /// unless `config.toml` sets that key; its monitor list applies unless `config.toml` sets `[monitors] order` (other than `"custom"`). A broken
    /// `layouts.toml` is a warning, never a config error (the user did not write it).
    public static func load(url: URL, layoutsURL: URL?) throws(ConfigError) -> (ZonepadConfiguration, warnings: [String]) {
        var config = ZonepadConfiguration.defaults
        var warnings: [String] = []
        if let text = try readText(url) { (config, warnings) = try parseUnmerged(text) }
        if let layoutsURL {
            do {
                warnings += merge(try LayoutsFile.load(url: layoutsURL), into: &config)
            } catch {
                warnings.append("layouts.toml: \(error.message), ignored")
            }
        }
        return (config, warnings + favouritesWarnings(config))  // after the merge (Task 3j review M1)
    }

    /// `config.toml`'s text: nil = no file; a file that exists but cannot be read (not UTF-8, no permission) is
    /// 「cannot read」 — never taken for a missing file (the settings window would write over it).
    public static func readText(_ url: URL) throws(ConfigError) -> String? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do { return try String(contentsOf: url, encoding: .utf8) }
        catch { throw ConfigError(message: "cannot read \(url.path): \(error.localizedDescription)") }
    }

    /// Applies `layouts` under `config` (config.toml wins on the same key); the warnings name what it shadows.
    public static func merge(_ layouts: LayoutsFile.Contents, into config: inout ZonepadConfiguration) -> [String] {
        var warnings: [String] = []
        for key in PresetKey.allCases {
            guard let grid = layouts.presets[key] else { continue }
            if config.presetsInConfigFile.contains(key) {
                warnings.append("layouts.toml presets.\(key.rawValue) is not used: config.toml sets presets.\(key.rawValue)")
            } else {
                config.presets[key] = grid
            }
        }
        if let order = layouts.order {
            if config.monitorOrderInConfigFile {
                warnings.append("layouts.toml monitor order is not used: config.toml sets [monitors] order")
            } else {
                config.monitorOrder = order
            }
        }
        return warnings
    }

    private static func lineNumber(in description: String) -> Int? {
        guard let r = description.range(of: #"\(Line (\d+)\)"#, options: .regularExpression) else { return nil }
        let digits = description[r].filter(\.isNumber)
        return Int(digits)
    }

    /// Line (1-based) of `key = ...` inside `[table]` (nil table = root), if present.
    private static func lineOf(key: String, table: String?, in text: String) -> Int? {
        var current: String? = nil
        for (i, raw) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let l = raw.trimmingCharacters(in: .whitespaces)
            if l.hasPrefix("[") && !l.hasPrefix("[[") {
                if let end = l.firstIndex(of: "]") { current = String(l[l.index(after: l.startIndex)..<end]).trimmingCharacters(in: .whitespaces) }
                continue
            }
            guard current == table, l.hasPrefix(key) else { continue }
            let rest = l.dropFirst(key.count).trimmingCharacters(in: .whitespaces)
            if rest.hasPrefix("=") { return i + 1 }
        }
        return nil
    }

    /// §24.4 ZP-88: every key the parser reads, `table.key` (root keys bare; `presets.*.grid` for each preset table),
    /// derived from the decoder's own coding keys — the settings registry is checked against this list.
    /// §23.6 ZP-99: the warning for a `[window_mode] per_monitor` left in a file.
    public static let perMonitorIgnored = "window_mode.per_monitor is ignored since v1.1 — one mode for every monitor"

    public static let knownKeys: [String] = {
        func keys<K: CodingKey & CaseIterable>(_ type: K.Type, _ table: String) -> [String] {
            K.allCases.map { "\(table).\($0.stringValue)" }
        }
        let tables: [String: [String]] = [
            "focus": keys(RawFocus.CodingKeys.self, "focus"),
            "monitors": keys(RawMonitors.CodingKeys.self, "monitors"),
            "overlay": keys(RawOverlay.CodingKeys.self, "overlay"),
            "animation": keys(RawAnimation.CodingKeys.self, "animation"),
            "presets": keys(RawPreset.CodingKeys.self, "presets.*"),
            "favorites": keys(RawFavorites.CodingKeys.self, "favorites"),
            "pinning": keys(RawPinning.CodingKeys.self, "pinning"),
            "focus_control": keys(RawFocusControl.CodingKeys.self, "focus_control"),
            "wildcard": keys(RawWildcard.CodingKeys.self, "wildcard"),
            "general": keys(RawGeneral.CodingKeys.self, "general"),
            "debug": keys(RawDebug.CodingKeys.self, "debug"),
            "multi": keys(RawMulti.CodingKeys.self, "multi"),
            "hotswap": keys(RawHotswap.CodingKeys.self, "hotswap"),
            "keys": keys(RawKeys.CodingKeys.self, "keys"),
            "look": keys(RawLook.CodingKeys.self, "look"),
            "placement": keys(RawPlacement.CodingKeys.self, "placement"),
            "report": keys(RawReport.CodingKeys.self, "report"),
            "window_mode": keys(RawWindowMode.CodingKeys.self, "window_mode"),
        ]
        return RawConfig.CodingKeys.allCases.flatMap { tables[$0.stringValue] ?? [$0.stringValue] }
    }()

    /// `config.toml` alone: `parseUnmerged` and the favourites warnings judged on its own presets.
    public static func parse(_ text: String) throws(ConfigError) -> (ZonepadConfiguration, warnings: [String]) {
        let (c, warnings) = try parseUnmerged(text)
        return (c, warnings + favouritesWarnings(c))
    }

    /// §16.20 / §16.24: favourites written for the old 6-split (125/346) or the old 4-way digits 3 · 4 now point at other
    /// zones; warn, never convert. Judged on the presets in force — call it after the `layouts.toml` merge (Task 3j
    /// review M1: a layouts.toml preset 3 of `12/34` keeps the digits' meaning, so no warning).
    public static func favouritesWarnings(_ c: ZonepadConfiguration) -> [String] {
        var warnings: [String] = []
        if c.favorites.contains(where: { $0.preset == .q }), let q = c.presets[.q], let d = DefaultPresets.all[.q],
           q.hasSameLayout(as: d) {
            warnings.append("favorites: q zones follow 123/qwe since v1.1")
        }
        // only when written — `1.3.qw` is the new form
        if (c.favoriteTexts ?? []).contains(where: { QuarterKeys.oldAddress($0, presets: c.presets) != nil }) {
            warnings.append(QuarterKeys.favouritesWarning)
        }
        return warnings
    }

    /// `config.toml`'s text into a configuration, without the favourites warnings (they need the merged presets).
    public static func parseUnmerged(_ text: String) throws(ConfigError) -> (ZonepadConfiguration, warnings: [String]) {
        let raw: RawConfig
        do {
            raw = try TOMLDecoder().decode(RawConfig.self, from: text)
        } catch {
            let d = String(describing: error)
            let line = lineNumber(in: d) ?? (d.contains("monitors.order") ? lineOf(key: "order", table: "monitors", in: text) : nil)
            // ZE401: the file is not TOML zonepad can read; a value the decoder itself checks (monitors.order) is ZE402
            throw ConfigError(line: line, message: d, code: d.contains("monitors.order must be") ? .ze402 : .ze401)
        }

        var c = ZonepadConfiguration.defaults
        var warnings: [String] = []

        func err(_ message: String, _ table: String?, _ key: String) -> ConfigError {
            ConfigError(line: lineOf(key: key, table: table, in: text), message: message)
        }
        func chord(_ s: String, _ table: String?, _ key: String) throws(ConfigError) -> KeyChord {
            do { return try KeyChord.parse(s) }
            catch { throw err("\(table.map { $0 + "." } ?? "")\(key): \(error.message)", table, key) }
        }
        /// A chord zonepad takes from every app: with only shift it would swallow ordinary typing.
        func globalChord(_ s: String, _ table: String?, _ key: String) throws(ConfigError) -> KeyChord {
            let c = try chord(s, table, key)
            guard !c.modifiers.isDisjoint(with: [.control, .option, .command]) else {
                throw err("\(table.map { $0 + "." } ?? "")\(key): chord '\(s)' needs ctrl, alt or cmd (shift alone would take ordinary typing)", table, key)
            }
            return c
        }
        func nonNegative(_ v: Int?, _ table: String?, _ key: String, _ target: inout Int) throws(ConfigError) {
            guard let v else { return }
            guard v >= 0 else { throw err("\(table.map { $0 + "." } ?? "")\(key) must be >= 0", table, key) }
            target = v
        }

        if let s = raw.prefix {
            let p = try globalChord(s, nil, "prefix")
            // these keys select monitors / zones, cancel, go back or confirm inside the modal stages
            let modalKeys: [PhysicalKey] = [.digit0, .digit1, .digit2, .digit3, .digit4, .digit5, .digit6, .digit7, .digit8, .digit9,
                                            .escape, .delete, .returnKey]
            guard !modalKeys.contains(p.key) else {
                throw err("prefix: key '\(p.key.name)' is used inside zonepad (digits, esc, delete, return); choose another key", nil, "prefix")
            }
            c.prefix = p
        }
        if let t = raw.modalTimeoutMs {
            // 0 would end every session at its first tick; a negative value never lets it start
            guard t > 0 else { throw err("modal_timeout_ms must be > 0", nil, "modal_timeout_ms") }
            c.modalTimeoutMs = t
        }
        try nonNegative(raw.mergeReleaseGraceMs, nil, "merge_release_grace_ms", &c.mergeReleaseGraceMs)
        try nonNegative(raw.overlayDelayMs, nil, "overlay_delay_ms", &c.overlayDelayMs)
        if let g = raw.gap {
            guard g.isFinite, g >= 0 else { throw err("gap must be a finite number >= 0", nil, "gap") }
            c.gap = g
        }
        if let b = raw.cursorFollowsFocus { c.cursorFollowsFocus = b }
        if let r = raw.reserved {
            var list: [KeyChord] = []
            for s in r { list.append(try chord(s, nil, "reserved")) }
            c.reserved = list
        }

        // §24.2 ZP-86: a missing key is its default, in a file too (a file without [focus] keeps the default chords);
        // `""` turns one direction off
        if let f = raw.focus {
            for (d, s) in [(Direction.west, f.west), (.south, f.south), (.north, f.north), (.east, f.east)] {
                guard let s else { continue }
                c.focus[d] = s.isEmpty ? nil : try globalChord(s, "focus", d.rawValue)
            }
        }

        if let o = raw.monitors?.order {
            c.monitorOrder = o
            c.monitorOrderInConfigFile = true  // explicit (not "custom"): config.toml wins over the editor
            if case .uuids = o {} else { c.monitorBaseOrder = o }
        }

        if let o = raw.overlay {
            if let d = o.dim {
                guard (0...1).contains(d) else { throw err("overlay.dim must be within 0...1", "overlay", "dim") }
                c.overlayDim = d
            }
            if let w = o.labelWhite {
                guard (0...1).contains(w) else { throw err("overlay.label_white must be within 0...1", "overlay", "label_white") }
                c.labelWhite = w
            }
            if let b = o.showOnPrefix { c.showOnPrefix = b }
            if let w = o.outlineWidth {
                guard (0...10).contains(w) else { throw err("overlay.outline_width must be within 0...10 (percent of the font size)", "overlay", "outline_width") }
                c.outlineWidthPercent = w
            }
            if let a = o.labelAlpha {
                guard (0.3...1).contains(a) else { throw err("overlay.label_alpha must be within 0.3...1", "overlay", "label_alpha") }
                c.labelAlpha = a
            }
        }

        if let f = raw.favorites {
            if let list = f.list {
                var addresses: [ZoneAddress] = []
                for s in list {
                    guard let a = ZoneAddress.parse(s) else {
                        throw err("favorites.list: '\(s)' is not a zone address (<monitor>.<preset>.<zones>, e.g. 1.3.12)", "favorites", "list")
                    }
                    addresses.append(a)
                }
                c.favorites = addresses
                c.favoriteTexts = list  // §16.24: the written form, for the warning and verbatim write-back
            }
        }

        if let b = raw.pinning?.enabled { c.pinningEnabled = b }
        if let v = raw.pinning?.onOccupied {
            guard let policy = OccupiedPolicy(rawValue: v) else {
                throw err("pinning.on_occupied must be swap, overlap or block, got '\(v)'", "pinning", "on_occupied")
            }
            c.pinningOnOccupied = policy
        }
        if let b = raw.wildcard?.enabled { c.wildcardEnabled = b }
        if let v = raw.general?.language {
            guard let l = Language(rawValue: v) else { throw err("general.language must be en or ko, got '\(v)'", "general", "language") }
            c.language = l
        }
        if let b = raw.look?.native { c.lookNative = b }
        if let b = raw.debug?.placementTrace { c.placementTrace = b }
        if let v = raw.debug?.logLevel {
            guard let level = LogLevel(configValue: v) else {
                throw err("debug.log_level must be info or debug, got '\(v)'", "debug", "log_level")
            }
            c.logLevel = level
        }
        if let v = raw.report?.issuesRepo {
            let repo = v.trimmingCharacters(in: .whitespaces)
            guard repo.isEmpty || repo.range(of: #"^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$"#, options: .regularExpression) != nil else {
                throw err("report.issues_repo must be owner/name (e.g. someone/zonepad-issues) or empty, got '\(v)'",
                          "report", "issues_repo")
            }
            c.reportIssuesRepo = repo
        }
        if let v = raw.placement?.targetFullscreen {
            guard let mode = TargetFullScreenMode(rawValue: v) else {
                throw err("placement.target_fullscreen must be exit or refuse, got '\(v)'", "placement", "target_fullscreen")
            }
            c.targetFullScreen = mode
        }
        if let w = raw.windowMode {
            func mode(_ v: String, _ key: String) throws(ConfigError) -> WindowMode {
                guard let m = WindowMode(rawValue: v) else {
                    throw err("window_mode.\(key) must be normal, magnet or locked, got '\(v)'", "window_mode", key)
                }
                return m
            }
            if let v = w.defaultMode { c.windowMode = try mode(v, "default") }
            // §23.6 ZP-99 (Task 9 rule): a config that loaded before keeps loading
            if w.hasPerMonitor { warnings.append(Self.perMonitorIgnored) }
        }

        if let text = raw.focusControl?.labels {
            do { c.focusControlLabels = try HintLabels.parse(text) } catch {
                throw err("focus_control.labels \(error.message) (1–\(HintLabels.maxCount) distinct keys, e.g. \"\(HintLabels.defaultText)\")",
                          "focus_control", "labels")
            }
        }

        if let s = raw.focusControl?.prefix {
            c.focusControlPrefix = try globalChord(s, "focus_control", "prefix")
        }

        if let m = raw.multi {
            if let b = m.enabled { c.multi.enabled = b }
            if let b = m.allowSameZone { c.multi.allowSameZone = b }
            func key(_ s: String, _ name: String) throws(ConfigError) -> PhysicalKey {
                guard let k = PhysicalKey(name: s) else {
                    throw err("multi.\(name): '\(s)' is not a key zonepad knows (one key name, e.g. \"g\")", "multi", name)
                }
                return k
            }
            // §20.1: `[multi] key` is the old name of `[keys] multi`
            if let s = m.key { c.keys.multi = try key(s, "key") }
            if let s = m.skipKey { c.multi.skipKey = try key(s, "skip_key") }
            if let s = m.finishKey { c.multi.finishKey = try key(s, "finish_key") }
            if let n = m.visibleCards {
                guard MultiSettings.visibleCardsRange.contains(n) else {
                    throw err("multi.visible_cards must be within 1...8", "multi", "visible_cards")
                }
                c.multi.visibleCards = n
            }
        }

        if let h = raw.hotswap {
            if let b = h.enabled { c.hotswap.enabled = b }
            if let n = h.chordMs {
                guard HotswapSettings.chordMsRange.contains(n) else {
                    throw err("hotswap.chord_ms must be within 20...200", "hotswap", "chord_ms")
                }
                c.hotswap.chordMs = n
            }
            if let n = h.releaseMs {
                guard HotswapSettings.releaseMsRange.contains(n) else {
                    throw err("hotswap.release_ms must be within 20...400", "hotswap", "release_ms")
                }
                c.hotswap.releaseMs = n
            }
            if let n = h.fullScreenTimeoutMs {
                guard HotswapSettings.fullScreenTimeoutMsRange.contains(n) else {
                    throw err("hotswap.fullscreen_timeout_ms must be within 1000...10000", "hotswap", "fullscreen_timeout_ms")
                }
                c.hotswap.fullScreenTimeoutMs = n
            }
            if let r = h.fullScreenRevealed {
                guard let v = HotswapRevealed(rawValue: r) else {
                    throw err("hotswap.fullscreen_revealed must be keep or swap, got '\(r)'", "hotswap", "fullscreen_revealed")
                }
                c.hotswap.revealed = v
            }
            if let d = h.glowStrength {
                guard HotswapSettings.glowStrengthRange.contains(d) else {
                    throw err("hotswap.glow_strength must be within 0.1...1", "hotswap", "glow_strength")
                }
                c.hotswap.glowStrength = d
            }
            if let n = h.glowFallMs {
                guard HotswapSettings.glowFallMsRange.contains(n) else {
                    throw err("hotswap.glow_fall_ms must be within 0...500", "hotswap", "glow_fall_ms")
                }
                c.hotswap.glowFallMs = n
            }
        }

        if let k = raw.keys {
            func key(_ s: String, _ name: String) throws(ConfigError) -> PhysicalKey {
                guard let p = PhysicalKey(name: s) else {
                    throw err("keys.\(name): '\(s)' is not a key zonepad knows (one key name, e.g. \"space\")", "keys", name)
                }
                return p
            }
            if let s = k.confirm { c.keys.confirm = try key(s, "confirm") }
            if let s = k.multi {
                c.keys.multi = try key(s, "multi")
                if raw.multi?.key != nil { warnings.append("multi.key is the old name of keys.multi; keys.multi = \"\(s)\" is used") }
            }
            if let s = k.order { c.keys.order = try key(s, "order") }
            if let s = k.splitEditor { c.keys.splitEditor = try key(s, "split_editor") }
            // §24.3: `""` = off for the keys that may be off (the settings window's delete)
            if let s = k.notice { c.keys.notice = s.isEmpty ? nil : try key(s, "notice") }
            if let s = k.unlock { c.keys.unlock = s.isEmpty ? nil : try key(s, "unlock") }  // §23.3
            if let s = k.modeCycle { c.keys.modeCycle = s.isEmpty ? nil : try globalChord(s, "keys", "mode_cycle") }  // §23.1
            if let list = k.sessionFocus {
                guard list.count == Direction.allCases.count else {
                    throw err("keys.session_focus needs 4 keys (west, south, north, east), got \(list.count)", "keys", "session_focus")
                }
                var keys: [PhysicalKey] = []
                for s in list { keys.append(try key(s, "session_focus")) }
                c.keys.sessionFocus = keys
            }
        }
        // Task 11 fix round 1: a focus direction the file does not set is its default (§24.2) — like the notice key
        // below, that default never turns a config that loaded before into an error: it steps aside (off, with a
        // warning) for a chord the user wrote. Directions the user wrote are checked against each other.
        let focusKeys: [(Direction, String?)] = [(.west, raw.focus?.west), (.south, raw.focus?.south),
                                                 (.north, raw.focus?.north), (.east, raw.focus?.east)]
        var written: [(name: String, chord: KeyChord)] = []
        if raw.prefix != nil { written.append(("prefix", c.prefix)) }
        if raw.focusControl?.prefix != nil { written.append(("focus_control.prefix", c.focusControlPrefix)) }
        if raw.keys?.modeCycle != nil, let m = c.keys.modeCycle { written.append(("keys.mode_cycle", m)) }
        // Task 11 fix round 2: two written directions on one chord loaded before (one of them never worked) — the
        // first in the order west → south → north → east keeps it, a later one is off with a warning
        for (d, s) in focusKeys where s != nil {
            guard let chord = c.focus[d] else { continue }
            if let earlier = written.first(where: { $0.name.hasPrefix("focus.") && $0.chord == chord }) {
                c.focus[d] = nil
                warnings.append("focus.\(d.rawValue): '\(chord.text)' is already \(earlier.name); focus \(d.rawValue) is off "
                                + "(choose another chord for it)")
                continue
            }
            written.append(("focus.\(d.rawValue)", chord))
        }
        if raw.reserved != nil { written += c.reserved.map { ("reserved", $0) } }
        for (d, s) in focusKeys where s == nil {
            guard let chord = c.focus[d], let taken = written.first(where: { $0.chord == chord }) else { continue }
            c.focus[d] = nil
            warnings.append("focus.\(d.rawValue): the default '\(chord.text)' is already \(taken.name); focus \(d.rawValue) is off "
                            + "(set focus.\(d.rawValue) to a free chord to use it)")
        }
        // §17.3: the picker chord is matched before the prefix and the focus chords; equal chords would hide one
        var others: [(name: String, table: String?, key: String, chord: KeyChord)] = [("prefix", nil, "prefix", c.prefix)]
        for d in Direction.allCases {
            if let chord = c.focus[d] { others.append(("focus.\(d.rawValue)", "focus", d.rawValue, chord)) }
        }
        if let clash = others.first(where: { $0.chord == c.focusControlPrefix }) {
            let line = raw.focusControl?.prefix != nil ? lineOf(key: "prefix", table: "focus_control", in: text)
                                                       : lineOf(key: clash.key, table: clash.table, in: text)
            throw ConfigError(line: line, message: "focus_control.prefix '\(c.focusControlPrefix.text)' is the same chord as "
                              + "\(clash.name); choose another chord for one of them", code: .ze403)
        }
        // §23.1: the mode cycle is an idle chord like the prefix, the focus chords and the picker chord
        if let cycle = c.keys.modeCycle {
            var chords: [(name: String, chord: KeyChord)] = [("prefix", c.prefix), ("focus_control.prefix", c.focusControlPrefix)]
            for d in Direction.allCases { if let f = c.focus[d] { chords.append(("focus.\(d.rawValue)", f)) } }
            if let clash = chords.first(where: { $0.chord == cycle }) {
                throw ConfigError(line: lineOf(key: "mode_cycle", table: "keys", in: text),
                                  message: "keys.mode_cycle '\(cycle.text)' is the same chord as \(clash.name); choose another chord",
                                  code: .ze403)
            }
        }
        // §20.3 (Task 11d review I1 · M1): the fixed aliases a s w d came after configs that wrote those keys on the
        // monitor numbers (session_focus in other directions, multi, order, notice, unlock, confirm, the prefix key) —
        // an alias another binding there has steps aside: only that direction's alias goes off, with a warning; the
        // written key wins (a prefix letter repeats the prefix), never an error
        for (j, d) in Direction.allCases.enumerated() {
            let alias = KeyMap.sessionFocusAliases[j]
            var without = c
            without.keys.offAliases.insert(d)
            let monitor = ScreenKeys.all(without, multiSource: KeySource(name: "keys.multi", table: "keys", key: "multi"))[0]
            guard let taken = monitor.bindings.first(where: { $0.key == alias && $0.action != "focus \(d.rawValue)" }) else { continue }
            c.keys.offAliases.insert(d)
            warnings.append("keys.session_focus: the alias '\(alias.name)' is already used on the monitor numbers for "
                            + "\(taken.action); focus \(d.rawValue) there is '\(c.keys.sessionFocus[j].name)' only")
        }
        // §20.3 ZP-100: the session_focus default (h j k l) came after configs that bound those keys on the monitor
        // numbers (h j k l were fixed aliases then: a prefix on them loaded) — a default key another binding there
        // already has steps aside: that direction keeps its alias (a s w d) only, with a warning, never an error
        if raw.keys?.sessionFocus == nil {
            let aliases = KeyMap.sessionFocusAliases
            for (j, d) in Direction.allCases.enumerated() where c.keys.sessionFocus[j] != aliases[j] {
                let key = c.keys.sessionFocus[j]
                var without = c
                without.keys.sessionFocus[j] = aliases[j]
                let monitor = ScreenKeys.all(without, multiSource: KeySource(name: "keys.multi", table: "keys", key: "multi"))[0]
                guard let taken = monitor.bindings.first(where: { $0.key == key && $0.action != "focus \(d.rawValue)" }) else { continue }
                c.keys.sessionFocus[j] = aliases[j]
                warnings.append("keys.session_focus: the default '\(key.name)' is already used on the monitor numbers for "
                                + "\(taken.action); focus \(d.rawValue) there is '\(aliases[j].name)' only "
                                + "(set keys.session_focus to choose the keys)")
            }
        }
        // Task 9 fix round 3: the notice key came after `[keys]` existed — its default never turns a config that
        // loaded before into an error; it steps aside instead (an explicit keys.notice is checked like the others)
        if raw.keys?.notice == nil, let n = c.keys.notice {
            var without = c
            without.keys.notice = nil
            let monitor = ScreenKeys.all(without, multiSource: KeySource(name: "keys.multi", table: "keys", key: "multi"))[0]
            if let taken = monitor.bindings.first(where: { $0.key == n }) {
                c.keys.notice = nil
                warnings.append("keys.notice: '\(n.name)' is already used on the monitor numbers for \(taken.action); "
                                + "the notice key is off (set keys.notice to a free key to answer notices from the keyboard)")
            }
        }
        // §20.1 / §17.8: on each session screen one key has one action (aliases count; the same action twice is fine)
        let multiSource: KeySource = raw.keys?.multi == nil && raw.multi?.key != nil
            ? KeySource(name: "multi.key", table: "multi", key: "key") : KeySource(name: "keys.multi", table: "keys", key: "multi")
        for screen in ScreenKeys.all(c, multiSource: multiSource) {
            if let clash = screen.firstClash() {
                let blamed = [clash.later, clash.earlier].first { b in b.source.flatMap { lineOf(key: $0.key, table: $0.table, in: text) } != nil }
                    ?? clash.later
                let line = blamed.source.flatMap { lineOf(key: $0.key, table: $0.table, in: text) }
                let other = blamed == clash.later ? clash.earlier : clash.later
                throw ConfigError(line: line, message: "\(blamed.source?.name ?? blamed.action) '\(blamed.key.name)' is already used on the "
                                  + "\(screen.name) for \(other.action); choose another key", code: .ze403)
            }
        }

        if let a = raw.animation {
            if let m = a.mode {
                guard let mode = AnimationMode(rawValue: m) else {
                    throw err("animation.mode must be ghost, live or none, got '\(m)'", "animation", "mode")
                }
                c.animationMode = mode
            }
            try nonNegative(a.durationMs, "animation", "duration_ms", &c.animationDurationMs)
            if let d = a.plateCover {
                guard (0...1).contains(d) else { throw err("animation.plate_cover must be within 0...1", "animation", "plate_cover") }
                c.plateCover = d
            }
            if let n = a.revealFadeMs {
                guard (0...500).contains(n) else {
                    throw err("animation.reveal_fade_ms must be within 0...500", "animation", "reveal_fade_ms")
                }
                c.revealFadeMs = n
            }
        }

        if let presets = raw.presets {
            for (name, result) in presets.sorted(by: { $0.key < $1.key }) {
                guard let key = PresetKey(rawValue: name) else {
                    warnings.append("presets.\(name): unknown preset key (allowed: \(PresetKey.allCases.map(\.rawValue).joined(separator: " "))), ignored")
                    continue
                }
                c.presetsInConfigFile.insert(key)  // §16.17: config.toml decides this key, even when it is invalid
                guard let p = result.value else {
                    c.presets[key] = nil
                    warnings.append("presets.\(name): invalid preset (\(result.failure ?? "unreadable")), preset removed")
                    continue
                }
                do {
                    c.presets[key] = try PresetGrid(
                        name: p.name ?? DefaultPresets.all[key]?.name ?? name,
                        rows: p.grid, columnWeights: p.cols, rowWeights: p.rows)
                } catch .duplicateSlot(let first, let second) {
                    // §16.20: an ambiguous zone key is an error, not a dropped preset
                    throw err("presets.\(name).grid: '\(first)' and '\(second)' are the same zone (1 2 3 q w e a s d = 1–9; "
                              + "digits 4–9 name the same zones as q w e a s d), use one of them", "presets.\(name)", "grid")
                } catch {
                    c.presets[key] = nil
                    warnings.append("presets.\(name): invalid grid (\(error)), preset removed")
                }
            }
        }
        return (c, warnings)
    }
}

/// Where a configurable key is written (for the error's line number).
struct KeySource: Equatable {
    var name: String
    var table: String?
    var key: String
}

/// One key's action on a session screen; `source` = nil for fixed keys (digits, tab, arrows, aliases …).
struct KeyBinding: Equatable {
    var key: PhysicalKey
    var action: String
    var source: KeySource?
    /// The prefix key: it may share a fixed key (tab is both), but never a configurable one.
    var isPrefix = false
}

/// The keys of one session screen (§20.1 key table), for the `[keys]` clash check.
struct ScreenKeys {
    var name: String
    var bindings: [KeyBinding]

    /// The first key bound to two different actions where at least one side is configurable.
    func firstClash() -> (earlier: KeyBinding, later: KeyBinding)? {
        for (j, b) in bindings.enumerated() {
            for a in bindings[..<j] where a.key == b.key && a.action != b.action {
                let aFixed = a.source == nil || a.isPrefix, bFixed = b.source == nil || b.isPrefix
                if aFixed && bFixed { continue }
                return (a, b)
            }
        }
        return nil
    }

    static func all(_ c: ZonepadConfiguration, multiSource: KeySource) -> [ScreenKeys] {
        let k = c.keys
        func fixed(_ keys: [PhysicalKey], _ action: String) -> [KeyBinding] { keys.map { KeyBinding(key: $0, action: action) } }
        func keyed(_ key: PhysicalKey, _ action: String, _ name: String) -> KeyBinding {
            KeyBinding(key: key, action: action, source: KeySource(name: "keys.\(name)", table: "keys", key: name))
        }
        let digits: [PhysicalKey] = [.digit0, .digit1, .digit2, .digit3, .digit4, .digit5, .digit6, .digit7, .digit8, .digit9]
        let arrows: [PhysicalKey] = [.left, .right, .up, .down]
        let back = fixed([.escape, .delete], "back (esc, delete)")
        let confirm = [KeyBinding(key: KeyMap.confirmAlias, action: "confirm")] + [keyed(k.confirm, "confirm", "confirm")]
        let directions = Direction.allCases
        var focus: [KeyBinding] = zip(KeyMap.sessionFocusAliases, directions).filter { !k.offAliases.contains($1) }
            .map { KeyBinding(key: $0, action: "focus \($1.rawValue)") }
        focus += zip(k.sessionFocus, directions).map { keyed($0, "focus \($1.rawValue)", "session_focus") }

        // §25.9 ZP-102: each table is built with append(contentsOf:) — one long `+` chain here made the CI compiler
        // (Swift 6.2) give up type-checking ("unable to type-check this expression in reasonable time")
        var monitorKeys: [KeyBinding] = []
        monitorKeys.append(contentsOf: fixed(digits, "monitor numbers"))
        monitorKeys.append(contentsOf: fixed([.tab] + arrows, "the monitor cursor"))
        monitorKeys.append(contentsOf: fixed([.grave], "favourites (grave)"))
        monitorKeys.append(contentsOf: fixed([.f], "window hints (f)"))
        monitorKeys.append(contentsOf: back)
        monitorKeys.append(KeyBinding(key: KeyMap.orderAlias, action: "the order editor"))
        monitorKeys.append(KeyBinding(key: c.prefix.key, action: "the prefix key",
                                      source: KeySource(name: "prefix", table: nil, key: "prefix"), isPrefix: true))
        monitorKeys.append(contentsOf: confirm)
        monitorKeys.append(contentsOf: focus)
        monitorKeys.append(KeyBinding(key: k.multi, action: "multi-mapping", source: multiSource))
        monitorKeys.append(keyed(k.order, "the order editor", "order"))
        if let notice = k.notice { monitorKeys.append(keyed(notice, "the notice answer", "notice")) }
        if let unlock = k.unlock { monitorKeys.append(keyed(unlock, "unlocking the window", "unlock")) }
        let monitor = ScreenKeys(name: "monitor numbers", bindings: monitorKeys)

        var presetKeys: [KeyBinding] = PresetKey.allCases.map { KeyBinding(key: $0.physicalKey, action: "preset \($0.rawValue)") }
        presetKeys.append(contentsOf: fixed([.tab], "the recent split (tab)"))
        presetKeys.append(contentsOf: fixed(arrows, "the preset cursor"))
        presetKeys.append(contentsOf: back)
        presetKeys.append(KeyBinding(key: KeyMap.splitEditorAlias, action: "the split editor"))
        presetKeys.append(contentsOf: confirm)
        presetKeys.append(keyed(k.splitEditor, "the split editor", "split_editor"))
        presetKeys.append(KeyBinding(key: c.multi.finishKey, action: "the multi finish",
                                     source: KeySource(name: "multi.finish_key", table: "multi", key: "finish_key")))
        let preset = ScreenKeys(name: "preset screen", bindings: presetKeys)

        // §16.20: every grid character names a zone (1 2 3 q w e a s d, digits 4–9 the same slots)
        let zoneKeys: [PhysicalKey] = [.digit1, .digit2, .digit3, .q, .w, .e, .a, .s, .d,
                                       .digit4, .digit5, .digit6, .digit7, .digit8, .digit9]
        var zoneBindings = fixed(zoneKeys, "zone keys")
        zoneBindings.append(contentsOf: fixed([.tab] + arrows, "the zone cursor"))
        zoneBindings.append(contentsOf: back)
        zoneBindings.append(contentsOf: confirm)
        zoneBindings.append(KeyBinding(key: c.multi.skipKey, action: "the multi skip",
                                       source: KeySource(name: "multi.skip_key", table: "multi", key: "skip_key")))
        zoneBindings.append(KeyBinding(key: c.multi.finishKey, action: "the multi finish",
                                       source: KeySource(name: "multi.finish_key", table: "multi", key: "finish_key")))
        let zone = ScreenKeys(name: "zone screen", bindings: zoneBindings)

        let labelSource = KeySource(name: "focus_control.labels", table: "focus_control", key: "labels")
        var pickerKeys: [KeyBinding] = c.focusControlLabels.map { KeyBinding(key: $0, action: "window labels", source: labelSource) }
        pickerKeys.append(contentsOf: back)
        pickerKeys.append(contentsOf: confirm)
        let picker = ScreenKeys(name: "window picker", bindings: pickerKeys)

        // §16.17 / §20.1: the split editor's keys (one set over its stages) and the order editor's (§16.18)
        var splitKeys = fixed([.w, .a, .s, .d, .h, .j, .k, .l] + arrows, "the cell cursor")
        splitKeys.append(contentsOf: fixed([.q, .e, .leftBracket, .rightBracket], "the weights"))
        splitKeys.append(contentsOf: fixed([.x, .delete], "clearing cells"))
        splitKeys.append(contentsOf: fixed(Array(digits.dropFirst()), "zone digits"))
        splitKeys.append(contentsOf: fixed([.escape], "back (esc)"))
        splitKeys.append(contentsOf: confirm)
        let split = ScreenKeys(name: "split editor", bindings: splitKeys)

        var orderKeys = fixed(digits, "monitor numbers")
        orderKeys.append(contentsOf: fixed([.z, .delete], "undo"))
        orderKeys.append(contentsOf: fixed([.c], "reset"))
        orderKeys.append(contentsOf: fixed([.escape], "back (esc)"))
        orderKeys.append(contentsOf: confirm)
        let order = ScreenKeys(name: "order editor", bindings: orderKeys)
        return [monitor, preset, zone, picker, split, order] + (k.notice == nil ? [] : [noticeAnswer(k)])
    }

    /// §21.3 (fix round 4): the sub-state after `[keys] notice` — confirm = report, `x` = close, esc / delete = back.
    static func noticeAnswer(_ k: KeyMap) -> ScreenKeys {
        ScreenKeys(name: "notice answer", bindings:
            [KeyBinding(key: KeyMap.noticeCloseKey, action: "close the notice"),
             KeyBinding(key: .escape, action: "back (esc, delete)"), KeyBinding(key: .delete, action: "back (esc, delete)"),
             KeyBinding(key: KeyMap.confirmAlias, action: "confirm"),
             KeyBinding(key: k.confirm, action: "confirm", source: KeySource(name: "keys.confirm", table: "keys", key: "confirm"))])
    }
}
