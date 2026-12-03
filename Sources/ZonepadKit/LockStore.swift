import Foundation
import ZonepadCore

/// §23.3 ZP-82: the frames locked-mode windows go back to, by window (pid + frame, like `PinStore`) and display.
/// Kept in `~/Library/Application Support/Zonepad/locks.json` (0600) so a restart keeps them; never a window title.
/// Main thread only.
///
/// A lock belongs to its display: it keeps the display's UUID and that display's visible frame at the time
/// (`visible`), so a monitor that moves in the arrangement or changes resolution carries its locks along
/// (`reproject`) instead of pulling windows back to the old coordinates.
public final class LockStore {
    public struct Lock: Codable, Equatable, Sendable {
        public var pid: Int32
        /// The frame (AX global coordinates) for the display's `visible` frame.
        public var frame: Rect
        /// The display UUID the frame is on (a detached monitor drops its locks).
        public var display: String
        /// The display's visible frame when `frame` was computed; nil = unknown (an older file).
        public var visible: Rect?
        public init(pid: Int32, frame: Rect, display: String, visible: Rect? = nil) {
            self.pid = pid; self.frame = frame; self.display = display; self.visible = visible
        }
    }

    private struct File: Codable { var version: Int; var locks: [Lock] }

    private var file: StateFile<File>
    public var url: URL? { file.url }
    public private(set) var locks: [Lock] = []
    /// The file could not be read at launch: moved aside to `locks.json.corrupt` (the app logs ZE404 once).
    public var loadProblem: String? { file.loadProblem }
    /// The last write error (the app logs ZE405 once per new error); nil = saved.
    public var saveError: String? { file.saveError }
    /// Runs after every write (the owner logs a new `saveError`).
    public var onSave: (() -> Void)?

    public static var defaultURL: URL { StateFile<File>.folder().appendingPathComponent("locks.json") }

    public init(url: URL? = nil) {
        file = StateFile(url: url)
        locks = file.load()?.locks ?? []
    }

    public var isEmpty: Bool { locks.isEmpty }

    /// The lock of the window of `pid` whose frame is within the pin tolerance of `frame`.
    public func lock(pid: Int32, near frame: Rect) -> Lock? {
        locks.first { $0.pid == pid && PinStore.near($0.frame, frame) }
    }

    /// Locks the window of `pid` at `frame` on `display` (its visible frame `visible`); a lock of the same window at
    /// `replacing` (its previous frame) or near `frame` is replaced.
    public func lock(pid: Int32, frame: Rect, display: String, visible: Rect? = nil, replacing old: Rect? = nil) {
        locks.removeAll { l in l.pid == pid && (PinStore.near(l.frame, frame) || old.map { PinStore.near(l.frame, $0) } == true) }
        locks.append(Lock(pid: pid, frame: frame, display: display, visible: visible))
        save()
    }

    /// Removes the lock of `pid` near `frame`; false = there was none.
    @discardableResult
    public func remove(pid: Int32, near frame: Rect) -> Bool {
        let before = locks.count
        locks.removeAll { $0.pid == pid && PinStore.near($0.frame, frame) }
        guard locks.count != before else { return false }
        save()
        return true
    }

    /// An app quit: its windows are gone.
    public func removeAll(pid: Int32) { remove { $0.pid == pid } }

    /// Every lock on these displays (the monitor left the locked mode, or was detached).
    public func removeAll(displays: Set<String>) { remove { displays.contains($0.display) } }

    /// Locks on displays not connected any more (a detached monitor), or whose app is not running.
    public func prune(connected: Set<String>, isRunning: (Int32) -> Bool) {
        remove { !connected.contains($0.display) || !isRunning($0.pid) }
    }

    /// Locks matching `match` go (e.g. windows that no longer exist).
    public func remove(where match: (Lock) -> Bool) {
        let before = locks.count
        locks.removeAll(where: match)
        if locks.count != before { save() }
    }

    /// §23.3: the displays as they are now (same UUID, new place or resolution) — each lock moves with its display's
    /// visible frame. A lock without `visible` adopts its display's frame as it is. Returns the moved locks
    /// (old frame → new frame); a lock on a display not in `displays` stays as it is.
    @discardableResult
    public func reproject(displays: [DisplayInfo]) -> [(pid: Int32, old: Rect, new: Rect)] {
        var moved: [(pid: Int32, old: Rect, new: Rect)] = []
        var changed = false
        for i in locks.indices {
            guard let d = displays.first(where: { $0.id == locks[i].display }) else { continue }
            let now = d.visibleFrame
            guard let was = locks[i].visible else { locks[i].visible = now; changed = true; continue }
            guard was != now else { continue }
            let old = locks[i].frame
            locks[i].frame = Self.project(old, from: was, to: now)
            locks[i].visible = now
            moved.append((locks[i].pid, old, locks[i].frame))
            changed = true
        }
        if changed { save() }
        return moved
    }

    /// `frame` relative to `from` (a display's old visible frame) placed the same way in `to`: moved along when only the
    /// origin changed, scaled when the size changed (whole points).
    public static func project(_ frame: Rect, from: Rect, to: Rect) -> Rect {
        if from.width == to.width, from.height == to.height {
            return Rect(x: frame.x - from.x + to.x, y: frame.y - from.y + to.y, width: frame.width, height: frame.height)
        }
        let sx = from.width > 0 ? to.width / from.width : 1, sy = from.height > 0 ? to.height / from.height : 1
        let minX = ((frame.minX - from.x) * sx + to.x).rounded(), maxX = ((frame.maxX - from.x) * sx + to.x).rounded()
        let minY = ((frame.minY - from.y) * sy + to.y).rounded(), maxY = ((frame.maxY - from.y) * sy + to.y).rounded()
        return Rect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private func save() {
        file.save(File(version: 1, locks: locks))
        onSave?()
    }
}

/// §23.1: the modes set from the menu, the CLI or `[keys] mode_cycle`, kept in `modes.json` (0600, next to
/// `locks.json`) so they survive a restart. `[window_mode]` in config.toml stays the default: a saved table wins until
/// it is set back to the configuration's modes or reset (`zonepad mode --reset`). Main thread only.
public final class WindowModeStore {
    private struct File: Codable {
        var version: Int
        var defaultMode: WindowMode
        var perMonitor: [String: WindowMode]
        enum CodingKeys: String, CodingKey { case version, defaultMode = "default", perMonitor = "per_monitor" }
    }

    private var file: StateFile<File>
    public var url: URL? { file.url }
    /// The saved modes; nil = none saved (the configuration's).
    public private(set) var table: WindowModeTable?
    public var loadProblem: String? { file.loadProblem }
    public var saveError: String? { file.saveError }

    public static var defaultURL: URL { StateFile<File>.folder().appendingPathComponent("modes.json") }

    public init(url: URL? = nil) {
        file = StateFile(url: url)
        table = file.load().map { WindowModeTable(default: $0.defaultMode, perMonitor: $0.perMonitor) }
    }

    /// Saves `table`; nil = forgets the saved modes (the file goes).
    public func set(_ table: WindowModeTable?) {
        self.table = table
        file.save(table.map { File(version: 1, defaultMode: $0.defaultMode, perMonitor: $0.perMonitor) })
    }
}
