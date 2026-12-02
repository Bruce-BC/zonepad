import Foundation
import TOMLDecoder

public enum MonitorOrder: Equatable, Sendable {
    case leftToRight
    case uuids([String])
}

/// §17.8 ZP-55 `[multi]`: multi-mapping — pick several windows, place them one by one from a deck.
public struct MultiSettings: Equatable, Sendable {
    /// `[multi] enabled`: `key` on the monitor numbers opens the multi picker.
    public var enabled: Bool
    /// `[multi] key`: physical key on the monitor numbers (default `g`: shortcuts other than digits sit under the left
    /// hand, 2026-12-02 user directive).
    public var key: PhysicalKey
    /// `[multi] skip_key`: physical key on the zone screen that drops the deck's head (default `x`).
    public var skipKey: PhysicalKey
    /// `[multi] allow_same_zone`: a zone already filled in this batch may take another window.
    public var allowSameZone: Bool
    /// `[multi] visible_cards`: cards shown in the right-edge deck (1…8); the rest are a `+N` badge.
    public var visibleCards: Int
    public static let visibleCardsRange = 1...8
    public init(enabled: Bool = true, key: PhysicalKey = .g, skipKey: PhysicalKey = .x, allowSameZone: Bool = false,
                visibleCards: Int = 5) {
        self.enabled = enabled; self.key = key; self.skipKey = skipKey; self.allowSameZone = allowSameZone
        self.visibleCards = visibleCards
    }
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
    /// §16.3: `[favorites] list`, in file order; the effect side filters them (automatic favourites were dropped).
    public var favorites: [ZoneAddress]
    /// §16.6: lock zones overlapping windows zonepad placed.
    public var pinningEnabled: Bool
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
    /// §17.8 ZP-55: `[multi]` multi-mapping settings.
    public var multi = MultiSettings()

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
    var debug: RawDebug?
    var multi: RawMulti?

    enum CodingKeys: String, CodingKey {
        case prefix, reserved, focus, monitors, overlay, animation, presets, gap, favorites, pinning, wildcard, debug, multi
        case focusControl = "focus_control"
        case modalTimeoutMs = "modal_timeout_ms"
        case mergeReleaseGraceMs = "merge_release_grace_ms"
        case overlayDelayMs = "overlay_delay_ms"
        case cursorFollowsFocus = "cursor_follows_focus"
    }
}

private struct RawFocus: Decodable { var west, south, north, east: String? }

private struct RawMonitors: Decodable {
    var order: MonitorOrder?
    enum CodingKeys: String, CodingKey { case order }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if !c.contains(.order) { order = nil; return }
        if let s = try? c.decode(String.self, forKey: .order) {
            guard s == "left-to-right" else {
                throw DecodingError.dataCorruptedError(forKey: .order, in: c, debugDescription: "monitors.order must be \"left-to-right\" or an array of display UUIDs, got '\(s)'")
            }
            order = .leftToRight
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
    enum CodingKeys: String, CodingKey {
        case dim; case labelWhite = "label_white"; case showOnPrefix = "show_on_prefix"; case outlineWidth = "outline_width"; case labelAlpha = "label_alpha"
    }
}

/// `auto` / `auto_count` (§16.3, dropped) are unknown keys now and are ignored like any other unknown key.
private struct RawFavorites: Decodable { var list: [String]? }

private struct RawPinning: Decodable { var enabled: Bool? }

private struct RawWildcard: Decodable { var enabled: Bool? }

private struct RawDebug: Decodable {
    var placementTrace: Bool?
    enum CodingKeys: String, CodingKey { case placementTrace = "placement_trace" }
}

/// §17.8: `[multi]`.
private struct RawMulti: Decodable {
    var enabled: Bool?
    var key: String?
    var skipKey: String?
    var allowSameZone: Bool?
    var visibleCards: Int?
    enum CodingKeys: String, CodingKey {
        case enabled, key
        case skipKey = "skip_key"
        case allowSameZone = "allow_same_zone"
        case visibleCards = "visible_cards"
    }
}

/// §17.3: the window picker's chord and the label keys it shares with the window hints (§17.6).
private struct RawFocusControl: Decodable { var labels: String?; var prefix: String? }

private struct RawAnimation: Decodable {
    var mode: String?
    var durationMs: Int?
    enum CodingKeys: String, CodingKey { case mode; case durationMs = "duration_ms" }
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

    enum CodingKeys: String, CodingKey { case name, grid, cols, rows }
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

