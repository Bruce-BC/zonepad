import Foundation

/// A point in AX global coordinates (y down), e.g. the mouse cursor (§23.2).
public struct Point: Equatable, Codable, Sendable {
    public var x: Double, y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
}

/// §23.1 ZP-80: what the mouse may do to a window zonepad placed on a monitor.
public enum WindowMode: String, CaseIterable, Codable, Sendable {
    /// Default: placed windows move and resize freely with the mouse.
    case normal
    /// A placed window dropped with the mouse snaps to the zone under the cursor (§23.2 ZP-81).
    case magnet
    /// A placed window always goes back to the frame it was placed at (§23.3 ZP-82).
    case locked

    /// `[keys] mode_cycle`: normal → magnet → locked → normal.
    public var next: WindowMode {
        switch self {
        case .normal: return .magnet
        case .magnet: return .locked
        case .locked: return .normal
        }
    }

    /// The word the menu, the HUD and the CLI show (`Mode: Magnet`).
    public var title: String {
        switch self {
        case .normal: return "Normal"
        case .magnet: return "Magnet"
        case .locked: return "Locked"
        }
    }
}

/// §23.1: `[window_mode] default` + `[window_mode] per_monitor = { "<display uuid>" = "magnet" }`.
public struct WindowModeTable: Equatable, Sendable {
    public var defaultMode: WindowMode
    /// Display UUID → mode, over `defaultMode`.
    public var perMonitor: [String: WindowMode]

    public init(default defaultMode: WindowMode = .normal, perMonitor: [String: WindowMode] = [:]) {
        self.defaultMode = defaultMode; self.perMonitor = perMonitor
    }

    public func mode(for displayUUID: String) -> WindowMode { perMonitor[displayUUID] ?? defaultMode }

    /// The mode of each display, in the order given.
    public func modes(for displayUUIDs: [String]) -> [WindowMode] { displayUUIDs.map(mode(for:)) }

    /// §23.4: the mouse is listened to only while one of these displays is magnet or locked.
    public func needsMouse(displayUUIDs: [String]) -> Bool { modes(for: displayUUIDs).contains { $0 != .normal } }

    /// `zonepad mode <m>` without `--monitor` (and the menu's 「모든 모니터」): every monitor takes `mode`.
    /// With a display: only that one (a display equal to the default drops its own entry).
    public mutating func set(_ mode: WindowMode, display: String?) {
        guard let display else { defaultMode = mode; perMonitor = [:]; return }
        perMonitor[display] = mode == defaultMode ? nil : mode
    }

    /// §24: the settings window saved `[window_mode]` keys over this saved (menu / CLI) table — only those go back to
    /// `config`: the default when `defaultMode`, and each monitor in `monitors` (to config's own entry, or none).
    public func returning(defaultMode: Bool, monitors: Set<String>, to config: WindowModeTable) -> WindowModeTable {
        var t = self
        if defaultMode { t.defaultMode = config.defaultMode }
        for m in monitors { t.perMonitor[m] = config.perMonitor[m] }
        return t
    }

    /// `[keys] mode_cycle`: every monitor goes to the next mode after the default's (mixed monitors line up).
    public func cycled() -> WindowModeTable { WindowModeTable(default: defaultMode.next) }
}

/// §23.2: where a magnet drag lands — the monitor (1-based in the displays given), the zones of its base split and
/// their frame (gap included, like a keyboard placement).
public struct MagnetHit: Equatable, Sendable {
    public var displayIndex: Int
    public var displayID: String
    public var zones: Set<Int>
    public var frame: Rect
    public init(displayIndex: Int, displayID: String, zones: Set<Int>, frame: Rect) {
        self.displayIndex = displayIndex; self.displayID = displayID; self.zones = zones; self.frame = frame
    }
}

/// §23.2 ZP-81 magnet geometry (pure).
public enum MagnetMath {
    /// Near a zone border (this fraction of the zone's width / height) the drop covers both zones (§16.11 rule).
    public static let borderFraction = 0.15
    /// A resized window's edge snaps to a zone edge within this many points; farther edges stay.
    public static let edgeTolerance = 20.0

