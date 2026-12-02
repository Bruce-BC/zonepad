public enum PresetKey: String, CaseIterable, Codable, Sendable {
    case one = "1", two = "2", three = "3", q, w, e, a, s, d
}

public struct CellRect: Equatable, Sendable {
    public var col: Int, row: Int, width: Int, height: Int
    public init(col: Int, row: Int, width: Int, height: Int) {
        self.col = col; self.row = row; self.width = width; self.height = height
    }
}

public enum GridError: Error, Equatable {
    case empty
    case raggedRows(row: Int)
    case invalidCell(String)
    case labelNotRectangle(Int)
    case weightCount(expected: Int, got: Int)
    case nonPositiveWeight
    case nonFiniteWeight
}

public struct PresetGrid: Equatable, Sendable {
    public let name: String
    public let columns: Int
    public let rows: Int
    public let columnWeights: [Double]
    public let rowWeights: [Double]
    private let labelCells: [Int: CellRect]

    public init(name: String, rows rowSpecs: [String], columnWeights: [Double]? = nil, rowWeights: [Double]? = nil) throws(GridError) {
        guard !rowSpecs.isEmpty else { throw .empty }
        let tokens = rowSpecs.map { $0.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init) }
        let cols = tokens[0].count
        guard cols > 0 else { throw .empty }
        var labels: [[Int]] = []
        for (r, row) in tokens.enumerated() {
            guard row.count == cols else { throw .raggedRows(row: r + 1) }
            var parsed: [Int] = []
            for t in row {
                // zone labels are the zone keys 1–9 (§5.2)
                guard let n = Int(t), (1...9).contains(n), t.allSatisfy(\.isASCII) else { throw .invalidCell(t) }
                parsed.append(n)
            }
            labels.append(parsed)
        }
        // bounding boxes
        var box: [Int: (c0: Int, r0: Int, c1: Int, r1: Int, count: Int)] = [:]
        for (r, row) in labels.enumerated() {
            for (c, n) in row.enumerated() {
                if let b = box[n] {
                    box[n] = (min(b.c0, c), min(b.r0, r), max(b.c1, c), max(b.r1, r), b.count + 1)
                } else {
                    box[n] = (c, r, c, r, 1)
                }
            }
        }
        var cells: [Int: CellRect] = [:]
        for (n, b) in box.sorted(by: { $0.key < $1.key }) {
            let w = b.c1 - b.c0 + 1, h = b.r1 - b.r0 + 1
            guard w * h == b.count else { throw .labelNotRectangle(n) }
            cells[n] = CellRect(col: b.c0, row: b.r0, width: w, height: h)
        }
        let cw = columnWeights ?? Array(repeating: 1, count: cols)
        let rw = rowWeights ?? Array(repeating: 1, count: labels.count)
        guard cw.count == cols else { throw .weightCount(expected: cols, got: cw.count) }
        guard rw.count == labels.count else { throw .weightCount(expected: labels.count, got: rw.count) }
        guard cw.allSatisfy(\.isFinite), rw.allSatisfy(\.isFinite) else { throw .nonFiniteWeight }  // TOML inf / nan
        guard cw.allSatisfy({ $0 > 0 }), rw.allSatisfy({ $0 > 0 }) else { throw .nonPositiveWeight }
        self.name = name
        self.columns = cols
        self.rows = labels.count
        self.columnWeights = cw
        self.rowWeights = rw
        self.labelCells = cells
    }

    public var zones: [Int] { labelCells.keys.sorted() }

    public func cells(of zone: Int) -> CellRect? { labelCells[zone] }

    /// Smallest set of whole zones whose union is the bounding rectangle of `zones` (§16.11):
    /// take the bounding rectangle, absorb every zone it touches, repeat until stable.
    public func enclosingZones(for zones: Set<Int>) -> Set<Int>? {
        guard !zones.isEmpty, zones.allSatisfy({ labelCells[$0] != nil }) else { return nil }
        var current = zones
        while true {
            guard let box = boundingBox(of: current) else { return nil }
            var next = current
            for (z, c) in labelCells {
                let overlaps = c.col <= box.col + box.width - 1 && box.col <= c.col + c.width - 1
                    && c.row <= box.row + box.height - 1 && box.row <= c.row + c.height - 1
                if overlaps { next.insert(z) }
            }
            if next == current { return current }
            current = next
        }
    }

    /// Bounding rectangle of the enclosing zones; non-nil for any non-empty set of known labels.
    public func rectangle(for zones: Set<Int>) -> CellRect? {
        guard let enclosed = enclosingZones(for: zones) else { return nil }
        return boundingBox(of: enclosed)
    }

    private func boundingBox(of zones: Set<Int>) -> CellRect? {
        var c0 = Int.max, r0 = Int.max, c1 = Int.min, r1 = Int.min
        for z in zones {
            guard let c = labelCells[z] else { return nil }
            c0 = min(c0, c.col); r0 = min(r0, c.row)
            c1 = max(c1, c.col + c.width - 1); r1 = max(r1, c.row + c.height - 1)
        }
        guard c0 <= c1 else { return nil }
        return CellRect(col: c0, row: r0, width: c1 - c0 + 1, height: r1 - r0 + 1)
    }
}

public enum DefaultPresets {
    public static let all: [PresetKey: PresetGrid] = {
        let specs: [(PresetKey, String, [String])] = [
            (.one, "single", ["1"]),
            (.two, "halves", ["1 2"]),
            (.three, "quarters", ["1 2", "3 4"]),
            (.q, "sixths", ["1 2 5", "3 4 6"]),
            (.w, "main-left", ["1 1 2", "1 1 3"]),
            (.e, "main-top", ["1 1", "1 1", "2 3"]),
            (.a, "thirds", ["1 2 3"]),
            (.s, "rows-2", ["1", "2"]),
            (.d, "rows-3", ["1", "2", "3"]),
        ]
        var result: [PresetKey: PresetGrid] = [:]
        for (key, name, rows) in specs {
            result[key] = try! PresetGrid(name: name, rows: rows)
        }
        return result
    }()
}
