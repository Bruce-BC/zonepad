public enum MonitorChoice: Equatable, Hashable, Codable, Sendable {
    case current
    case index(Int)
}

public struct ZoneAddress: Equatable, Codable, Sendable {
    public var monitor: MonitorChoice
    public var preset: PresetKey
    public var zones: Set<Int>

    public init(monitor: MonitorChoice, preset: PresetKey, zones: Set<Int>) {
        self.monitor = monitor; self.preset = preset; self.zones = zones
    }

    /// Format: `<monitor>.<preset>.<zone characters>`, e.g. `1.3.12`; monitor `0` = current. Zone characters are the
    /// §16.20 slots: `1 2 3 q w e a s d` or the digits `4`–`9` (`2.q.1w` == `2.q.15`).
    public static func parse(_ text: String) -> ZoneAddress? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3 else { return nil }
        guard !parts[0].isEmpty, parts[0].allSatisfy({ $0.isASCII && $0.isNumber }), let m = Int(parts[0]) else { return nil }
        guard let preset = PresetKey(rawValue: parts[1]) else { return nil }
        guard !parts[2].isEmpty else { return nil }
        var zones = Set<Int>()
        for ch in parts[2] {
            guard ch.isASCII, let n = ZoneSlots.slot(for: ch) else { return nil }
            zones.insert(n)
        }
        return ZoneAddress(monitor: m == 0 ? .current : .index(m), preset: preset, zones: zones)
    }

    /// Digit form (slots ascending), for callers without the preset's grid.
    public var text: String { text(using: nil) }

    /// §16.20: the zones as the grid writes them, in reading order (`2.q.12qw`); the digit form without a grid.
    public func text(using grid: PresetGrid?) -> String {
        let m: Int
        switch monitor {
        case .current: m = 0
        case .index(let i): m = i
        }
        let z: String
        if let grid, zones.allSatisfy({ grid.cells(of: $0) != nil }) {
            z = String(grid.readingOrder.filter(zones.contains).map { grid.label(for: $0) })
        } else {
            z = zones.sorted().map(String.init).joined()
        }
        return "\(m).\(preset.rawValue).\(z)"
    }
}

/// §16.24 ZP-98: the default 4-way split's keys moved from `12/34` to `12/qw` (v1.1). An address that still writes the
/// digit `3` or `4` for preset 3 meant the old grid's zones: `3` is no zone now, and `4` (§16.20: the slot of `q`) is
/// the bottom-left zone instead of the bottom-right one. While preset 3 is the default grid such an address is never
/// placed as it reads — favourites get a warning line (not converted), the CLI and the settings window refuse it and
/// name the new letters. A user-written `[presets.3] grid` (even `["12","34"]`) keeps its own meaning.
public enum QuarterKeys {
    public struct OldAddress: Equatable, Sendable {
        /// The address in the new letters (`1.3.34` → `1.3.qw`).
        public var suggestion: String
        /// `zone 4 is now w` · `zones 3 4 are now q w`.
        public var note: String
    }

    public static let favouritesWarning = "favorites: preset 3 zones follow 12/qw since v1.1 — 3 → q, 4 → w"
    private static let moved: [Character: Character] = ["3": "q", "4": "w"]

    /// Whether preset 3 is still the default `12/qw` grid (the only case the old digits are ambiguous).
    public static func isDefaultGrid(_ presets: [PresetKey: PresetGrid]) -> Bool {
        guard let grid = presets[.three], let d = DefaultPresets.all[.three] else { return false }
        return grid.hasSameLayout(as: d)
    }

    /// nil unless `text` is a preset-3 address with the digit `3` or `4` while preset 3 is the default grid.
    public static func oldAddress(_ text: String, presets: [PresetKey: PresetGrid]) -> OldAddress? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[1] == "3", ZoneAddress.parse(text) != nil, isDefaultGrid(presets) else { return nil }
        let old = parts[2].filter { moved[$0] != nil }
        guard !old.isEmpty else { return nil }
        let digits = Array(Set(old)).sorted()
        let letters = digits.map { String(moved[$0]!) }
        let note = digits.count == 1
            ? "zone \(digits[0]) is now \(letters[0])"
            : "zones \(digits.map(String.init).joined(separator: " ")) are now \(letters.joined(separator: " "))"
        let zones = String(parts[2].map { moved[$0] ?? $0 })
        return OldAddress(suggestion: "\(parts[0]).3.\(zones)", note: note)
    }
}
