import AppKit
import Foundation
import ZonepadCore

/// What a report says about this Mac (spec §21.4 `summary.md`): no monitor names, sizes only.
public struct ReportEnvironment {
    public var build: String
    public var appVersion: String
    public var macOS: String
    public var arch: String
    /// One line per monitor in zonepad's order, e.g. `1: 1920x1080 @2x (landscape)`.
    public var monitors: [String]
    public var home: String
    public var now: () -> Date

    public init(build: String, appVersion: String, macOS: String, arch: String, monitors: [String], home: String,
                now: @escaping () -> Date = Date.init) {
        self.build = build; self.appVersion = appVersion; self.macOS = macOS; self.arch = arch
        self.monitors = monitors; self.home = home; self.now = now
    }

    /// This process: bundle build stamp, version, macOS, architecture; `displays` in zonepad's order (the app passes
    /// `orderedDisplays()`; nil = the screens as AppKit lists them).
    public static func current(build: String?, displays: [DisplayInfo]? = nil) -> ReportEnvironment {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let os = "macOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
        #if arch(arm64)
        let arch = "arm64"
        #else
        let arch = "x86_64"
        #endif
        let screens = NSScreen.screens
        func scale(width: Double, height: Double) -> String {
            guard let s = screens.first(where: { Double($0.frame.width) == width && Double($0.frame.height) == height })
            else { return "?" }
            let f = s.backingScaleFactor
            return f == f.rounded() ? "\(Int(f))x" : String(format: "%.1fx", f)
        }
        let sizes: [(Double, Double)] = displays.map { $0.map { ($0.frame.width, $0.frame.height) } }
            ?? screens.map { (Double($0.frame.width), Double($0.frame.height)) }
        let monitors = sizes.enumerated().map { i, s in
            "\(i + 1): \(Int(s.0))x\(Int(s.1)) @\(scale(width: s.0, height: s.1)) (\(Orientation.of(width: s.0, height: s.1).rawValue))"
        }
        return ReportEnvironment(build: build ?? "unknown", appVersion: ZonepadKitVersion.value, macOS: os, arch: arch,
                                 monitors: monitors, home: FileManager.default.homeDirectoryForCurrentUser.path)
    }
}

public struct ReportError: Error, Equatable {
    public var message: String
    public init(_ message: String) { self.message = message }
}

/// The finished report: the zip, the files inside it (paths in the zip), and what could not be included (with why).
public struct ReportResult: Equatable {
    public var zip: URL
    public var files: [String]
    public var missing: [String]

    /// What the CLI prints: the zip, then every file in it (the user checks them before uploading, §21.4).
    public var text: String {
        var lines = ["report: \(zip.path)", "files in the zip (open and check them before you upload):"]
        lines += files.map { "  \($0)" }
        if !missing.isEmpty { lines.append("not included:"); lines += missing.map { "  \($0)" } }
        lines.append("nothing was sent; attach the zip to a GitHub issue yourself (docs/BUG_REPORTING.md)")
        return lines.joined(separator: "\n")
    }
}

/// Spec §21.4 ZP-73: `zonepad report` — `summary.md`, `doctor.txt`, `zonepad.log` and `placement.log` (the `since`
/// period), `config.toml` (`[license]` values and emails redacted), `crash/*.ips` (latest 3), every file through
/// `Redaction`. Zipped with `/usr/bin/ditto -c -k`; never touches the network. A file that cannot be added is listed
/// in `summary.md` and in `missing`; only a zip that cannot be written fails the whole report.
public final class ReportBuilder {
    public static var defaultOutDirectory: URL { AppLog.defaultDirectory.appendingPathComponent("reports", isDirectory: true) }

    let log: URL
    let placementLog: URL
    let configURL: URL
    let marker: RunMarker?
    let doctor: () -> String
    let environment: ReportEnvironment
    static let maxCrashReports = 3

    public init(log: URL, placementLog: URL, configURL: URL, marker: RunMarker?, doctor: @escaping () -> String,
                environment: ReportEnvironment) {
        self.log = log; self.placementLog = placementLog; self.configURL = configURL; self.marker = marker
        self.doctor = doctor; self.environment = environment
    }

