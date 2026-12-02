import Foundation
import ZonepadCore

/// Holds the live configuration. A failed load keeps `current` and reports the error (§5.8).
/// Watching uses a vnode dispatch source, so an idle app wakes only when the file system changes (no polling):
/// the file itself while it exists (writes, atomic saves, deletion), otherwise its nearest existing ancestor
/// directory, re-armed as directories and the file appear. Main queue only.
public final class ConfigurationStore {
    public let url: URL
    private let onChange: (Result<ZonepadConfiguration, ConfigError>, [String]) -> Void
    public private(set) var current: ZonepadConfiguration = .defaults
    public private(set) var lastError: ConfigError?
    public private(set) var warnings: [String] = []
    private var fingerprint: [Int]?
    private var watching = false
    private var source: DispatchSourceFileSystemObject?
    /// What the vnode source watches now: the file, or its nearest existing ancestor; nil when not watching.
    private(set) var watchedPath: String?

    public init(url: URL, onChange: @escaping (Result<ZonepadConfiguration, ConfigError>, [String]) -> Void) {
        self.url = url; self.onChange = onChange
    }

    @discardableResult
    public func reload() -> Result<ZonepadConfiguration, ConfigError> {
        fingerprint = Self.fingerprint(of: url)
        let result: Result<ZonepadConfiguration, ConfigError>
        let reported: [String]
        do {
            let (config, warnings) = try ConfigurationLoader.load(url: url)
            current = config
            lastError = nil
            self.warnings = warnings
            reported = warnings
            result = .success(config)
        } catch {
            lastError = error
            reported = []  // the failed file's own warnings are unknown; the previous load's are not this one's
            result = .failure(error)
        }
        onChange(result, reported)
        return result
    }

    /// Callbacks arrive on the main queue.
    public func startWatching() {
        guard !watching else { return }
        watching = true
        if fingerprint == nil { fingerprint = Self.fingerprint(of: url) }
        arm()
    }

    public func stopWatching() {
        watching = false
        disarm()
    }

    deinit { source?.cancel() }

    private func disarm() {
        source?.cancel()
        source = nil
        watchedPath = nil
    }

    /// Watches the file if it exists, else the nearest existing ancestor; then catches up with any change
    /// that happened before the source was in place.
    private func arm() {
        disarm()
        guard watching else { return }
        var path = url.path
        var isFile = true
        while true {
            let fd = open(path, O_EVTONLY)
            if fd >= 0 {
                install(fd: fd, path: path, isFile: isFile)
                break
            }
            let parent = (path as NSString).deletingLastPathComponent
            guard !parent.isEmpty, parent != path else { break }  // nothing left to watch
            path = parent
            isFile = false
        }
        reloadIfChanged()
    }

    private func install(fd: Int32, path: String, isFile: Bool) {
        let mask: DispatchSource.FileSystemEvent = isFile
            ? [.write, .extend, .attrib, .delete, .rename, .revoke, .link]
            : [.write, .delete, .rename, .revoke, .link]  // a directory's .write = an entry added, removed or renamed
        let s = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: mask, queue: .main)
        s.setEventHandler { [weak self, weak s] in
            guard let self, let s, self.source === s else { return }
            self.changed(s.data, isFile: isFile)
        }
        s.setCancelHandler { close(fd) }
        source = s
        watchedPath = path
        s.resume()
    }

    private func changed(_ events: DispatchSource.FileSystemEvent, isFile: Bool) {
        // the watched file went away (atomic save, delete) or an ancestor changed: watch whatever is there now
        if !isFile || !events.isDisjoint(with: [.delete, .rename, .revoke]) {
            arm()
        } else {
            reloadIfChanged()
        }
    }

    private func reloadIfChanged() {
        if Self.fingerprint(of: url) != fingerprint { reload() }
    }

    /// nil = file absent.
    private static func fingerprint(of url: URL) -> [Int]? {
        var st = stat()
        guard stat(url.path, &st) == 0 else { return nil }
        return [Int(st.st_ino), Int(st.st_size), Int(st.st_mtimespec.tv_sec), Int(st.st_mtimespec.tv_nsec)]
    }
}

/// Passes a value only when it differs from the last one passed (the first always passes).
public struct ChangeFilter<Value: Equatable> {
    private var last: Value?
    public init() {}
    public mutating func changed(_ value: Value) -> Bool {
        guard value != last else { return false }
        last = value
        return true
    }
}
