import Foundation
import ZonepadCore

/// spec §25.5 ZP-94 in the running app: every check runs off main (the installed-app list reads every app's
/// Info.plist), the latest result is kept for `zonepad doctor`, and the log gets a line only when the result changes
/// (a settings window toggle reloads the config each time). Thread-safe.
public final class ConflictMonitor: @unchecked Sendable {
    /// Where a check runs (a utility queue; tests run it in place) and where a caller's answer goes (main).
    public var run: (@escaping () -> Void) -> Void = { DispatchQueue.global(qos: .utility).async(execute: $0) }
    public var deliver: (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }
    public var now: () -> Date = Date.init

    private let lock = NSLock()
    private var latest: (report: ConflictScanner.Report, at: Date)?
    private var logged: [ConflictFinding]?
    private var installed: [String]?
    /// Fix round 2 N3: checks are numbered as they start; only a newer one than the kept result replaces it.
    private var started = 0
    private var latestNumber = 0
    private let log: (ConflictScanner.Report) -> Void

    /// `log`: called (off main) with a result that differs from the last one logged.
    public init(log: @escaping (ConflictScanner.Report) -> Void) { self.log = log }

    /// Checks with `scanner` (made on main: the window mode is read there). `rescanInstalled` false reuses the app list
    /// of the last full check (doctor); `done` gets the findings on main.
    public func check(_ scanner: ConflictScanner, configuration: ZonepadConfiguration, rescanInstalled: Bool = true,
                      done: (([ConflictFinding]) -> Void)? = nil) {
        lock.lock(); started += 1; let number = started; lock.unlock()
        run { [self] in
            var s = scanner
            lock.lock(); let cached = installed; lock.unlock()
            if !rescanInstalled, let cached {
                s.installedBundleIDs = { cached }
            } else {
                let ids = scanner.installedBundleIDs()
                lock.lock(); installed = ids; lock.unlock()
                s.installedBundleIDs = { ids }
            }
            let report = s.scan(configuration)
            lock.lock()
            let newest = number > latestNumber  // a check that started earlier and ended later is stale
            if newest { latest = (report, now()); latestNumber = number }
            let changed = newest && logged != report.findings
            if changed { logged = report.findings }
            lock.unlock()
            if changed { log(report) }
            if let done { deliver { done(report.findings) } }
        }
    }

    /// `other tools: conflicts: N (high …) · checked 16:05:12 — list: zonepad doctor --conflicts`; the latest result.
    public var doctorLine: String {
        lock.lock(); let l = latest; lock.unlock()
        guard let l else { return "other tools: not checked yet — list: zonepad doctor --conflicts" }
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return "other tools: \(l.report.summary) · checked \(f.string(from: l.at)) — list: zonepad doctor --conflicts"
    }
}