    static let stampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyyMMdd'T'HHmmss"
        return f
    }()

    /// `out` nil = `~/Library/Logs/Zonepad/reports/`.
    public func build(since: TimeInterval, out: URL? = nil) throws -> ReportResult {
        let fm = FileManager.default
        let now = environment.now()
        let cutoff = now.addingTimeInterval(-since)
        let safeBuild = environment.build.replacingOccurrences(of: "/", with: "-")
        let name = "zonepad-report-\(safeBuild)-\(Self.stampFormatter.string(from: now))"
        let staging = fm.temporaryDirectory.appendingPathComponent("zonepad-report-\(UUID().uuidString)", isDirectory: true)
        let root = staging.appendingPathComponent(name, isDirectory: true)
        defer { try? fm.removeItem(at: staging) }
        do { try fm.createDirectory(at: root, withIntermediateDirectories: true) } catch {
            throw ReportError("cannot create a folder for the report: \(error.localizedDescription)")
        }
        var files: [String] = [], missing: [String] = []
        let home = environment.home
        func put(_ path: String, _ text: String) {
            let u = root.appendingPathComponent(path)
            do {
                try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(Redaction.apply(text, home: home).utf8).write(to: u)
                files.append(path)
            } catch {
                missing.append("\(path) (cannot write: \(error.localizedDescription))")
            }
        }

        put("doctor.txt", doctor())

        let logLines = Self.lines(of: log, since: cutoff)
        if let logLines { put("zonepad.log", logLines.joined(separator: "\n")) }
        else { missing.append("zonepad.log (no log yet)") }
        if let trace = Self.lines(of: placementLog, since: cutoff) { put("placement.log", trace.joined(separator: "\n")) }
        else { missing.append("placement.log (absent: [debug] placement_trace is off)") }

        if fm.fileExists(atPath: configURL.path) {
            if let text = try? String(contentsOf: configURL, encoding: .utf8) { put("config.toml", Redaction.config(text)) }
            else { missing.append("config.toml (cannot read)") }
        } else {
            missing.append("config.toml (no file: defaults in use)")
        }

        for u in crashReports(since: cutoff) {
            if let text = try? String(contentsOf: u, encoding: .utf8) { put("crash/\(u.lastPathComponent)", text) }
            else { missing.append("crash/\(u.lastPathComponent) (cannot read)") }
        }

        let codes = Self.topCodes(logLines ?? [])
        // summary.md lists itself first, then the rest
        let summaryFiles = ["summary.md"] + files
        put("summary.md", summary(now: now, since: since, codes: codes, files: summaryFiles, missing: missing))
        files = ["summary.md"] + files.filter { $0 != "summary.md" }

        let dir = out ?? Self.defaultOutDirectory
        do { try fm.createDirectory(at: dir, withIntermediateDirectories: true) } catch {
            throw ReportError("cannot create \(dir.path): \(error.localizedDescription)")
        }
        let zip = dir.appendingPathComponent(name + ".zip")
        try? fm.removeItem(at: zip)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-c", "-k", "--keepParent", root.path, zip.path]
        let errPipe = Pipe()
        p.standardError = errPipe
        p.standardOutput = FileHandle.nullDevice
        do { try p.run() } catch { throw ReportError("cannot run ditto: \(error.localizedDescription)") }
        p.waitUntilExit()
        guard p.terminationStatus == 0, fm.fileExists(atPath: zip.path) else {
            let why = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw ReportError("cannot write \(zip.path): \(why.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        return ReportResult(zip: zip, files: files.map { "\(name)/\($0)" }, missing: missing)
    }

    /// The previous (crashed) run's crash reports, even older than the period, plus any written in the period, newest first, at most 3.
    func crashReports(since cutoff: Date) -> [URL] {
        guard let marker else { return [] }
        var all: [URL] = []
        // the app: what its launch found; the CLI while the app is not running: the marker on disk (the crashed run)
        if case .abnormal(_, _, let reports) = marker.previous ?? marker.peek() { all = reports }
        for u in marker.crashReports(since: cutoff) where !all.contains(u) { all.append(u) }
        let fm = FileManager.default
        func modified(_ u: URL) -> Date { ((try? fm.attributesOfItem(atPath: u.path)[.modificationDate]) as? Date) ?? .distantPast }
        return Array(all.sorted { modified($0) > modified($1) }.prefix(Self.maxCrashReports))
    }

    /// The lines of `url` and its rotated copies, oldest first, from `cutoff` on; nil = no such file at all. A line
    /// without a time of its own goes with the line before it.
    static func lines(of url: URL, since cutoff: Date) -> [String]? {
        let generations = RotatingFile.generations(of: url)
        guard !generations.isEmpty else { return nil }
        var out: [String] = []
        var keep = false
        for u in generations.reversed() {
            guard let text = try? String(contentsOf: u, encoding: .utf8) else { continue }
            for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
                if let t = AppLog.time(ofLine: line) { keep = t >= cutoff }
                if keep { out.append(String(line)) }
            }
        }
        return out
    }

    /// The most frequent codes (ERROR / WARN lines), most first, at most 10; one hang (two ZE902 lines) counts once.
    static func topCodes(_ lines: [String]) -> [(code: String, count: Int)] {
        var counts: [String: Int] = [:]
        for l in lines {
            let parts = l.split(separator: " ", maxSplits: 3)
            guard parts.count >= 3, parts[1] == "ERROR" || parts[1] == "WARN", ErrorCode(rawValue: String(parts[2])) != nil
            else { continue }
            // a hang writes two ZE902 lines (detected · recovered): count it once
            if parts[2] == "ZE902", l.contains(" main=recovered") { continue }
            counts[String(parts[2]), default: 0] += 1
        }
        return counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(10)
            .map { ($0.key, $0.value) }
    }

    func summary(now: Date, since: TimeInterval, codes: [(code: String, count: Int)], files: [String],
                 missing: [String]) -> String {
        let e = environment
        var s = """
        # zonepad report

        - build: \(e.build)
        - app version: \(e.appVersion)
        - macOS: \(e.macOS)
        - architecture: \(e.arch)
        - made: \(AppLog.isoFormatter.string(from: now)) · period: last \(Self.period(since))
        - monitors (\(e.monitors.count), zonepad's order):

        """
        s += e.monitors.map { "  - \($0)" }.joined(separator: "\n") + "\n\n"
        s += "## error codes in the period (top 10)\n\n"
        s += codes.isEmpty ? "- none\n" : codes.map { "- \($0.code) × \($0.count) — \(ErrorCode(rawValue: $0.code)?.summary ?? "")" }
            .joined(separator: "\n") + "\n"
        s += "\n## files in this report\n\n" + files.map { "- \($0)" }.joined(separator: "\n") + "\n"
        if !missing.isEmpty { s += "\n## not included\n\n" + missing.map { "- \($0)" }.joined(separator: "\n") + "\n" }
        let first = codes.first?.code
        s += """

        ## issue draft (copy into the bug form; check this zip first)

        Title: [\(first ?? "no-code")] <what went wrong, in a few words> — <app, e.g. Brave>

        - What I did (keys in order, e.g. `alt+tab` → `2` → `q` → `1`):
        - Expected:
        - Actual:
        - Every time / sometimes:
        - Error code: \(first ?? "none")
        - build: \(e.build)
        - macOS: \(e.macOS)
        - Monitors: \(e.monitors.joined(separator: "; "))
        - Related app(s):

        Do not paste license keys, order numbers or email addresses (docs/BUG_REPORTING.md).

        """
        return s
    }

    static func period(_ seconds: TimeInterval) -> String {
        let s = Int(seconds)
        if s % 86_400 == 0 { return "\(s / 86_400)d" }
        if s % 3_600 == 0 { return "\(s / 3_600)h" }
        return "\(s / 60)m"
    }
}

