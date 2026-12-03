public enum PresetKey: String, CaseIterable, Codable, Sendable {
    case one = "1", two = "2", three = "3", q, w, e, a, s, d
    /// §16.17 ZP-46: the custom slots, the preset card's fourth row; empty unless `layouts.toml` / `config.toml` fills them.
    case z, x, c

    /// The custom slots `z x c` (no default split).
    public static let custom: [PresetKey] = [.z, .x, .c]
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
    /// §16.20: two characters of one grid name the same zone slot (e.g. `q` and `4`), in the order they appear.
    case duplicateSlot(Character, Character)
    /// §16.17: the split editor left a cell without a zone.
    case emptyCells
}

/// §16.20 ZP-49: zone characters are the 3×3 keys `1 2 3 / q w e / a s d` (slots 1…9, the preset keys' layout);
/// digits `4`–`9` name the same slots. Matched by physical key, so the keyboard layout and input source do not matter.
public enum ZoneSlots {
    public static let characters: [Character] = ["1", "2", "3", "q", "w", "e", "a", "s", "d"]

    /// Slot 1…9 of a zone character (case-insensitive), nil for anything else.
    public static func slot(for character: Character) -> Int? {
        let c = Character(character.lowercased())
        if let i = characters.firstIndex(of: c) { return i + 1 }
        if c.isASCII, let d = c.wholeNumberValue, (4...9).contains(d) { return d }
        return nil
    }

    /// Slot of a physical key (its unshifted ANSI character); nil when the key is no zone character.
    public static func slot(for key: PhysicalKey) -> Int? {
        let name = key.name
        guard name.count == 1, let c = name.first else { return nil }
        return slot(for: c)
    }
}

public struct PresetGrid: Equatable, Sendable {
    public let name: String
    public let columns: Int
    public let rows: Int
    public let columnWeights: [Double]
    public let rowWeights: [Double]
    private let labelCells: [Int: CellRect]
    /// §16.20: the character the grid wrote for each slot, and the physical key that selects it.
    private let labelChars: [Int: Character]
    private let labelKeys: [PhysicalKey: Int]

    public init(name: String, rows rowSpecs: [String], columnWeights: [Double]? = nil, rowWeights: [Double]? = nil) throws(GridError) {
        guard !rowSpecs.isEmpty else { throw .empty }
        // §16.20: a row without blanks is one cell per character (`"123"`); otherwise blank-separated cells (`"1 2 3"`)
        let tokens = rowSpecs.map { row -> [String] in
            let split = row.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            return split.count == 1 ? split[0].map(String.init) : split
        }
        let cols = tokens[0].count
        guard cols > 0 else { throw .empty }
        var labels: [[Int]] = []
        var chars: [Int: Character] = [:]
        for (r, row) in tokens.enumerated() {
            guard row.count == cols else { throw .raggedRows(row: r + 1) }
            var parsed: [Int] = []
            for t in row {
                // zone labels are the zone keys (§5.2, §16.20): 1 2 3 q w e a s d, or the digits 4–9 for slots 4–9
                guard t.count == 1, let ch = t.first, ch.isASCII, let n = ZoneSlots.slot(for: ch) else { throw .invalidCell(t) }
                let c = Character(ch.lowercased())
                if let seen = chars[n], seen != c { throw .duplicateSlot(seen, c) }
                chars[n] = c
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
        self.labelChars = chars
        var keys: [PhysicalKey: Int] = [:]
        for (n, c) in chars { if let k = PhysicalKey(name: String(c)) { keys[k] = n } }
        self.labelKeys = keys
    }

    /// Zone slots in ascending order.
    public var zones: [Int] { labelCells.keys.sorted() }

    /// §16.20: zones top → bottom, left → right by their top-left cell — the order of labels, addresses and the
    /// tab cursor.
    public var readingOrder: [Int] {
        labelCells.sorted { ($0.value.row, $0.value.col) < ($1.value.row, $1.value.col) }.map(\.key)
    }

    /// The character the grid wrote for `zone` (`q` in `123/qwe` · `12/qw`, `4` in a user's `12/34`); the slot's digit if unknown.
    public func label(for zone: Int) -> Character {
        labelChars[zone] ?? Character(String(zone))
    }

    /// The zone a physical key selects: only the characters this grid wrote (`4` is no key in `123/qwe`).
    public func zone(forKey key: PhysicalKey) -> Int? { labelKeys[key] }

    /// Same cells, weights and characters, whatever the name (the §16.20 favourites warning).
    public func hasSameLayout(as other: PresetGrid) -> Bool {
        columns == other.columns && rows == other.rows && columnWeights == other.columnWeights
            && rowWeights == other.rowWeights && labelCells == other.labelCells && labelChars == other.labelChars
    }

    public func cells(of zone: Int) -> CellRect? { labelCells[zone] }

    /// §16.17: the grid as `[presets.<key>] grid` rows, one blank-separated character per cell (`["1 1 2", "1 1 3"]`).
    public var rowSpecs: [String] {
        let slots = slotRows
        return slots.map { row in row.map { String(label(for: $0)) }.joined(separator: " ") }
    }

    /// The zone slot of every cell, row by row (every cell belongs to one zone).
    public var slotRows: [[Int]] {
        var out = Array(repeating: Array(repeating: 0, count: columns), count: rows)
        for (zone, c) in labelCells {
            for r in c.row..<(c.row + c.height) { for col in c.col..<(c.col + c.width) { out[r][col] = zone } }
        }
        return out
    }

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
            (.three, "quarters", ["12", "qw"]),  // §16.24 ZP-98 (was 1 2 / 3 4): zones 1 2 4 5
            (.q, "sixths", ["123", "qwe"]),  // §16.20 ZP-49 (was 1 2 5 / 3 4 6)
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
