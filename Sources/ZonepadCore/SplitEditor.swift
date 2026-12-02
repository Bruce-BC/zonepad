/// spec §16.17 ZP-46: the keyboard-only split editor — a pure value type the key machine drives (§20.1 keys).
/// Stages: size (columns 1–6 × rows 1–4) → paint (zones 1–9 over a rectangle selection) → weights → save.
public struct GridCell: Hashable, Sendable {
    public var col: Int
    public var row: Int
    public init(col: Int, row: Int) { self.col = col; self.row = row }
}

public enum SplitEditorStage: String, Equatable, Sendable { case size, paint, weights }

/// Why the editor refused a key (the effect side beeps).
public enum SplitEditorRefusal: Equatable, Sendable {
    /// A size, cursor or weight limit.
    case atLimit
    /// The grid is not valid (a zone that is no rectangle, an empty cell): no step to the weights, no save.
    case invalidGrid
    /// The key means nothing in this stage.
    case unexpectedKey
}

public enum SplitEditorEffect: Equatable, Sendable {
    /// The editor changed (redraw).
    case changed
    case rejected(SplitEditorRefusal)
    /// confirm in the weights stage: this grid is saved.
    case save(PresetGrid)
    /// `x` in the size stage: the slot is cleared (a custom slot empties, one of the nine goes back to its default).
    case clear
    /// esc (or delete) in the size stage: the editor closes without saving.
    case exit
}

public struct SplitEditor: Equatable, Sendable {
    public static let columnRange = 1...6
    public static let rowRange = 1...4
    public static let weightStep = 0.25
    public static let weightRange = 0.25...4.0

    public let name: String
    /// `[keys] confirm` (return stays its alias).
    public let confirmKey: PhysicalKey
    public private(set) var stage: SplitEditorStage = .size
    /// Zone slot of each cell, `grid[row][col]`; nil = empty.
    public private(set) var grid: [[Int?]]
    public private(set) var cols: [Double]
    public private(set) var rows: [Double]
    public private(set) var cursor = GridCell(col: 0, row: 0)
    /// The corner the shift moves started from; equal to the cursor when nothing is extended.
    public private(set) var anchor = GridCell(col: 0, row: 0)
    /// The characters the existing grid wrote per slot (`q` for slot 4 in `123/qwe`), kept on save.
    private let labels: [Int: Character]

    /// `existing` nil = a new slot (1 × 1, zone 1) named `name`; otherwise its cells, weights, name and letters.
    public init(existing: PresetGrid?, name: String = "custom", confirm: PhysicalKey = .space) {
        confirmKey = confirm
        if let g = existing {
            self.name = g.name
            grid = g.slotRows.map { $0.map { Optional($0) } }
            cols = g.columnWeights
            rows = g.rowWeights
            var l: [Int: Character] = [:]
            for z in g.zones { l[z] = g.label(for: z) }
            labels = l
        } else {
            self.name = name
            grid = [[1]]
            cols = [1]
            rows = [1]
            labels = [:]
        }
    }

    public var columnCount: Int { cols.count }
    public var rowCount: Int { rows.count }

    /// The character a slot is drawn and saved as: the existing grid's letter, else its digit.
    public func label(for slot: Int) -> Character { labels[slot] ?? Character(String(slot)) }

    /// The rectangle between the anchor and the cursor.
    public var selection: Set<GridCell> {
        var out = Set<GridCell>()
        for r in min(anchor.row, cursor.row)...max(anchor.row, cursor.row) {
            for c in min(anchor.col, cursor.col)...max(anchor.col, cursor.col) { out.insert(GridCell(col: c, row: r)) }
        }
        return out
    }

    public var emptyCells: Set<GridCell> {
        var out = Set<GridCell>()
        for (r, row) in grid.enumerated() { for (c, v) in row.enumerated() where v == nil { out.insert(GridCell(col: c, row: r)) } }
        return out
    }

    /// Cells of every zone whose cells do not fill their bounding rectangle (drawn with a red border).
    public var nonRectangularCells: Set<GridCell> {
        var cells: [Int: [GridCell]] = [:]
        for (r, row) in grid.enumerated() {
            for (c, v) in row.enumerated() { if let v { cells[v, default: []].append(GridCell(col: c, row: r)) } }
        }
        var out = Set<GridCell>()
        for list in cells.values {
            let w = list.map(\.col).max()! - list.map(\.col).min()! + 1
            let h = list.map(\.row).max()! - list.map(\.row).min()! + 1
            if w * h != list.count { out.formUnion(list) }
        }
        return out
    }

    /// The grid through `PresetGrid`'s own validation (§16.17: the existing grid rules), or why not.
    public func validated() -> Result<PresetGrid, GridError> {
        guard emptyCells.isEmpty else { return .failure(.emptyCells) }
        let specs = grid.map { row in row.map { String(label(for: $0!)) }.joined(separator: " ") }
        do { return .success(try PresetGrid(name: name, rows: specs, columnWeights: cols, rowWeights: rows)) }
        catch { return .failure(error) }
    }

