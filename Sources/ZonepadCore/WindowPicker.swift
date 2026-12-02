/// spec §17 ZP-40: the focus-control window picker's pure part — which window gets which label key and where
/// its card sits. The Kit side lists the windows, draws the cards and raises the pick; nothing here assumes a
/// single selection (§17.8 multi-mapping will reuse `assign` / `grid` with several picks).

/// A window the picker can show: the same on-screen snapshot `list windows` and the hints use.
public typealias PickerWindow = WindowSnapshot

/// One card of the picker. `frame`: the card's place in its monitor's grid (AX coordinates); `label`: its key,
/// nil from the (`labels.count` + 1)-th window on (the card is shown dimmed and cannot be picked).
public struct PickerCard: Equatable, Sendable {
    public var window: PickerWindow
    /// 1-based index of the monitor the card is shown on (the one holding the window's centre).
    public var monitor: Int
    public var label: PhysicalKey?
    public var frame: Rect
    public init(window: PickerWindow, monitor: Int, label: PhysicalKey?, frame: Rect) {
        self.window = window; self.monitor = monitor; self.label = label; self.frame = frame
    }
}

public enum WindowPicker {
    /// §17.3: card gap and margin in points.
    public static let gap = 16.0

    /// Cards in label order: monitor index → top → bottom → left → right (window frame minY, then minX); the
    /// first `labels.count` get the labels in order. `displays` in monitor order; a window whose centre is on no
    /// display goes to the nearest one; no displays → no cards. Each monitor's cards fill that monitor's usable
    /// area as a `grid` in the same order, each keeping its window's aspect (`fit`).
    public static func assign(windows: [PickerWindow], displays: [DisplayInfo], labels: [PhysicalKey]) -> [PickerCard] {
        guard !displays.isEmpty else { return [] }
        let placed = windows.map { (window: $0, monitor: monitor(of: $0.frame, in: displays)) }
        let ordered = placed.sorted { a, b in
            if a.monitor != b.monitor { return a.monitor < b.monitor }
            if a.window.frame.minY != b.window.frame.minY { return a.window.frame.minY < b.window.frame.minY }
            if a.window.frame.minX != b.window.frame.minX { return a.window.frame.minX < b.window.frame.minX }
            return a.window.id < b.window.id  // stable for identical frames
        }
        var cells: [Int: [Rect]] = [:]
        for m in Set(ordered.map(\.monitor)) {
            cells[m] = grid(count: ordered.filter { $0.monitor == m }.count, in: displays[m - 1].visibleFrame)
        }
        var rank: [Int: Int] = [:]
        return ordered.enumerated().map { i, entry in
            let r = rank[entry.monitor, default: 0]
            rank[entry.monitor] = r + 1
            let cell = cells[entry.monitor]![r]
            return PickerCard(window: entry.window, monitor: entry.monitor, label: i < labels.count ? labels[i] : nil,
                              frame: fit(entry.window.frame, in: cell))
        }
    }

    /// `count` cells in row-major order inside `usable` (inset by `gap`), `gap` apart: columns = ceil(sqrt(n)),
    /// rows = ceil(n / columns). A short last row is centred.
    public static func grid(count n: Int, in usable: Rect, gap: Double = WindowPicker.gap) -> [Rect] {
        guard n > 0 else { return [] }
        let cols = Int(Double(n).squareRoot().rounded(.up))
        let rows = (n + cols - 1) / cols
        let inner = Rect(x: usable.x + gap, y: usable.y + gap,
                         width: max(0, usable.width - 2 * gap), height: max(0, usable.height - 2 * gap))
        let w = max(0, (inner.width - gap * Double(cols - 1)) / Double(cols))
        let h = max(0, (inner.height - gap * Double(rows - 1)) / Double(rows))
        return (0..<n).map { i in
            let row = i / cols, col = i % cols
            let inRow = row == rows - 1 ? n - row * cols : cols
            let shift = Double(cols - inRow) * (w + gap) / 2  // centre a short last row
            return Rect(x: inner.x + shift + Double(col) * (w + gap), y: inner.y + Double(row) * (h + gap), width: w, height: h)
        }
    }

    /// Smallest card (Task 5 review): a tiny window still gets room for its badge, icon and title.
    public static let minimumCard = (width: 160.0, height: 120.0)

    /// The largest rect with `window`'s aspect inside `cell`, centred, never larger than the window itself
    /// (a small window keeps its size, like Mission Control) unless that is below `minimumCard`: then it grows,
    /// aspect kept, until it is at least that big or touches the cell. A degenerate window fills the cell.
    public static func fit(_ window: Rect, in cell: Rect) -> Rect {
        guard window.width > 0, window.height > 0 else { return cell }
        let grow = max(1, minimumCard.width / window.width, minimumCard.height / window.height)
        let scale = min(cell.width / window.width, cell.height / window.height, grow)
        let w = window.width * scale, h = window.height * scale
        return Rect(x: cell.midX - w / 2, y: cell.midY - h / 2, width: w, height: h)
    }

    /// 1-based monitor holding the frame's centre, else the display whose frame is nearest to it. `displays` must not
    /// be empty. Public for the Mission Control thumbnails (§20.2), which follow the same label order.
    public static func monitor(of frame: Rect, in displays: [DisplayInfo]) -> Int {
        if let i = MonitorOrdering.index(containing: (frame.midX, frame.midY), in: displays) { return i }
        func distance(_ d: DisplayInfo) -> Double {
            let dx = max(d.frame.minX - frame.midX, 0, frame.midX - d.frame.maxX)
            let dy = max(d.frame.minY - frame.midY, 0, frame.midY - d.frame.maxY)
            return dx * dx + dy * dy
        }
        let best = displays.indices.min { distance(displays[$0]) < distance(displays[$1]) }!
        return best + 1
    }
}