    public static func load(url: URL) throws(ConfigError) -> (ZonepadConfiguration, warnings: [String]) {
        guard FileManager.default.fileExists(atPath: url.path) else { return (.defaults, []) }
        let text: String
        do { text = try String(contentsOf: url, encoding: .utf8) }
        catch { throw ConfigError(message: "cannot read \(url.path): \(error.localizedDescription)") }
        return try parse(text)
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

    public static func parse(_ text: String) throws(ConfigError) -> (ZonepadConfiguration, warnings: [String]) {
        let raw: RawConfig
        do {
            raw = try TOMLDecoder().decode(RawConfig.self, from: text)
        } catch {
            let d = String(describing: error)
            let line = lineNumber(in: d) ?? (d.contains("monitors.order") ? lineOf(key: "order", table: "monitors", in: text) : nil)
            throw ConfigError(line: line, message: d)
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

        // A file without [focus] disables focus chords; a partial table binds only its directions.
        var focus: [Direction: KeyChord] = [:]
        if let f = raw.focus {
            if let s = f.west { focus[.west] = try globalChord(s, "focus", "west") }
            if let s = f.south { focus[.south] = try globalChord(s, "focus", "south") }
            if let s = f.north { focus[.north] = try globalChord(s, "focus", "north") }
            if let s = f.east { focus[.east] = try globalChord(s, "focus", "east") }
        }
        c.focus = focus

        if let o = raw.monitors?.order { c.monitorOrder = o }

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
            }
        }

        if let b = raw.pinning?.enabled { c.pinningEnabled = b }
        if let b = raw.wildcard?.enabled { c.wildcardEnabled = b }
        if let b = raw.debug?.placementTrace { c.placementTrace = b }

        if let text = raw.focusControl?.labels {
            do { c.focusControlLabels = try HintLabels.parse(text) } catch {
                throw err("focus_control.labels \(error.message) (1–\(HintLabels.maxCount) distinct keys, e.g. \"\(HintLabels.defaultText)\")",
                          "focus_control", "labels")
            }
        }

        if let s = raw.focusControl?.prefix {
            c.focusControlPrefix = try globalChord(s, "focus_control", "prefix")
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
                              + "\(clash.name); choose another chord for one of them")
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
            if let s = m.key { c.multi.key = try key(s, "key") }
            if let s = m.skipKey { c.multi.skipKey = try key(s, "skip_key") }
            if let n = m.visibleCards {
                guard MultiSettings.visibleCardsRange.contains(n) else {
                    throw err("multi.visible_cards must be within 1...8", "multi", "visible_cards")
                }
                c.multi.visibleCards = n
            }
        }
        // §17.8: `[multi] key` is read on the monitor numbers and `skip_key` on the zone screen; each must be free there
        if let used = MultiSettings.monitorScreenKeys(prefix: c.prefix).first(where: { $0 == c.multi.key }) {
            throw ConfigError(line: lineOf(key: "key", table: "multi", in: text) ?? lineOf(key: "prefix", table: nil, in: text),
                              message: "multi.key '\(used.name)' is already used on the monitor numbers (digits, tab, arrows, "
                                  + "grave, h j k l, f, o, return, esc, delete, the prefix key); choose another key")
        }
        if let used = MultiSettings.zoneScreenKeys.first(where: { $0 == c.multi.skipKey }) {
            throw err("multi.skip_key '\(used.name)' is already used on the zone screen (zone keys 1 2 3 q w e a s d 4–9, tab, "
                      + "arrows, return, esc, delete); choose another key", "multi", "skip_key")
        }

        if let a = raw.animation {
            if let m = a.mode {
                guard let mode = AnimationMode(rawValue: m) else {
                    throw err("animation.mode must be ghost, live or none, got '\(m)'", "animation", "mode")
                }
                c.animationMode = mode
            }
            try nonNegative(a.durationMs, "animation", "duration_ms", &c.animationDurationMs)
        }

        if let presets = raw.presets {
            for (name, result) in presets.sorted(by: { $0.key < $1.key }) {
                guard let key = PresetKey(rawValue: name) else {
                    warnings.append("presets.\(name): unknown preset key (allowed: \(PresetKey.allCases.map(\.rawValue).joined(separator: " "))), ignored")
                    continue
                }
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
        // §16.20: favourites written for the old 6-split (125/346) now point at other zones; warn, never convert
        if c.favorites.contains(where: { $0.preset == .q }), let q = c.presets[.q], let d = DefaultPresets.all[.q],
           q.hasSameLayout(as: d) {
            warnings.append("favorites: q zones follow 123/qwe since v1.1")
        }
        return (c, warnings)
    }
}

extension MultiSettings {
    /// Keys the monitor numbers already give a meaning (§16.13, §16.14, §16.17 `=` has no key name, §16.18 `o`).
    public static func monitorScreenKeys(prefix: KeyChord) -> [PhysicalKey] {
        [.digit0, .digit1, .digit2, .digit3, .digit4, .digit5, .digit6, .digit7, .digit8, .digit9,
         .tab, .left, .right, .up, .down, .grave, .h, .j, .k, .l, .f, .o, .returnKey, .escape, .delete, prefix.key]
    }
    /// Keys of the zone screen: every grid character (§16.20), the cursors, return, esc / delete.
    public static let zoneScreenKeys: [PhysicalKey] = [
        .digit1, .digit2, .digit3, .q, .w, .e, .a, .s, .d, .digit4, .digit5, .digit6, .digit7, .digit8, .digit9,
        .tab, .left, .right, .up, .down, .returnKey, .escape, .delete,
    ]
}