    /// The zone(s) under `cursor` on the display holding it, from that display's base split (`basePresets`, by display
    /// UUID); nil = the cursor is on no display, or that display has no base split (dropping there is free).
    public static func hit(cursor: Point, displays: [DisplayInfo], basePresets: [String: PresetGrid], gap: Double = 0,
                           borderFraction: Double = borderFraction) -> MagnetHit? {
        guard let i = displays.firstIndex(where: { $0.frame.contains(x: cursor.x, y: cursor.y) }),
              let grid = basePresets[displays[i].id] else { return nil }
        let usable = displays[i].visibleFrame
        // the menu bar / Dock strip counts as the nearest usable row
        let p = Point(x: min(max(cursor.x, usable.minX), usable.maxX - 0.5),
                      y: min(max(cursor.y, usable.minY), usable.maxY - 0.5))
        let cells = cellFrames(grid: grid, usable: usable)
        func zone(at q: Point) -> Int? { cells.first { $0.value.contains(x: q.x, y: q.y) }?.key }
        guard let z0 = zone(at: p), let r = cells[z0] else { return nil }
        var zones: Set<Int> = [z0]
        let bx = r.width * borderFraction, by = r.height * borderFraction
        var horizontal: Int?, vertical: Int?
        if p.x - r.minX < bx { horizontal = zone(at: Point(x: r.minX - 1, y: p.y)) }
        else if r.maxX - p.x < bx { horizontal = zone(at: Point(x: r.maxX + 1, y: p.y)) }
        if p.y - r.minY < by { vertical = zone(at: Point(x: p.x, y: r.minY - 1)) }
        else if r.maxY - p.y < by { vertical = zone(at: Point(x: p.x, y: r.maxY + 1)) }
        if let h = horizontal { zones.insert(h) }
        if let v = vertical { zones.insert(v) }
        guard let all = grid.enclosingZones(for: zones), let rect = grid.rectangle(for: all) else { return nil }
        let frame = LayoutEngine.frame(for: rect, in: grid, usable: usable, gap: gap)
        return MagnetHit(displayIndex: i + 1, displayID: displays[i].id, zones: all, frame: frame)
    }

    /// The frame a drop at `cursor` lands on; nil = free.
    public static func target(cursor: Point, displays: [DisplayInfo], basePresets: [String: PresetGrid],
                              gap: Double = 0, borderFraction: Double = borderFraction) -> Rect? {
        hit(cursor: cursor, displays: displays, basePresets: basePresets, gap: gap, borderFraction: borderFraction)?.frame
    }

    /// §23.2 resize: each edge of `frame` moves to the nearest zone edge of the same side (left to a zone's left …)
    /// of the base split, when it is within `tolerance`; the others stay.
    public static func snapEdges(frame: Rect, grid: PresetGrid, usable: Rect, gap: Double = 0,
                                 tolerance: Double = edgeTolerance) -> Rect {
        let zoneFrames = grid.zones.compactMap { z in grid.cells(of: z).map { LayoutEngine.frame(for: $0, in: grid, usable: usable, gap: gap) } }
        func snap(_ v: Double, _ candidates: [Double]) -> Double {
            guard let best = candidates.min(by: { abs($0 - v) < abs($1 - v) }), abs(best - v) <= tolerance else { return v }
            return best
        }
        let minX = snap(frame.minX, zoneFrames.map(\.minX)), maxX = snap(frame.maxX, zoneFrames.map(\.maxX))
        let minY = snap(frame.minY, zoneFrames.map(\.minY)), maxY = snap(frame.maxY, zoneFrames.map(\.maxY))
        guard maxX > minX, maxY > minY else { return frame }
        return Rect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Each zone's cells without gaps (hit testing: no dead strip between zones).
    static func cellFrames(grid: PresetGrid, usable: Rect) -> [Int: Rect] {
        var out: [Int: Rect] = [:]
        for z in grid.zones {
            if let c = grid.cells(of: z) { out[z] = LayoutEngine.frame(for: c, in: grid, usable: usable, gap: 0) }
        }
        return out
    }
}

/// §23.3 ZP-82 fight guard: a locked window zonepad had to put back more than `maxReverts` times within `windowMs` is
/// released (ZE305) instead of fought over forever.
public struct RevertBudget: Equatable, Sendable {
    public static let maxReverts = 5
    public static let windowMs: Millis = 10_000
    private var times: [Millis] = []
    public init() {}

    /// Records a revert at `t` and says whether it may run; false = the budget is spent (release the lock).
    public mutating func allow(at t: Millis) -> Bool {
        times.removeAll { t - $0 >= Self.windowMs }
        guard times.count < Self.maxReverts else { return false }
        times.append(t)
        return true
    }
}
