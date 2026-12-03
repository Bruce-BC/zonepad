import Foundation
import ZonepadCore

/// How the previous run of the app ended (spec §21.3 ZP-72).
public enum PreviousRun: Equatable, Sendable {
    /// No marker left: the last run quit normally (or this is the first run).
    case clean
    /// The marker was still there: the last run did not quit normally (crash, `kill -9`, power loss). `crashReports`
    /// = macOS crash reports (`zonepad*.ips`) written after it started, newest first.
    case abnormal(startedAt: Date, build: String, crashReports: [URL])

    /// The `zonepad doctor` line: `last_exit: clean` or
    /// `last_exit: abnormal 2026-12-02T23:01 (ZE901, crash report: found)`.
    public var doctorLine: String {
        switch self {
        case .clean: return "last_exit: clean"
        case .abnormal(let started, _, let reports):
            return "last_exit: abnormal \(Self.minuteFormatter.string(from: started)) "
                + "(\(ErrorCode.ze901.rawValue), crash report: \(reports.isEmpty ? "none" : "found"))"
        }
    }

    static let minuteFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd'T'HH:mm"
        return f
    }()
}

/// Spec §21.3 ZP-72: `running.json` (pid, build commit, start time) written at launch and removed at a normal quit
/// (menu Quit, `zonepad quit`, logout — all through `applicationWillTerminate`). Found at the next launch = the
/// previous run ended abnormally → ZE901, and the crash reports macOS wrote after that start are looked up (paths
/// only). No signal handler: macOS's own `.ips` keeps the stack.
public final class RunMarker {
    public static var defaultDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Zonepad", isDirectory: true)
    }
    public static var defaultDiagnostics: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DiagnosticReports", isDirectory: true)
    }

    public let directory: URL
    public let diagnostics: URL
    private let fileManager: FileManager
    /// What `begin` found (nil before it ran).
    public private(set) var previous: PreviousRun?

    public var url: URL { directory.appendingPathComponent("running.json") }

    struct Record: Codable {
        var pid: Int32
        var build: String
        var startedAt: Date
    }

    public init(directory: URL = RunMarker.defaultDirectory, diagnostics: URL = RunMarker.defaultDiagnostics,
                fileManager: FileManager = .default) {
        self.directory = directory; self.diagnostics = diagnostics; self.fileManager = fileManager
    }

    /// What the marker on disk says now, without writing anything (the CLI's local doctor while the app is not
    /// running). A marker that cannot be read (damaged) still counts as abnormal, dated by the file's own
    /// modification time.
    public func peek(now: Date = Date()) -> PreviousRun {
        guard fileManager.fileExists(atPath: url.path) else { return .clean }
        let record = (try? Data(contentsOf: url)).flatMap { try? Self.decoder.decode(Record.self, from: $0) }
        let started = record?.startedAt
            ?? ((try? fileManager.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date) ?? now
        return .abnormal(startedAt: started, build: record?.build ?? "unknown", crashReports: crashReports(since: started, pid: record?.pid))
    }

    /// Reads what the previous run left (`peek`), then writes this run's marker.
    @discardableResult
    public func begin(build: String, now: Date, pid: Int32 = ProcessInfo.processInfo.processIdentifier) -> PreviousRun {
        let result = peek(now: now)
        previous = result
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data = try? Self.encoder.encode(Record(pid: pid, build: build, startedAt: now)) {
            try? data.write(to: url, options: .atomic)
        }
        return result
    }

    /// A normal quit: the marker goes away, so the next launch reports `clean`.
    public func endCleanly() {
        try? fileManager.removeItem(at: url)
    }

    /// `zonepad*.ips` / `Zonepad*.ips` in the DiagnosticReports folder modified at or after `date`, newest first.
    /// `pid` (the marker's run): a report that names another process id is not that run's — a `zonepad debug
    /// qc-windows` helper or a CLI call that crashed (review M9); one without a readable pid is kept.
    public func crashReports(since date: Date, pid: Int32? = nil, limit: Int = .max) -> [URL] {
        guard let names = try? fileManager.contentsOfDirectory(atPath: diagnostics.path) else { return [] }
        let found: [(URL, Date)] = names.compactMap { name in
            guard name.lowercased().hasPrefix("zonepad"), name.hasSuffix(".ips") else { return nil }
            let u = diagnostics.appendingPathComponent(name)
            guard let m = (try? fileManager.attributesOfItem(atPath: u.path)[.modificationDate]) as? Date, m >= date
            else { return nil }
            if let pid, let other = Self.processID(inReport: u), other != pid { return nil }
            return (u, m)
        }
        return found.sorted { $0.1 > $1.1 }.prefix(limit).map(\.0)
    }

    /// The `"pid" : 123` of a crash report (its first 256 KB); nil = none found.
    static func processID(inReport url: URL) -> Int32? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        let text = String(decoding: (try? h.read(upToCount: 262_144)) ?? Data(), as: UTF8.self)
        guard let r = text.range(of: #""pid"\s*:\s*\d+"#, options: .regularExpression) else { return nil }
        return Int32(text[r].split(separator: ":").last?.trimmingCharacters(in: .whitespaces) ?? "")
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }()
    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}
