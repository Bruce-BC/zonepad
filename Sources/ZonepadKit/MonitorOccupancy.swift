import Foundation
import ZonepadCore

/// Spec §16.12 ZP-42 빈 모니터 판정: which monitors no window sits on, for the wildcard tab.
enum MonitorOccupancy {
    /// A window or pinned zone occupies a display when its overlap with the visible frame is more than this share
    /// of the visible area (the same 10 % as the zone locks, §16.6).
    static let threshold = 0.10

    /// 1-based indices (in `displays` order) of the displays that no window except `target` and no pinned zone
    /// occupies. `target` is matched by window id, or by pid and a frame within `PinStore.tolerance`.
    /// `unavailable`: monitors never empty whatever their windows (§16.22: showing a full-screen app).
    static func emptyMonitors(displays: [DisplayInfo], windows: [WindowSnapshot], pinned: [Rect],
                              target: WindowSnapshot?, unavailable: Set<Int> = []) -> [Int] {
        let others = windows.filter { w in
            guard let t = target else { return true }
            return !(w.id == t.id || (w.pid == t.pid && PinStore.near(w.frame, t.frame)))
        }
        let frames = others.map(\.frame) + pinned
        return displays.enumerated().compactMap { i, d in
            let area = d.visibleFrame.width * d.visibleFrame.height
            guard area > 0, !unavailable.contains(i + 1) else { return nil }
            let occupied = frames.contains { overlap($0, d.visibleFrame) > threshold * area }
            return occupied ? nil : i + 1
        }
    }

    /// The monitor the wildcard tab picks: an empty one other than `currentIndex` first, then the lowest index
    /// (so the target's own monitor only when it is the one empty monitor); nil when none is empty.
    static func emptyMonitor(displays: [DisplayInfo], windows: [WindowSnapshot], pinned: [Rect], target: WindowSnapshot?,
                             currentIndex: Int?, unavailable: Set<Int> = []) -> Int? {
        let empty = emptyMonitors(displays: displays, windows: windows, pinned: pinned, target: target,
                                  unavailable: unavailable)
        return empty.first { $0 != currentIndex } ?? empty.first
    }

    static func overlap(_ a: Rect, _ b: Rect) -> Double {
        let w = min(a.maxX, b.maxX) - max(a.minX, b.minX)
        let h = min(a.maxY, b.maxY) - max(a.minY, b.minY)
        return w > 0 && h > 0 ? w * h : 0
    }
}
