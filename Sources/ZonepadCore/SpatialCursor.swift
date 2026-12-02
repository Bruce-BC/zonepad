/// Arrow moves of the selection cursors (spec §16.13 ZP-43): monitors by their centres, zones by their cell
/// centres, presets on the fixed key layout (3 × 3 plus the custom row).
public enum SpatialCursor {
    /// The arrow keys' directions; nil for any other key.
    public static func direction(of key: PhysicalKey) -> Direction? {
        switch key {
        case .left: .west
        case .right: .east
        case .up: .north
        case .down: .south
        default: nil
        }
    }

    /// The candidate nearest to `origin` among those whose centre lies within ±45° of `direction` (y grows
    /// downwards, the 45° edges included); equal distances → the smaller id. nil when none lies that way.
    public static func nearest(from origin: (x: Double, y: Double), direction: Direction,
                               candidates: [(id: Int, x: Double, y: Double)]) -> Int? {
        var best: (distance: Double, id: Int)?
        for c in candidates {
            let dx = c.x - origin.x, dy = c.y - origin.y
            let inCone: Bool
            switch direction {
            case .east: inCone = dx > 0 && abs(dy) <= dx
            case .west: inCone = dx < 0 && abs(dy) <= -dx
            case .south: inCone = dy > 0 && abs(dx) <= dy
            case .north: inCone = dy < 0 && abs(dx) <= -dy
            }
            guard inCone else { continue }
            let d = (dx * dx + dy * dy).squareRoot()
            if let b = best, d > b.distance || (d == b.distance && c.id >= b.id) { continue }
            best = (d, c.id)
        }
        return best?.id
    }

    /// Preset screen layout, the order the keys sit on the keyboard (§16.13); §16.17: the custom slots `z x c` below.
    public static let presetLayout: [[PresetKey]] = [[.one, .two, .three], [.q, .w, .e], [.a, .s, .d], [.z, .x, .c]]

    /// The next preset from `from` in `direction` on `presetLayout`, skipping keys not in `available`; nil at the edge.
    public static func preset(from: PresetKey, direction: Direction, available: Set<PresetKey>) -> PresetKey? {
        guard let row = presetLayout.firstIndex(where: { $0.contains(from) }),
              var col = presetLayout[row].firstIndex(of: from) else { return nil }
        var r = row
        let (dr, dc): (Int, Int) = switch direction {
        case .east: (0, 1)
        case .west: (0, -1)
        case .south: (1, 0)
        case .north: (-1, 0)
        }
        while true {
            r += dr; col += dc
            guard presetLayout.indices.contains(r), presetLayout[r].indices.contains(col) else { return nil }
            if available.contains(presetLayout[r][col]) { return presetLayout[r][col] }
        }
    }
}