/// Spec §21.5: the GitHub 「new issue」 page of the bug form with build, macOS and the code filled in (issue-form field
/// ids `build`, `macos`, `code`; the title `[ZE301] ` or `[no-code] `). The zip is attached by the user.
public enum IssueURL {
    /// Every reserved character of a query value is escaped (`+` too: GitHub reads a bare `+` as a space).
    static let valueAllowed: CharacterSet = {
        var s = CharacterSet.urlQueryAllowed
        s.remove(charactersIn: "&=+#?/:@!$'()*,;[]")
        return s
    }()

    /// nil when `repo` is not `owner/name`.
    public static func make(repo: String, build: String, macOS: String, code: ErrorCode?) -> URL? {
        let parts = repo.split(separator: "/")
        guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty }) else { return nil }
        let items: [(String, String)] = [
            ("template", "bug_report.yml"),
            ("title", "[\(code?.rawValue ?? "no-code")] "),
            ("build", build),
            ("macos", macOS),
            ("code", code?.rawValue ?? "none"),
        ]
        let query = items.map { k, v in
            "\(k)=\(v.addingPercentEncoding(withAllowedCharacters: valueAllowed) ?? "")"
        }.joined(separator: "&")
        return URL(string: "https://github.com/\(parts[0])/\(parts[1])/issues/new?\(query)")
    }
}
