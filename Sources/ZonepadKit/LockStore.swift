import Foundation
import ZonepadCore

/// §23.3 ZP-82: the frames locked-mode windows go back to, by window (pid + frame, like `PinStore`) and display UUID.
/// Kept in `~/Library/Application Support/Zonepad/locks.json` so a restart keeps them; never a window title.
/// Main thread only.
public final class LockStore {
    public struct Lock: Codable, Equatable, Sendable {
        public var pid: Int32
        public var frame: Rect
        /// The display UUID the frame is on (a detached monitor drops its locks).
        public var display: String
        public init(pid: Int32, frame: Rect, display: String) { self.pid = pid; self.frame = frame; self.display = display }
    }

    private struct File: Codable { var version: Int; var locks: [Lock] }

    /// nil = memory only (tests, and the app when the file cannot be written).
    public let url: URL?
    public private(set) var locks: [Lock] = []
    /// The last write error (the app logs it once); nil = saved.
    public private(set) var saveError: String?

    public static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Zonepad/locks.json")
    }

    public init(url: URL? = nil) {
        self.url = url
        guard let url, let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data) else { return }
        locks = file.locks
    }

    public var isEmpty: Bool { locks.isEmpty }

    /// The lock of the window of `pid` whose frame is within the pin tolerance of `frame`.
    public func lock(pid: Int32, near frame: Rect) -> Lock? {
        locks.first { $0.pid == pid && PinStore.near($0.frame, frame) }
    }

    /// Locks the window of `pid` at `frame`; a lock of the same window at `replacing` (its previous frame) or near
    /// `frame` is replaced.
    public func lock(pid: Int32, frame: Rect, display: String, replacing old: Rect? = nil) {
        locks.removeAll { l in l.pid == pid && (PinStore.near(l.frame, frame) || old.map { PinStore.near(l.frame, $0) } == true) }
        locks.append(Lock(pid: pid, frame: frame, display: display))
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

    /// Every lock on these displays (the monitor left the locked mode).
    public func removeAll(displays: Set<String>) { remove { displays.contains($0.display) } }

    /// Locks on displays not connected any more (a detached monitor), or whose app is not running.
    public func prune(connected: Set<String>, isRunning: (Int32) -> Bool) {
        remove { !connected.contains($0.display) || !isRunning($0.pid) }
    }

    private func remove(where match: (Lock) -> Bool) {
        let before = locks.count
        locks.removeAll(where: match)
        if locks.count != before { save() }
    }

    private func save() {
        guard let url else { return }
        do {
            let fm = FileManager.default
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: 0o700])
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            try encoder.encode(File(version: 1, locks: locks)).write(to: url, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            saveError = nil
        } catch {
            saveError = "\(error)"
        }
    }
}
