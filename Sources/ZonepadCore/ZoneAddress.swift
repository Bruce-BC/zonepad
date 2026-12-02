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
