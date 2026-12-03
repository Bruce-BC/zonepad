import Foundation
import os
import ZonepadCore

/// An append-only text file that rotates when it would pass `maxBytes`: `name` → `name.1` → … → `name.<keep>`, the
/// oldest dropped (spec §21.2: 1 MB × 3). The folder and the file are created at the first line only. Thread-safe.
public final class RotatingFile: @unchecked Sendable {
    public let url: URL
    public let maxBytes: Int
    public let keep: Int
    private let lock = NSLock()

    public init(url: URL, maxBytes: Int = 1_048_576, keep: Int = 3) {
        self.url = url; self.maxBytes = maxBytes; self.keep = keep
    }

    /// `url` and its rotated copies, newest first (only those that exist).
    public static func generations(of url: URL, keep: Int = 3) -> [URL] {
        ([url] + (1...max(1, keep)).map { URL(fileURLWithPath: url.path + ".\($0)") })
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    public func append(_ line: String) {
        let data = Data((line + "\n").utf8)
        lock.lock(); defer { lock.unlock() }
        let fm = FileManager.default
        let size = (try? fm.attributesOfItem(atPath: url.path)[.size] as? Int) ?? nil
        if let size, size > 0, size + data.count > maxBytes { rotate() }
        if !fm.fileExists(atPath: url.path) {
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            fm.createFile(atPath: url.path, contents: data)
            return
        }
        guard let h = try? FileHandle(forWritingTo: url) else { return }
        defer { try? h.close() }
        _ = try? h.seekToEnd()
        try? h.write(contentsOf: data)
    }

    /// Lock held.
    private func rotate() {
        let fm = FileManager.default
        func gen(_ n: Int) -> String { n == 0 ? url.path : url.path + ".\(n)" }
        try? fm.removeItem(atPath: gen(keep))
        for n in stride(from: keep - 1, through: 0, by: -1) where fm.fileExists(atPath: gen(n)) {
            try? fm.moveItem(atPath: gen(n), toPath: gen(n + 1))
        }
    }
}

/// Spec §21.2 ZP-71: the app log, `~/Library/Logs/Zonepad/zonepad.log` (rotated 1 MB × 3) and the unified log
/// (subsystem `app.zonepad`, Console.app). One line per event:
/// `2026-12-02T23:10:04.512+09:00 ERROR ZE301 placement=42 target=1920x1080@0,0 actual=1910x1080@5,0 retries=3 build=f8858bf`.
/// Never written: window titles, key input, license keys, emails; the home folder is `~` (`Redaction`). Callers pass
/// fields they chose (no free text from windows); every line is redacted again before it is written. Thread-safe:
/// the tap thread writes ZE2xx and ZE902, main the rest.
public final class AppLog: @unchecked Sendable {
    public static var defaultDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Zonepad", isDirectory: true)
    }
    public static let fileName = "zonepad.log"

    public let file: RotatingFile
    public var url: URL { file.url }
    private let clock: () -> Date
    private let build: String
    private let home: String
    private let system: Logger?
    private let lock = NSLock()
    private var _level: LogLevel = .info

    /// `clock` gives the line time (tests fix it); `unified` = also write to `os.Logger` (off in tests).
    public init(directory: URL = AppLog.defaultDirectory, maxBytes: Int = 1_048_576, keep: Int = 3,
                clock: @escaping () -> Date = Date.init, build: String? = nil,
                home: String = FileManager.default.homeDirectoryForCurrentUser.path, unified: Bool = false) {
        file = RotatingFile(url: directory.appendingPathComponent(Self.fileName), maxBytes: maxBytes, keep: keep)
        self.clock = clock
        self.build = build ?? "unknown"
        self.home = home
        system = unified ? Logger(subsystem: "app.zonepad", category: "app") : nil
    }

    /// Lowest level written (`[debug] log_level`): `.info` (default) or `.debug`.
    public var level: LogLevel {
        get { lock.lock(); defer { lock.unlock() }; return _level }
        set { lock.lock(); _level = newValue; lock.unlock() }
    }

    public func log(_ level: LogLevel, _ code: ErrorCode?, _ fields: [(String, String)]) {
        guard level <= self.level else { return }
        let line = Redaction.apply(Self.line(time: clock(), level: level, code: code, fields: fields, build: build), home: home)
        file.append(line)
        guard let system else { return }
        let text = line.split(separator: " ", maxSplits: 1).dropFirst().first.map(String.init) ?? line
        switch level {
        case .error: system.error("\(text, privacy: .public)")
        case .warn: system.warning("\(text, privacy: .public)")
        case .info: system.info("\(text, privacy: .public)")
        case .debug: system.debug("\(text, privacy: .public)")
        }
    }

    /// Convenience: an error with a code (ERROR), or a recovered one (WARN).
    public func error(_ code: ErrorCode, _ fields: [(String, String)] = []) { log(.error, code, fields) }
    public func warn(_ code: ErrorCode, _ fields: [(String, String)] = []) { log(.warn, code, fields) }
    public func info(_ fields: [(String, String)]) { log(.info, nil, fields) }

    static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        f.timeZone = .current
        return f
    }()

    /// `<time> <LEVEL> [<code>] k=v … build=<commit>`; a value with spaces, quotes or `=` is quoted, newlines become
    /// spaces, so one event is always one line.
    public static func line(time: Date, level: LogLevel, code: ErrorCode?, fields: [(String, String)], build: String) -> String {
        var parts = [isoFormatter.string(from: time), level.rawValue]
        if let code { parts.append(code.rawValue) }
        for (k, v) in fields + [("build", build)] { parts.append("\(k)=\(value(v))") }
        return parts.joined(separator: " ")
    }

    static func value(_ v: String) -> String {
        let flat = v.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
        guard flat.isEmpty || flat.contains(where: { $0 == " " || $0 == "\"" || $0 == "=" }) else { return flat }
        return "\"" + flat.replacingOccurrences(of: "\"", with: "'") + "\""
    }

    /// The time at the start of a log line (or a placement trace line); nil = not one.
    public static func time(ofLine line: Substring) -> Date? {
        guard let space = line.firstIndex(of: " ") else { return nil }
        return isoFormatter.date(from: String(line[..<space]))
    }

    /// A frame as `WxH@x,y` (whole points).
    public static func frame(_ r: Rect?) -> String {
        guard let r else { return "none" }
        func n(_ v: Double) -> String { v.isFinite ? String(Int(v.rounded())) : "?" }
        return "\(n(r.width))x\(n(r.height))@\(n(r.x)),\(n(r.y))"
    }
}
