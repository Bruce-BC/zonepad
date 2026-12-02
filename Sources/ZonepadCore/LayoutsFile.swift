import Foundation
import TOMLDecoder

/// spec §16.17 / §16.18: `~/.config/zonepad/layouts.toml`, the file the app writes for the split editor (custom splits,
/// also over one of the nine) and the order editor (display UUIDs). The user's `config.toml` is never rewritten
/// (comments and layout stay); on the same key `config.toml` wins (`ConfigurationLoader.load(url:layoutsURL:)`).
public enum LayoutsFile {
    public struct Contents: Equatable, Sendable {
        public var presets: [PresetKey: PresetGrid]
        /// The editor's order, always `.uuids`; nil = none saved (the base order of `config.toml` applies).
        public var order: MonitorOrder?
        public init(presets: [PresetKey: PresetGrid] = [:], order: MonitorOrder? = nil) {
            self.presets = presets; self.order = order
        }
    }

    private struct Raw: Decodable {
        var monitors: RawMonitors?
        var presets: [String: RawPreset]?
    }
    private struct RawMonitors: Decodable { var order: [String]? }
    private struct RawPreset: Decodable {
        var name: String?
        var grid: [String]
        var cols: [Double]?
        var rows: [Double]?
    }

    /// The file's splits and order; an absent file is empty. Throws `ConfigError` when it cannot be read or a split is
    /// invalid (the loader turns that into a warning: the app wrote this file, the user's config still loads).
    public static func load(url: URL) throws(ConfigError) -> Contents {
        guard FileManager.default.fileExists(atPath: url.path) else { return Contents() }
        let raw: Raw
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            raw = try TOMLDecoder().decode(Raw.self, from: text)
        } catch {
            throw ConfigError(message: "cannot read \(url.lastPathComponent): \(error)")
        }
        var out = Contents()
        for (name, p) in raw.presets ?? [:] {
            guard let key = PresetKey(rawValue: name) else { throw ConfigError(message: "presets.\(name): unknown preset key") }
            do {
                out.presets[key] = try PresetGrid(name: p.name ?? "custom-\(name)", rows: p.grid, columnWeights: p.cols,
                                                  rowWeights: p.rows)
            } catch {
                throw ConfigError(message: "presets.\(name): invalid grid (\(error))")
            }
        }
        if let ids = raw.monitors?.order { out.order = .uuids(ids) }
        return out
    }

    /// Writes `contents` atomically (a new file renamed over the old one), creating the folder when needed.
    public static func save(_ contents: Contents, url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text(contents).utf8).write(to: url, options: .atomic)
    }

    /// Read, change, write (atomically) — the editors' and the CLI's one way to touch the file.
    public static func update(url: URL, _ change: (inout Contents) -> Void) throws {
        var contents = try load(url: url)
        change(&contents)
        try save(contents, url: url)
    }

    static func text(_ c: Contents) -> String {
        var lines = ["# zonepad layouts — written by the split editor and the monitor order editor.",
                     "# Edit config.toml instead: on the same key config.toml wins."]
        if case .uuids(let ids)? = c.order {
            lines += ["", "[monitors]", "order = [\(ids.map(quoted).joined(separator: ", "))]"]
        }
        for key in PresetKey.allCases {
            guard let g = c.presets[key] else { continue }
            lines += ["", "[presets.\(key.rawValue)]",
                      "name = \(quoted(g.name))",
                      "grid = [\(g.rowSpecs.map(quoted).joined(separator: ", "))]",
                      "cols = [\(g.columnWeights.map(number).joined(separator: ", "))]",
                      "rows = [\(g.rowWeights.map(number).joined(separator: ", "))]"]
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// A TOML basic string.
    private static func quoted(_ s: String) -> String {
        var out = "\""
        for ch in s.unicodeScalars {
            switch ch {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\t": out += "\\t"
            case "\r": out += "\\r"
            default:
                if ch.value < 0x20 || ch.value == 0x7F { out += String(format: "\\u%04X", ch.value) } else { out.unicodeScalars.append(ch) }
            }
        }
        return out + "\""
    }

    /// Always with a decimal point, so the file reads back as floats.
    private static func number(_ v: Double) -> String {
        let s = String(v)
        return s.contains(".") || s.contains("e") ? s : s + ".0"
    }
}
