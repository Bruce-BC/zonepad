import Foundation

/// The area an error code belongs to: the first digit of its number (spec §21.1 ZP-70).
public enum ErrorArea: Int, CaseIterable, Sendable {
    case permission = 1, input = 2, placement = 3, configuration = 4, overlay = 5, license = 6, cli = 7, internalError = 9
}

/// Spec §21.1 ZP-70: every `ZE` code zonepad shows — in notices, the menu bar, `zonepad doctor`, CLI stderr, the
/// `--json` `code` field and the app log, always the same value. This table is the source of truth; the spec table
/// is checked against it by a test. A code never changes its meaning, and a dropped code's number is never reused.
public enum ErrorCode: String, CaseIterable, Sendable, Codable {
    // ZE1xx permission · AX
    case ze101 = "ZE101", ze102 = "ZE102", ze103 = "ZE103"
    // ZE2xx input · event tap
    case ze201 = "ZE201", ze202 = "ZE202", ze203 = "ZE203"
    // ZE3xx placement
    case ze301 = "ZE301", ze302 = "ZE302", ze303 = "ZE303", ze304 = "ZE304", ze305 = "ZE305", ze306 = "ZE306", ze307 = "ZE307"
    // ZE4xx configuration
    case ze401 = "ZE401", ze402 = "ZE402", ze403 = "ZE403", ze404 = "ZE404", ze405 = "ZE405"
    // ZE5xx overlay · monitors
    case ze501 = "ZE501", ze502 = "ZE502"
    // ZE6xx license (dormant in the free build, §26.2)
    case ze601 = "ZE601", ze602 = "ZE602", ze603 = "ZE603", ze604 = "ZE604"
    // ZE7xx CLI · socket
    case ze701 = "ZE701", ze702 = "ZE702", ze703 = "ZE703", ze704 = "ZE704", ze705 = "ZE705"
    // ZE9xx abnormal exit · internal
    case ze901 = "ZE901", ze902 = "ZE902", ze999 = "ZE999"

    public var area: ErrorArea {
        let digit = Int(String(rawValue.dropFirst(2).prefix(1))) ?? 9
        return ErrorArea(rawValue: digit) ?? .internalError
    }

    /// One English line (CLI stderr, the log, the report's summary).
    public var summary: String {
        switch self {
        case .ze101: return "Accessibility permission is not granted"
        case .ze102: return "Accessibility call timed out"
        case .ze103: return "could not capture the target window"
        case .ze201: return "event tap was disabled by a timeout (re-enabled)"
        case .ze202: return "event tap could not be created"
        case .ze203: return "Secure Input is on: keys cannot be received"
        case .ze301: return "window frame differs from the target after the corrections"
        case .ze302: return "window refused the size change"
        case .ze303: return "leaving full screen timed out"
        case .ze304: return "Space changed while a placement was in flight"
        case .ze305: return "locked window kept being moved; its lock was released"
        case .ze306: return "window moved by another tool after it landed"
        case .ze307: return "target monitor's full-screen app did not leave, or could not be judged"
        case .ze401: return "config.toml syntax error"
        case .ze402: return "config.toml value out of range"
        case .ze403: return "config.toml key conflict"
        case .ze404: return "saved state file unreadable; kept as .corrupt, started empty"
        case .ze405: return "saved state file could not be written"
        case .ze501: return "session cancelled: the monitor setup changed"
        case .ze502: return "Mission Control accessibility tree did not settle in time"
        case .ze601: return "license key format"
        case .ze602: return "license signature mismatch"
        case .ze603: return "license device limit reached"
        case .ze604: return "trial over"
        case .ze701: return "app is not running"
        case .ze702: return "usage error"
        case .ze703: return "socket I/O error"
        case .ze704: return "bad response from the app"
        case .ze705: return "timed out waiting for the app"
        case .ze901: return "the previous run ended abnormally"
        case .ze902: return "main thread stopped responding for 2 s or more"
        case .ze999: return "unclassified internal error"
        }
    }

    /// §16.22 ZP-59 (Task 3h): the target monitor's full-screen app did not leave within 3 s, or whether the monitor
    /// shows a full-screen app could not be told (판정 애매) — the window was not moved. Kept as a string constant for
    /// the trace lines written before the table existed.
    public static let targetFullScreen = ErrorCode.ze307.rawValue
}


/// §21.2 ZP-71 log levels: ERROR (a code) · WARN (a code, recovered by itself) · INFO (start, quit, reload, monitors,
/// build) · DEBUG (only with `[debug] log_level = "debug"`).
public enum LogLevel: String, CaseIterable, Sendable, Comparable {
    case error = "ERROR", warn = "WARN", info = "INFO", debug = "DEBUG"

    /// `[debug] log_level` accepts the lowest level written: `info` or `debug`.
    public init?(configValue: String) {
        switch configValue.lowercased() {
        case "info": self = .info
        case "debug": self = .debug
        default: return nil
        }
    }

    private var rank: Int { [.error: 0, .warn: 1, .info: 2, .debug: 3][self] ?? 3 }
    /// `error < warn < info < debug`: a line is written when its level is <= the configured one.
    public static func < (a: LogLevel, b: LogLevel) -> Bool { a.rank < b.rank }
}
