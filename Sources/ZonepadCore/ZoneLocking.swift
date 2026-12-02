/// Placed-zone pinning (spec §16.6): which zones of the shown preset overlap a pinned window frame.
public enum ZoneLocking {
    /// A zone is locked when its intersection with any one pinned frame covers more than `threshold`
    /// of the zone's own area (strictly greater: exactly 10 % does not lock). Frames sharing only an
    /// edge do not intersect. Zero-area zones are never locked.
    public static func locked(zoneFrames: [Int: Rect], pinned: [Rect], threshold: Double = 0.10) -> Set<Int> {
        guard !pinned.isEmpty else { return [] }
        var result: Set<Int> = []
        for (zone, frame) in zoneFrames {
            let area = frame.width * frame.height
            guard area > 0 else { continue }
            if pinned.contains(where: { intersectionArea(frame, $0) > threshold * area }) {
                result.insert(zone)
            }
        }
        return result
    }

    private static func intersectionArea(_ a: Rect, _ b: Rect) -> Double {
        let w = min(a.maxX, b.maxX) - max(a.minX, b.minX)
        let h = min(a.maxY, b.maxY) - max(a.minY, b.minY)
        return w > 0 && h > 0 ? w * h : 0
    }
}
