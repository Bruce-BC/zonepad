import Foundation

public struct DisplayInfo: Equatable, Codable, Sendable {
    public var id: String
    public var frame: Rect
    public var visibleFrame: Rect
    /// §16.18: the display's name (`zonepad list monitors`); nil = not known.
    public var name: String?
    public init(id: String, frame: Rect, visibleFrame: Rect, name: String? = nil) {
        self.id = id; self.frame = frame; self.visibleFrame = visibleFrame; self.name = name
    }
}

/// §16.12: a display's shape, judged on its visible frame (width ≥ height → landscape).
public enum Orientation: String, Codable, Sendable {
    case landscape, portrait
    public static func of(width: Double, height: Double) -> Orientation { width >= height ? .landscape : .portrait }
}

public enum MonitorOrdering {
    /// Left to right by `frame.minX`; equal x → smaller y (higher on screen) first; identical origin → by id,
    /// so mirrored displays keep one order whatever order the system lists them in.
    /// `.uuids` pins listed displays first (in list order, unknown UUIDs ignored), rest left to right.
    /// `.topToBottom` (§16.18): by `frame.minY`, equal y → smaller x first, identical origin → by id.
    public static func ordered(_ displays: [DisplayInfo], order: MonitorOrder) -> [DisplayInfo] {
        let sorted = displays.sorted {
            if $0.frame.minX != $1.frame.minX { return $0.frame.minX < $1.frame.minX }
            if $0.frame.minY != $1.frame.minY { return $0.frame.minY < $1.frame.minY }
            return $0.id < $1.id
        }
        switch order {
        case .leftToRight:
            return sorted
        case .topToBottom:
            return displays.sorted {
                if $0.frame.minY != $1.frame.minY { return $0.frame.minY < $1.frame.minY }
                if $0.frame.minX != $1.frame.minX { return $0.frame.minX < $1.frame.minX }
                return $0.id < $1.id
            }
        case .uuids(let ids):
            var result: [DisplayInfo] = []
            var used = Set<String>()
            for id in ids {
                if !used.contains(id), let d = sorted.first(where: { $0.id == id }) {
                    result.append(d); used.insert(id)
                }
            }
            return result + sorted.filter { !used.contains($0.id) }
        }
    }

    /// 1-based index of the display whose frame contains the point.
    public static func index(containing point: (x: Double, y: Double), in ordered: [DisplayInfo]) -> Int? {
        ordered.firstIndex { $0.frame.contains(x: point.x, y: point.y) }.map { $0 + 1 }
    }
}

public enum PlacementError: Error, Equatable {
    case monitorOutOfRange(Int)
    case presetUnavailable(PresetKey)
    case notRectangle(Set<Int>)
    case noCurrentMonitor
}

public enum PlacementPlanner {
    public static func target(
        for address: ZoneAddress, displays ordered: [DisplayInfo], currentIndex: Int?,
        configuration: ZonepadConfiguration
    ) throws(PlacementError) -> (monitorIndex: Int, frame: Rect) {
        let index: Int
        switch address.monitor {
        case .current:
            guard let c = currentIndex else { throw .noCurrentMonitor }
            index = c
        case .index(let i):
            index = i
        }
        guard index >= 1, index <= ordered.count else { throw .monitorOutOfRange(index) }
        guard let grid = configuration.presets[address.preset] else { throw .presetUnavailable(address.preset) }
        guard let cells = grid.rectangle(for: address.zones) else { throw .notRectangle(address.zones) }
        let frame = LayoutEngine.frame(
            for: cells, in: grid, usable: ordered[index - 1].visibleFrame, gap: configuration.gap)
        return (index, frame)
    }
}
