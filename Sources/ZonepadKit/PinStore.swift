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
    private var policyOverride: OccupiedPolicy?

    /// One live record: the window of `pid` that zonepad placed at `frame`.
    public struct Pin: Equatable, Sendable {
        public var pid: Int32
        public var frame: Rect
        public init(pid: Int32, frame: Rect) { self.pid = pid; self.frame = frame }
    }

    public init() {}

    /// §16.23 ZP-69: `zonepad pin mode` beats `[pinning] on_occupied` until the app restarts.
    public var occupiedOverride: OccupiedPolicy? {
        get { lock.lock(); defer { lock.unlock() }; return policyOverride }
        set { lock.lock(); defer { lock.unlock() }; policyOverride = newValue }
    }

    public func occupiedPolicy(_ c: ZonepadConfiguration) -> OccupiedPolicy { occupiedOverride ?? c.pinningOnOccupied }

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

    /// §16.19 fix 4: the frame a placement's verify loop ended on replaces the record `place` made (`old`).
    public func replace(pid: Int32, old: Rect, with frame: Rect) {
        lock.lock(); defer { lock.unlock() }
        records.removeAll { $0.pid == pid && (Self.near($0.frame, old) || Self.near($0.frame, frame)) }
        records.append(Record(pid: pid, frame: frame, settled: true))
    }

    public func clear() { lock.lock(); defer { lock.unlock() }; records.removeAll() }

    /// Frames of records whose window of that pid is still within the tolerance on every edge, minus the
    /// record of the window being moved. Gone or moved-away records are forgotten, and an unsettled record
    /// adopts the nearest window of its pid as its real frame, but only when `isMoving` is false: a record
    /// is never judged against a transient frame (while moving, unsettled records are kept as planned).
    /// Adoption radius: the window's centre must lie within half the planned frame's diagonal of the planned
    /// centre (a minimum-size clamp or cell snapping moves it far less; another window of the app elsewhere
    /// is not adopted and the record is dropped). Records that end on the same pid and frame are kept once.
    public func pinnedFrames(windows: [WindowSnapshot], excludingPid: Int32?, excludingFrame: Rect?,
                             isMoving: Bool = false) -> [Rect] {
        pins(windows: windows, excludingPid: excludingPid, excludingFrame: excludingFrame, isMoving: isMoving).map(\.frame)
    }

    /// `pinnedFrames` with the pid of each record (§16.23: a swap finds the pinned window by it).
    public func pins(windows: [WindowSnapshot], excludingPid: Int32?, excludingFrame: Rect?,
                     isMoving: Bool = false) -> [Pin] {
        lock.lock(); defer { lock.unlock() }
        records = evaluate(windows: windows, isMoving: isMoving)
        return records.compactMap { r in
            if let p = excludingPid, let f = excludingFrame, r.pid == p, Self.near(r.frame, f) { return nil }
            return Pin(pid: r.pid, frame: r.frame)
        }
    }

    /// §16.23: the frame zonepad placed the window of `pid` at, when it is still within the tolerance of `frame` (its
    /// frame now); nil = no such record. Changes nothing.
    /// `settledOnly`: only a record holding a frame the window really reached (not a planned one).
    public func pinnedFrame(pid: Int32, near frame: Rect, settledOnly: Bool = false) -> Rect? {
        lock.lock(); defer { lock.unlock() }
        return records.first { $0.pid == pid && (!settledOnly || $0.settled) && Self.near($0.frame, frame) }?.frame
    }

    /// Number of records `pinnedFrames` would keep; changes nothing.
    public func liveCount(windows: [WindowSnapshot], isMoving: Bool = false) -> Int {
        lock.lock(); defer { lock.unlock() }
        return evaluate(windows: windows, isMoving: isMoving).count
    }

    private func evaluate(windows: [WindowSnapshot], isMoving: Bool) -> [Record] {
        let live: [Record] = records.compactMap { r in
            if !r.settled {
                if isMoving { return r }
                let mine = windows.filter { $0.pid == r.pid }
                guard let w = mine.min(by: { Self.distance($0.frame, r.frame) < Self.distance($1.frame, r.frame) }),
                      Self.centreDistance(w.frame, r.frame) <= Self.adoptionRadius(r.frame)
                else { return nil }
                return Record(pid: r.pid, frame: w.frame, settled: true)
            }
            return windows.contains { $0.pid == r.pid && Self.near($0.frame, r.frame) } ? r : nil
        }
        var out: [Record] = []
        for r in live where !out.contains(where: { $0.pid == r.pid && $0.frame == r.frame }) {
            out.append(r)
        }
        return out
    }

    private static func distance(_ a: Rect, _ b: Rect) -> Double {
        abs(a.midX - b.midX) + abs(a.midY - b.midY)
    }

    private static func centreDistance(_ a: Rect, _ b: Rect) -> Double {
        ((a.midX - b.midX) * (a.midX - b.midX) + (a.midY - b.midY) * (a.midY - b.midY)).squareRoot()
    }

    /// Half the planned frame's diagonal, never below the edge tolerance.
    static func adoptionRadius(_ planned: Rect) -> Double {
        max(tolerance, (planned.width * planned.width + planned.height * planned.height).squareRoot() / 2)
    }

    static func near(_ a: Rect, _ b: Rect) -> Bool {
        abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance
            && abs(a.maxX - b.maxX) <= tolerance && abs(a.maxY - b.maxY) <= tolerance
    }
}
