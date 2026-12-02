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

    /// Format: `<monitor>.<preset>.<zone digits>`, e.g. `1.3.12`; monitor `0` = current.
    public static func parse(_ text: String) -> ZoneAddress? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3 else { return nil }
        guard !parts[0].isEmpty, parts[0].allSatisfy({ $0.isASCII && $0.isNumber }), let m = Int(parts[0]) else { return nil }
        guard let preset = PresetKey(rawValue: parts[1]) else { return nil }
        guard !parts[2].isEmpty else { return nil }
        var zones = Set<Int>()
        for ch in parts[2] {
            guard ch.isASCII, let d = ch.wholeNumberValue, d >= 1 else { return nil }
            zones.insert(d)
        }
        return ZoneAddress(monitor: m == 0 ? .current : .index(m), preset: preset, zones: zones)
    }

    public var text: String {
        let m: Int
        switch monitor {
        case .current: m = 0
        case .index(let i): m = i
        }
        return "\(m).\(preset.rawValue).\(zones.sorted().map(String.init).joined())"
    }
}
