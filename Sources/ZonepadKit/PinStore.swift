import Foundation
import ZonepadCore

/// Placed-zone pins (spec §16.6): the frame zonepad last gave a window, kept in memory while that window
/// stays there. `enabledOverride` (menu / CLI) beats the config value until the app restarts.
public final class PinStore: @unchecked Sendable {
    public static let tolerance = 4.0
    private let lock = NSLock()
    private var records: [(pid: Int32, frame: Rect)] = []
    private var override: Bool?

    public init() {}

    public var enabledOverride: Bool? {
        get { lock.lock(); defer { lock.unlock() }; return override }
        set { lock.lock(); defer { lock.unlock() }; override = newValue }
    }

    public func isEnabled(_ c: ZonepadConfiguration) -> Bool { enabledOverride ?? c.pinningEnabled }

    public var count: Int { lock.lock(); defer { lock.unlock() }; return records.count }

    /// Replaces any record of the same pid whose frame matches within the tolerance (re-placing a window).
    public func record(pid: Int32, frame: Rect) {
        lock.lock(); defer { lock.unlock() }
        records.removeAll { $0.pid == pid && Self.near($0.frame, frame) }
        records.append((pid, frame))
    }

    public func clear() { lock.lock(); defer { lock.unlock() }; records.removeAll() }

    /// Frames of records that still have a window of that pid within the tolerance on every edge, minus the
    /// record of the window being moved (`excludingPid` + `excludingFrame`). Gone records are forgotten.
    public func pinnedFrames(windows: [WindowSnapshot], excludingPid: Int32?, excludingFrame: Rect?) -> [Rect] {
        lock.lock(); defer { lock.unlock() }
        records.removeAll { r in !windows.contains { $0.pid == r.pid && Self.near($0.frame, r.frame) } }
        return records.compactMap { r in
            if let p = excludingPid, let f = excludingFrame, r.pid == p, Self.near(r.frame, f) { return nil }
            return r.frame
        }
    }

    static func near(_ a: Rect, _ b: Rect) -> Bool {
        abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance
            && abs(a.maxX - b.maxX) <= tolerance && abs(a.maxY - b.maxY) <= tolerance
    }
}
