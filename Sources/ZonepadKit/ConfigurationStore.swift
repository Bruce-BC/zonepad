import Foundation
import ZonepadCore

/// Holds the live configuration. A failed load keeps `current` and reports the error (§5.8).
/// Watching polls the file's (inode, size, mtime) so atomic saves, creation and deletion are all seen.
public final class ConfigurationStore {
    public let url: URL
    private let pollInterval: TimeInterval
    private let onChange: (Result<ZonepadConfiguration, ConfigError>, [String]) -> Void
    public private(set) var current: ZonepadConfiguration = .defaults
    public private(set) var lastError: ConfigError?
    public private(set) var warnings: [String] = []
    private var timer: DispatchSourceTimer?
    private var fingerprint: [Int]?

    public init(url: URL, pollInterval: TimeInterval = 0.5,
                onChange: @escaping (Result<ZonepadConfiguration, ConfigError>, [String]) -> Void) {
        self.url = url; self.pollInterval = pollInterval; self.onChange = onChange
    }

    @discardableResult
    public func reload() -> Result<ZonepadConfiguration, ConfigError> {
        fingerprint = Self.fingerprint(of: url)
        let result: Result<ZonepadConfiguration, ConfigError>
        do {
            let (config, warnings) = try ConfigurationLoader.load(url: url)
            current = config
            lastError = nil
            self.warnings = warnings
            result = .success(config)
        } catch {
            lastError = error
            result = .failure(error)
        }
        onChange(result, warnings)
        return result
    }

    /// Polls on the main queue; callbacks arrive on the main queue.
    public func startWatching() {
        guard timer == nil else { return }
        if fingerprint == nil { fingerprint = Self.fingerprint(of: url) }
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + pollInterval, repeating: pollInterval, leeway: .milliseconds(50))
        t.setEventHandler { [weak self] in
            guard let self else { return }
            if Self.fingerprint(of: self.url) != self.fingerprint { self.reload() }
        }
        timer = t
        t.resume()
    }

    public func stopWatching() {
        timer?.cancel()
        timer = nil
    }

    deinit { timer?.cancel() }

    /// nil = file absent.
    private static func fingerprint(of url: URL) -> [Int]? {
        var st = stat()
        guard stat(url.path, &st) == 0 else { return nil }
        return [Int(st.st_ino), Int(st.st_size), Int(st.st_mtimespec.tv_sec), Int(st.st_mtimespec.tv_nsec)]
    }
}
