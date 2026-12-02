import Foundation
import TOMLDecoder

public enum MonitorOrder: Equatable, Sendable {
    case leftToRight
    case uuids([String])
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
        presets: DefaultPresets.all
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
    var presets: [String: RawPreset]?

    enum CodingKeys: String, CodingKey {
        case prefix, reserved, focus, monitors, overlay, animation, presets, gap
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
    enum CodingKeys: String, CodingKey { case dim; case labelWhite = "label_white" }
}

private struct RawAnimation: Decodable {
    var mode: String?
    var durationMs: Int?
    enum CodingKeys: String, CodingKey { case mode; case durationMs = "duration_ms" }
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

    public static func parse(_ text: String) throws(ConfigError) -> (ZonepadConfiguration, warnings: [String]) {
        let raw: RawConfig
        do {
            raw = try TOMLDecoder().decode(RawConfig.self, from: text)
        } catch {
            let d = String(describing: error)
            throw ConfigError(line: lineNumber(in: d), message: d)
        }

        var c = ZonepadConfiguration.defaults
        var warnings: [String] = []

        func chord(_ s: String, _ field: String) throws(ConfigError) -> KeyChord {
            do { return try KeyChord.parse(s) }
            catch { throw ConfigError(message: "\(field): \(error.message)") }
        }
        func nonNegative(_ v: Int?, _ field: String, _ target: inout Int) throws(ConfigError) {
            guard let v else { return }
            guard v >= 0 else { throw ConfigError(message: "\(field) must be >= 0") }
            target = v
        }

        if let s = raw.prefix { c.prefix = try chord(s, "prefix") }
        try nonNegative(raw.modalTimeoutMs, "modal_timeout_ms", &c.modalTimeoutMs)
        try nonNegative(raw.mergeReleaseGraceMs, "merge_release_grace_ms", &c.mergeReleaseGraceMs)
        try nonNegative(raw.overlayDelayMs, "overlay_delay_ms", &c.overlayDelayMs)
        if let g = raw.gap {
            guard g >= 0 else { throw ConfigError(message: "gap must be >= 0") }
            c.gap = g
        }
        if let b = raw.cursorFollowsFocus { c.cursorFollowsFocus = b }
        if let r = raw.reserved {
            var list: [KeyChord] = []
            for s in r { list.append(try chord(s, "reserved")) }
            c.reserved = list
        }

        // A file without [focus] disables focus chords; a partial table binds only its directions.
        var focus: [Direction: KeyChord] = [:]
        if let f = raw.focus {
            if let s = f.west { focus[.west] = try chord(s, "focus.west") }
            if let s = f.south { focus[.south] = try chord(s, "focus.south") }
            if let s = f.north { focus[.north] = try chord(s, "focus.north") }
            if let s = f.east { focus[.east] = try chord(s, "focus.east") }
        }
        c.focus = focus

        if let o = raw.monitors?.order { c.monitorOrder = o }

        if let o = raw.overlay {
            if let d = o.dim {
                guard (0...1).contains(d) else { throw ConfigError(message: "overlay.dim must be within 0...1") }
                c.overlayDim = d
            }
            if let w = o.labelWhite {
                guard (0...1).contains(w) else { throw ConfigError(message: "overlay.label_white must be within 0...1") }
                c.labelWhite = w
            }
        }

        if let a = raw.animation {
            if let m = a.mode {
                guard let mode = AnimationMode(rawValue: m) else {
                    throw ConfigError(message: "animation.mode must be ghost, live or none, got '\(m)'")
                }
                c.animationMode = mode
            }
            try nonNegative(a.durationMs, "animation.duration_ms", &c.animationDurationMs)
        }

        if let presets = raw.presets {
            for (name, p) in presets.sorted(by: { $0.key < $1.key }) {
                guard let key = PresetKey(rawValue: name) else {
                    warnings.append("presets.\(name): unknown preset key (allowed: \(PresetKey.allCases.map(\.rawValue).joined(separator: " "))), ignored")
                    continue
                }
                do {
                    c.presets[key] = try PresetGrid(
                        name: p.name ?? DefaultPresets.all[key]?.name ?? name,
                        rows: p.grid, columnWeights: p.cols, rowWeights: p.rows)
                } catch {
                    c.presets[key] = nil
                    warnings.append("presets.\(name): invalid grid (\(error)), preset removed")
                }
            }
        }
        return (c, warnings)
    }
}
