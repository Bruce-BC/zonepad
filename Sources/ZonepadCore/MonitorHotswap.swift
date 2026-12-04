import Foundation

/// spec §30 ZP-108: where each window of two monitors goes when the monitors swap their windows. Planned from the frames
/// the OS reports now (DIRECTIVES §7 ①) — no remembered placement is needed.
public enum MonitorHotswap {
    /// One window's move: `monitor` = the monitor it leaves (1-based), `frame` = where it goes on the other one.
    public struct Move: Equatable, Sendable {
        public var window: WindowSnapshot
        public var monitor: Int
        public var frame: Rect
        public init(window: WindowSnapshot, monitor: Int, frame: Rect) {
            self.window = window; self.monitor = monitor; self.frame = frame
        }
    }

    /// The moves of every listed window whose frame centre is on monitor `a` or `b` (1-based in `displays`, the
    /// monitor order); windows elsewhere are left out. Front-to-back order of `windows` is kept.
    public static func plan(windows: [WindowSnapshot], displays: [DisplayInfo], _ a: Int, _ b: Int,
                            presets: [PresetKey: PresetGrid], gap: Double, tolerance: Double) -> [Move] {
        guard a != b, displays.indices.contains(a - 1), displays.indices.contains(b - 1) else { return [] }
        return windows.compactMap { w in
            guard let i = MonitorOrdering.index(containing: (w.frame.midX, w.frame.midY), in: displays),
                  i == a || i == b else { return nil }
            let from = displays[i - 1].visibleFrame, to = displays[(i == a ? b : a) - 1].visibleFrame
            return Move(window: w, monitor: i,
                        frame: target(for: w.frame, from: from, to: to, presets: presets, gap: gap, tolerance: tolerance))
        }
    }

    /// §30.3: a frame on a zone of `from` (every edge within `tolerance` of a cell rectangle of a preset, merged cells
    /// included) goes to the same cell rectangle of `to`; any other frame keeps its size and its centre's place in
    /// proportion (§30.10 ②: a size change between monitors of other sizes is what fixed-size apps refuse).
    public static func target(for frame: Rect, from: Rect, to: Rect, presets: [PresetKey: PresetGrid], gap: Double,
                              tolerance: Double) -> Rect {
        if let match = zone(of: frame, in: from, presets: presets, gap: gap, tolerance: tolerance) {
            return LayoutEngine.frame(for: match.cells, in: match.grid, usable: to, gap: gap)
        }
        return frame.carried(from: from, to: to)
    }

    /// The first preset (key order `1 2 3 q w e a s d`, then the custom `z x c`) and cell rectangle (fewest cells
    /// first) whose frame on `usable` matches `frame` within `tolerance` on every edge.
    public static func zone(of frame: Rect, in usable: Rect, presets: [PresetKey: PresetGrid], gap: Double,
                            tolerance: Double) -> (grid: PresetGrid, cells: CellRect)? {
        for key in PresetKey.allCases {
            guard let grid = presets[key] else { continue }
            for cells in rectangles(columns: grid.columns, rows: grid.rows) {
                let f = LayoutEngine.frame(for: cells, in: grid, usable: usable, gap: gap)
                if near(f, frame, tolerance) { return (grid, cells) }
            }
        }
        return nil
    }

    /// Every cell rectangle of a `columns` × `rows` grid, fewest cells first (then top-left first).
    static func rectangles(columns: Int, rows: Int) -> [CellRect] {
        var all: [CellRect] = []
        for h in 1...max(1, rows) {
            for w in 1...max(1, columns) {
                for row in 0...(rows - h) {
                    for col in 0...(columns - w) { all.append(CellRect(col: col, row: row, width: w, height: h)) }
                }
            }
        }
        return all.enumerated().sorted {
            let a = $0.element.width * $0.element.height, b = $1.element.width * $1.element.height
            return a != b ? a < b : $0.offset < $1.offset
        }.map(\.element)
    }

    static func near(_ a: Rect, _ b: Rect, _ tolerance: Double) -> Bool {
        abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance
            && abs(a.maxX - b.maxX) <= tolerance && abs(a.maxY - b.maxY) <= tolerance
    }
}

extension Rect {
    /// §30.10 ②: this frame carried from `from` (a display's visible frame) to `to` with its own size — only an edge
    /// longer than `to` is cut to `to` — its centre at the same proportion of `to`, then pushed inside `to`. Whole
    /// points. Equal sizes = moved along (as `projected`).
    public func carried(from: Rect, to: Rect) -> Rect {
        if from.width == to.width, from.height == to.height { return projected(from: from, to: to) }
        let w = Swift.min(width, to.width), h = Swift.min(height, to.height)
        let px = from.width > 0 ? (midX - from.x) / from.width : 0.5
        let py = from.height > 0 ? (midY - from.y) / from.height : 0.5
        var nx = (to.x + px * to.width - w / 2).rounded(), ny = (to.y + py * to.height - h / 2).rounded()
        nx = Swift.max(to.x, Swift.min(nx, to.maxX - w))
        ny = Swift.max(to.y, Swift.min(ny, to.maxY - h))
        return Rect(x: nx, y: ny, width: w, height: h)
    }

    /// This frame relative to `from` (a display's visible frame) placed the same way in `to`: moved along when only the
    /// origin changed, scaled when the size changed (whole points). §23.3 locks and §30 hotswap share it.
    public func projected(from: Rect, to: Rect) -> Rect {
        if from.width == to.width, from.height == to.height {
            return Rect(x: x - from.x + to.x, y: y - from.y + to.y, width: width, height: height)
        }
        let sx = from.width > 0 ? to.width / from.width : 1, sy = from.height > 0 ? to.height / from.height : 1
        let minX = ((self.minX - from.x) * sx + to.x).rounded(), maxX = ((self.maxX - from.x) * sx + to.x).rounded()
        let minY = ((self.minY - from.y) * sy + to.y).rounded(), maxY = ((self.maxY - from.y) * sy + to.y).rounded()
        return Rect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}
