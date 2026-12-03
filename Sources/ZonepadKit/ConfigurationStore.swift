import Foundation
import ZonepadCore

/// Holds the live configuration. A failed load keeps `current` and reports the error (§5.8).
/// Watching uses vnode dispatch sources, so an idle app wakes only when the file system changes (no polling):
/// while the file exists, the file (writes, atomic saves, deletion) and the folder holding its path (a symlink
/// retargeted with `ln -sf`, the folder itself renamed); otherwise its nearest existing ancestor directory,
/// re-armed as directories and the file appear. In-place writes are debounced (`settleDelay`) so an editor's
/// truncate-then-write is read once, complete; deletion and renames are acted on at once. Main queue only.
/// §16.17 / §16.18: `layouts.toml` beside it (the editors' file) is merged under it and watched too.
public final class ConfigurationStore {
    public let url: URL
    /// The app-managed `layouts.toml`; nil = none.
    public let layoutsURL: URL?
    private let onChange: (Result<ZonepadConfiguration, ConfigError>, [String]) -> Void
    public private(set) var current: ZonepadConfiguration = .defaults
    public private(set) var lastError: ConfigError?
    public private(set) var warnings: [String] = []
    /// §21.2: the app log — ZE401–403 when a load fails, an INFO line when one succeeds; nil = not logged.
    public var log: AppLog?
    private var fingerprint: [Int]?
    private var watching = false
    private var sources: [DispatchSourceFileSystemObject] = []
    private var pendingCheck: DispatchWorkItem?
    /// What the vnode sources watch now: the file, or its nearest existing ancestor; nil when not watching.
    private(set) var watchedPath: String?

    /// Quiet time after the last in-place write before the file is read.
    static let settleDelay: TimeInterval = 0.075

    private enum Watched { case file, parent, ancestor, layouts }

    /// With `layouts.toml` in the folder of `url`.
    public convenience init(url: URL, onChange: @escaping (Result<ZonepadConfiguration, ConfigError>, [String]) -> Void) {
        self.init(url: url, layoutsURL: ConfigurationLoader.layoutsURL(besides: url), onChange: onChange)
    }

    public init(url: URL, layoutsURL: URL?, onChange: @escaping (Result<ZonepadConfiguration, ConfigError>, [String]) -> Void) {
        self.url = url; self.layoutsURL = layoutsURL; self.onChange = onChange
    }

    @discardableResult
    public func reload() -> Result<ZonepadConfiguration, ConfigError> {
        fingerprint = currentFingerprint()
        let result: Result<ZonepadConfiguration, ConfigError>
        let reported: [String]
        do {
            let (config, warnings) = try ConfigurationLoader.load(url: url, layoutsURL: layoutsURL)
            current = config
            lastError = nil
            self.warnings = warnings
            reported = warnings
            result = .success(config)
            log?.info([("event", "config-reload"), ("result", "ok"), ("warnings", String(warnings.count))])
        } catch {
            lastError = error
            log?.error(error.code, [("line", error.line.map(String.init) ?? "-"), ("message", error.message)])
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
        if fingerprint == nil { fingerprint = currentFingerprint() }
        arm()
        checkNow()  // catch up with a change made before the sources were in place
    }

    public func stopWatching() {
        watching = false
        pendingCheck?.cancel()
        pendingCheck = nil
        disarm()
    }

    deinit {
        pendingCheck?.cancel()
        sources.forEach { $0.cancel() }
    }

    private func disarm() {
        sources.forEach { $0.cancel() }
        sources = []
        watchedPath = nil
    }

    /// Watches the file and the folder holding its path if the file exists, else the nearest existing ancestor; and
    /// `layouts.toml` itself when it exists (its creation shows in the watched folder).
    private func arm() {
        disarm()
        guard watching else { return }
        if let layouts = layoutsURL {
            let lfd = open(layouts.path, O_EVTONLY)
            if lfd >= 0 { install(fd: lfd, .layouts) }
        }
        var path = url.path
        var isFile = true
        while true {
            let fd = open(path, O_EVTONLY)  // follows a symlink: the target's content is watched
            if fd >= 0 {
                watchedPath = path
                if isFile {
                    install(fd: fd, .file)
                    // the folder holding the path (and the symlink itself, when it is one)
                    let dfd = open(url.deletingLastPathComponent().path, O_EVTONLY)
                    if dfd >= 0 { install(fd: dfd, .parent) }
                } else {
                    install(fd: fd, .ancestor)
                }
                return
            }
            let parent = (path as NSString).deletingLastPathComponent
            guard !parent.isEmpty, parent != path else { return }  // nothing left to watch
            path = parent
            isFile = false
        }
    }

    private func install(fd: Int32, _ kind: Watched) {
        let mask: DispatchSource.FileSystemEvent = kind == .file || kind == .layouts
            ? [.write, .extend, .attrib, .delete, .rename, .revoke, .link]
            : [.write, .delete, .rename, .revoke, .link]  // a directory's .write = an entry added, removed or renamed
        let s = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: mask, queue: .main)
        s.setEventHandler { [weak self, weak s] in
            guard let self, let s, self.sources.contains(where: { $0 === s }) else { return }
            self.changed(s.data, kind)
        }
        s.setCancelHandler { close(fd) }
        sources.append(s)
        s.resume()
    }

    private func changed(_ events: DispatchSource.FileSystemEvent, _ kind: Watched) {
        if !events.isDisjoint(with: [.delete, .rename, .revoke]) {
            // the file was replaced or removed, or a folder on its path moved: watch what is there now, read at once
            arm()
            checkNow()
            return
        }
        // a folder entry changed (symlink retargeted, a temp file of an atomic save, a missing folder created):
        // re-arm so the file source follows the path; reading waits for the writes to settle
        if kind != .file && kind != .layouts { arm() }
        scheduleCheck()
    }

    private func scheduleCheck() {
        pendingCheck?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.pendingCheck = nil
            self?.reloadIfChanged()
        }
        pendingCheck = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.settleDelay, execute: work)
    }

    private func checkNow() {
        pendingCheck?.cancel()
        pendingCheck = nil
        reloadIfChanged()
    }

    private func reloadIfChanged() {
        if currentFingerprint() != fingerprint { reload() }
    }

    /// Both files' fingerprints (-1 entries for an absent file).
    private func currentFingerprint() -> [Int] {
        let absent = [-1, -1, -1, -1]
        return (Self.fingerprint(of: url) ?? absent) + (layoutsURL.flatMap { Self.fingerprint(of: $0) } ?? absent)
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