    // MARK: - keys (§20.1: left-hand key, then the aliases)

    /// w a s d (north, west, south, east), aliases arrows and `h j k l`.
    static func direction(of key: PhysicalKey) -> Direction? {
        switch key {
        case .w, .up, .k: .north
        case .a, .left, .h: .west
        case .s, .down, .j: .south
        case .d, .right, .l: .east
        default: nil
        }
    }

    public mutating func handle(_ key: PhysicalKey, modifiers: Modifiers) -> SplitEditorEffect {
        let shift = modifiers.contains(.shift)
        if key == .escape { return back() }
        if key == confirmKey || key == .returnKey { return confirm() }
        switch stage {
        case .size:
            if key == .x { return .clear }
            if key == .delete { return back() }  // never a slot wipe: `x` alone clears
            guard let d = Self.direction(of: key) else { return .rejected(.unexpectedKey) }
            return resize(d)
        case .paint:
            if let d = Self.direction(of: key) { return move(d, extend: shift) }
            if let n = zoneNumber(for: key) { return paint(n) }
            if key == .x || key == .delete { return paint(nil) }
            return .rejected(.unexpectedKey)
        case .weights:
            if key == .delete { return back() }
            if let d = Self.direction(of: key) { return move(d, extend: false) }
            if key == .q || key == .leftBracket { return weigh(-Self.weightStep, row: shift) }
            if key == .e || key == .rightBracket { return weigh(Self.weightStep, row: shift) }
            return .rejected(.unexpectedKey)
        }
    }

    private mutating func back() -> SplitEditorEffect {
        switch stage {
        case .size: return .exit
        case .paint: stage = .size
        case .weights: stage = .paint
        }
        anchor = cursor
        return .changed
    }

    private mutating func confirm() -> SplitEditorEffect {
        switch stage {
        case .size:
            stage = .paint
            cursor = GridCell(col: 0, row: 0); anchor = cursor
            return .changed
        case .paint:
            guard case .success = validated() else { return .rejected(.invalidGrid) }
            stage = .weights
            anchor = cursor
            return .changed
        case .weights:
            switch validated() {
            case .success(let g): return .save(g)
            case .failure: return .rejected(.invalidGrid)
            }
        }
    }

    /// Right / down add a column / row (new cells take the lowest free zones, empty past 9); left / up drop the last.
    private mutating func resize(_ d: Direction) -> SplitEditorEffect {
        switch d {
        case .east:
            guard columnCount < Self.columnRange.upperBound else { return .rejected(.atLimit) }
            cols.append(1)
            for r in grid.indices { grid[r].append(nil) }
        case .west:
            guard columnCount > Self.columnRange.lowerBound else { return .rejected(.atLimit) }
            cols.removeLast()
            for r in grid.indices { grid[r].removeLast() }
        case .south:
            guard rowCount < Self.rowRange.upperBound else { return .rejected(.atLimit) }
            rows.append(1)
            grid.append(Array(repeating: nil, count: columnCount))
        case .north:
            guard rowCount > Self.rowRange.lowerBound else { return .rejected(.atLimit) }
            rows.removeLast()
            grid.removeLast()
        }
        if d == .east || d == .south { numberNewCells() }
        cursor = GridCell(col: min(cursor.col, columnCount - 1), row: min(cursor.row, rowCount - 1))
        anchor = cursor
        return .changed
    }

    private mutating func numberNewCells() {
        var used = Set(grid.flatMap { $0 }.compactMap { $0 })
        for r in grid.indices {
            for c in grid[r].indices where grid[r][c] == nil {
                guard let free = (1...9).first(where: { !used.contains($0) }) else { return }
                grid[r][c] = free
                used.insert(free)
            }
        }
    }

    private mutating func move(_ d: Direction, extend: Bool) -> SplitEditorEffect {
        var next = cursor
        switch d {
        case .east: next.col += 1
        case .west: next.col -= 1
        case .south: next.row += 1
        case .north: next.row -= 1
        }
        guard (0..<columnCount).contains(next.col), (0..<rowCount).contains(next.row) else { return .rejected(.atLimit) }
        cursor = next
        if !extend { anchor = next }
        return .changed
    }

    private mutating func paint(_ zone: Int?) -> SplitEditorEffect {
        for cell in selection { grid[cell.row][cell.col] = zone }
        return .changed
    }

    private mutating func weigh(_ step: Double, row: Bool) -> SplitEditorEffect {
        let i = row ? cursor.row : cursor.col
        let next = (row ? rows[i] : cols[i]) + step
        guard Self.weightRange.contains(next) else { return .rejected(.atLimit) }
        if row { rows[i] = next } else { cols[i] = next }
        return .changed
    }
}
