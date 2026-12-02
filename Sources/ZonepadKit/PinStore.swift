import Foundation
import ZonepadCore

/// Placed-zone pins (spec §16.6): the frame a window reached after zonepad placed it, kept in memory while
/// that window stays there. `enabledOverride` (menu / CLI) beats the config value until the app restarts.
public final class PinStore: @unchecked Sendable {
    public static let tolerance = 4.0
    private struct Record { var pid: Int32; var frame: Rect; var settled: Bool }
    private let lock = NSLock()
    private var records: [Record] = []
    private var override: Bool?

    public init() {}

    public var enabledOverride: Bool? {
        get { lock.lock(); defer { lock.unlock() }; return override }
        set { lock.lock(); defer { lock.unlock() }; override = newValue }
    }

    public func isEnabled(_ c: ZonepadConfiguration) -> Bool { enabledOverride ?? c.pinningEnabled }

    public var count: Int { lock.lock(); defer { lock.unlock() }; return records.count }

    /// Replaces any record of the same pid whose frame matches within the tolerance (re-placing a window).
    /// `settled: false` = `frame` is only the planned target; the real frame is adopted later.
    public func record(pid: Int32, frame: Rect, settled: Bool = true) {
        lock.lock(); defer { lock.unlock() }
        records.removeAll { $0.pid == pid && Self.near($0.frame, frame) }
        records.append(Record(pid: pid, frame: frame, settled: settled))
    }

    public func clear() { lock.lock(); defer { lock.unlock() }; records.removeAll() }

    /// Frames of records whose window of that pid is still within the tolerance on every edge, minus the
    /// record of the window being moved. Gone or moved-away records are forgotten, and an unsettled record
    /// adopts the nearest window of its pid as its real frame, but only when `isMoving` is false: a record
    /// is never judged against a transient frame (while moving, unsettled records are kept as planned).
    public func pinnedFrames(windows: [WindowSnapshot], excludingPid: Int32?, excludingFrame: Rect?,
                             isMoving: Bool = false) -> [Rect] {
        lock.lock(); defer { lock.unlock() }
        records = evaluate(windows: windows, isMoving: isMoving)
        return records.compactMap { r in
            if let p = excludingPid, let f = excludingFrame, r.pid == p, Self.near(r.frame, f) { return nil }
            return r.frame
        }
    }

    /// Number of records `pinnedFrames` would keep; changes nothing.
    public func liveCount(windows: [WindowSnapshot], isMoving: Bool = false) -> Int {
        lock.lock(); defer { lock.unlock() }
        return evaluate(windows: windows, isMoving: isMoving).count
    }

    private func evaluate(windows: [WindowSnapshot], isMoving: Bool) -> [Record] {
        records.compactMap { r in
            if !r.settled {
                if isMoving { return r }
                let mine = windows.filter { $0.pid == r.pid }
                guard let w = mine.min(by: { Self.distance($0.frame, r.frame) < Self.distance($1.frame, r.frame) })
                else { return nil }
                return Record(pid: r.pid, frame: w.frame, settled: true)
            }
            return windows.contains { $0.pid == r.pid && Self.near($0.frame, r.frame) } ? r : nil
        }
    }

    private static func distance(_ a: Rect, _ b: Rect) -> Double {
        abs(a.midX - b.midX) + abs(a.midY - b.midY)
    }

    static func near(_ a: Rect, _ b: Rect) -> Bool {
        abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance
            && abs(a.maxX - b.maxX) <= tolerance && abs(a.maxY - b.maxY) <= tolerance
    }
}
