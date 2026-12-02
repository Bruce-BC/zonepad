import Foundation

public struct WindowSnapshot: Equatable, Codable, Sendable {
    public var id: Int
    public var pid: Int32
    public var app: String
    public var title: String
    public var frame: Rect
    public init(id: Int, pid: Int32, app: String, title: String, frame: Rect) {
        self.id = id; self.pid = pid; self.app = app; self.title = title; self.frame = frame
    }
}

public enum FocusEngine {
    /// Candidates whose center is strictly past the source center in `direction` (AX coordinates, y down).
    /// score = primary distance + 2 * perpendicular center offset - 10_000 if perpendicular ranges overlap.
    public static func best(from source: Rect, direction: Direction, candidates: [WindowSnapshot]) -> WindowSnapshot? {
        var best: (score: Double, window: WindowSnapshot)?
        for c in candidates {
            let primary: Double, offset: Double, overlaps: Bool
            switch direction {
            case .east:
                primary = c.frame.midX - source.midX
                offset = abs(c.frame.midY - source.midY)
                overlaps = c.frame.minY < source.maxY && c.frame.maxY > source.minY
            case .west:
                primary = source.midX - c.frame.midX
                offset = abs(c.frame.midY - source.midY)
                overlaps = c.frame.minY < source.maxY && c.frame.maxY > source.minY
            case .south:
                primary = c.frame.midY - source.midY
                offset = abs(c.frame.midX - source.midX)
                overlaps = c.frame.minX < source.maxX && c.frame.maxX > source.minX
            case .north:
                primary = source.midY - c.frame.midY
                offset = abs(c.frame.midX - source.midX)
                overlaps = c.frame.minX < source.maxX && c.frame.maxX > source.minX
            }
            guard primary > 0 else { continue }
            let score = primary + 2 * offset - (overlaps ? 10_000 : 0)
            if let b = best, score > b.score || (score == b.score && c.id >= b.window.id) { continue }
            best = (score, c)
        }
        return best?.window
    }
}
