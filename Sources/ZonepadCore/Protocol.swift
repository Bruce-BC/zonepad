import Foundation

public enum ListKind: String, Codable, Sendable { case monitors, presets, windows, favorites }

public enum PinCommand: String, Codable, Sendable { case on, off, status, clear }

/// §18.3 · §18.10: `zonepad license activate <key> | status | deactivate`.
public enum LicenseCommand: Codable, Equatable, Sendable {
    case activate(key: String)
    case status
    case deactivate
}

/// ZP-57 step 0: options for `zonepad debug mc-dump`. `out` nil = the app's default log path.
public struct MCDumpOptions: Codable, Equatable, Sendable {
    public var out: String?
    public var overlay: Bool
    public var titles: Bool
    public init(out: String? = nil, overlay: Bool = false, titles: Bool = false) {
        self.out = out; self.overlay = overlay; self.titles = titles
    }

    /// The app runs with its own working directory, so the CLI makes `out` absolute first (`~` = home).
    public func resolvingOut(cwd: String, home: String) -> MCDumpOptions {
        guard let p = out else { return self }
        var r = self
        r.out = resolvePath(p, cwd: cwd, home: home)
        return r
    }
}

public enum ZonepadRequest: Codable, Equatable, Sendable {
    case place(address: String, app: String?)
    case focusDirection(Direction)
    case focusMonitor(Int)
    case list(ListKind)
    case pin(PinCommand)
    /// §16.23 ZP-69: `zonepad pin mode swap|overlap|block` (until the app restarts); nil = `status`.
    case pinMode(OccupiedPolicy?)
    case reload
    case doctor
    case quit
    case debugMissionControlDump(MCDumpOptions)
    /// §16.21 ZP-58 step 0: what AX says about the focused window (no title).
    case debugWindow
    /// §25.4 ZP-93: `zonepad debug qc-windows [--kinds free,fixed,min,cells,async]` — zonepad's own test windows,
    /// placed through the normal path and compared (the app replies when done).
    case debugQCWindows([QCKind])
    /// §18: license activation, status and this Mac's seat; works without a license.
    case license(LicenseCommand)
    /// §16.17: `zonepad preset edit <key>` — open the split editor for that slot.
    case editPreset(PresetKey)
    /// §16.18: `zonepad monitors order 3 1 2` — the monitors by their number now, in the new order.
    case monitorOrder([Int])
    /// §16.18: `zonepad monitors order reset` — drop the editor's order (back to the base order).
    case monitorOrderReset
    /// §26.1 ZP-67: `zonepad support` — open the donation page in the default browser.
    case support
    /// §26.6 (Task 6d): `zonepad support ko-fi` — open the Ko-fi page.
    case supportKoFi
    /// §21.4 ZP-73: `zonepad report [--out <dir>] [--since <24h|7d>]` — the bug-report zip; `since` in seconds,
    /// `out` an absolute folder (the CLI resolves it) or nil = `~/Library/Logs/Zonepad/reports/`.
    case report(since: TimeInterval, out: String?)
    /// §23.1 ZP-80: `zonepad mode normal|magnet|locked|status` — `mode` nil = status. §23.6 ZP-99: one mode for every
    /// monitor. A set mode is saved (`modes.json`) across restarts.
    case mode(WindowMode?)
    /// §23.1: `zonepad mode --reset` (or `mode reset`) — the saved modes go; config.toml's `[window_mode]` applies.
    case modeReset
    /// §23.3 ZP-82: `zonepad unlock` — the focused window leaves the locked mode.
    case unlock
    /// §24.1 ZP-85: `zonepad settings` — open the settings window.
    case settings
    /// §24.5 ZP-89: `zonepad language en|ko|status` — the interface language (written to config.toml `[general]
    /// language`); nil = status. CLI replies themselves stay English.
    case language(Language?)
}

/// §21.4: `zonepad report` defaults and parsing.
public enum ReportRequest {
    /// `--since` default: the last 24 hours.
    public static let defaultSince: TimeInterval = 24 * 3_600

    /// `24h`, `7d`, `90m` → seconds; nil = not a positive whole number of minutes, hours or days.
    public static func parseSince(_ text: String) -> TimeInterval? {
        guard let unit = text.last, let n = Int(text.dropLast()), n > 0 else { return nil }
        switch unit {
        case "m": return TimeInterval(n) * 60
        case "h": return TimeInterval(n) * 3_600
        case "d": return TimeInterval(n) * 86_400
        default: return nil
        }
    }
}

/// `~`, `~/x`, absolute and relative paths → an absolute, standardized path (the app runs in its own directory).
public func resolvePath(_ p: String, cwd: String, home: String) -> String {
    let full: String
    if p == "~" { full = home }
    else if p.hasPrefix("~/") { full = (home as NSString).appendingPathComponent(String(p.dropFirst(2))) }
    else if p.hasPrefix("/") { full = p }
    else { full = (cwd as NSString).appendingPathComponent(p) }
    return (full as NSString).standardizingPath
}

public struct ZonepadResponse: Codable, Equatable, Sendable {
    public var ok: Bool
    public var message: String
    public var json: String?
    /// The CLI's exit status when it is not 0 / 1 (3 = license required, §18.8); nil = from `ok`.
    public var exitCode: Int32?
    /// §21.1 ZP-70: the `ZE` code of a failure (`--json` shows it; the CLI writes `zonepad: <code> <message>` to
    /// stderr); nil = no code — success, or an ordinary refusal. A String, so a newer app's codes still decode.
    public var code: String?
    public init(ok: Bool, message: String, json: String? = nil, exitCode: Int32? = nil, code: ErrorCode? = nil) {
        self.ok = ok; self.message = message; self.json = json; self.exitCode = exitCode; self.code = code?.rawValue
    }

    /// The CLI's stderr line for a response with a code (`zonepad: ZE101 Accessibility permission …`); nil = none.
    public var stderrLine: String? { code.map { "zonepad: \($0) \(message)" } }

    /// What the CLI prints (Task 9 fix round 2): a failure always goes to stderr — `zonepad: <code> <message>`, or
    /// `zonepad: <message>` without a code — and, with `--json`, its JSON to stdout as well; a success goes to stdout.
    public func cliOutput(json: Bool) -> (stdout: String?, stderr: String?) {
        if ok { return (json ? jsonOutput : message, nil) }
        return (json ? jsonOutput : nil, stderrLine ?? "zonepad: \(message)")
    }

    /// `--json` output: the list JSON when there is one, else (a failure, with or without a code) the whole response
    /// as JSON, else the message.
    public var jsonOutput: String {
        if let json { return json }
        guard !ok || code != nil, let data = try? JSONEncoder().encode(self), let text = String(data: data, encoding: .utf8)
        else { return message }
        return text
    }

    /// What the CLI process exits with.
    public var processExitCode: Int32 { exitCode ?? (ok ? 0 : 1) }

    /// Exit status of a tiling request refused because the trial is over and no key is active.
    public static let licenseRequiredExitCode: Int32 = 3
}

/// §21.1: how the CLI reports a failure of its own (no reply from the app): the stderr line and the exit code.
/// Exit codes stay as before (호출자 보존): 1 request failed · 2 app not running (ZE701) · 64 usage (ZE702).
public struct CLIFailure: Equatable {
    public var code: ErrorCode
    public var message: String
    public var exitCode: Int32
    public init(code: ErrorCode, message: String, exitCode: Int32) {
        self.code = code; self.message = message; self.exitCode = exitCode
    }

    /// `zonepad: ZE701 app is not running (socket …)`.
    public var stderrLine: String { "zonepad: \(code.rawValue) \(message)" }

    public static func usage(_ message: String) -> CLIFailure { CLIFailure(code: .ze702, message: message, exitCode: 64) }

    public static func socket(_ error: SocketError) -> CLIFailure {
        switch error {
        case .notRunning(let path): return CLIFailure(code: .ze701, message: "app is not running (socket \(path))", exitCode: 2)
        case .io(let m) where m.hasPrefix("no response"):
            return CLIFailure(code: .ze705, message: m, exitCode: 1)
        case .io(let m): return CLIFailure(code: .ze703, message: m, exitCode: 1)
        case .badResponse: return CLIFailure(code: .ze704, message: "bad response from app", exitCode: 1)
        }
    }
}

public enum CLICommand: Equatable {
    case help, version, runApp
    /// §25.5 ZP-94: `zonepad doctor --conflicts` — runs in the CLI process (read only, no app needed).
    case conflicts(json: Bool)
    case request(ZonepadRequest, json: Bool)
}

public struct CLIUsageError: Error, Equatable {
    public var message: String
    public init(message: String) { self.message = message }
}

public enum CLIParser {
    /// How long the CLI waits for a `debug` reply (the app opens and closes Mission Control first).
    public static let lateReplyTimeout: Double = 30
    public static let helpText = """
    usage: zonepad <command> [options]

    commands:
      place <monitor.preset.zones> [--app <name>]   place the focused (or named app's) window, e.g. 1.3.12
      focus <west|south|north|east>                 move focus in a direction
      focus monitor <n>                             move focus to monitor n
      list <monitors|presets|windows|favorites> [--json]   list state
      pin <on|off|status|clear>                     placed-zone pinning: toggle, show, forget records
      pin mode <swap|overlap|block|status>          placing onto a pinned zone: trade places, on top, or refuse
      mode <normal|magnet|locked|status>            window mode of every monitor: free mouse, snap to zones, or locked
      mode --reset                                  forget the saved modes; config.toml's [window_mode] applies
      unlock                                        release the focused window from the locked mode
      preset edit <key>                             open the split editor for a slot (1 2 3 q w e a s d z x c)
      monitors order <n…>|reset                     new monitor order by today's numbers (e.g. 3 1 2), or back to the default
      settings                                      open the settings window (every option, keyboard only)
      language <en|ko|status>                       interface language of menus, overlay and settings (CLI stays English)
      reload                                        reload config.toml
      doctor                                        check config, shortcuts, permission, license
      doctor --conflicts                            other key remappers / window managers on this Mac (read only)
      license <activate <key>|status|deactivate>    license commands (the free build answers: not required)
      support [ko-fi]                               open GitHub Sponsors (or Ko-fi) in the browser (optional; zonepad is free)
      report [--out <dir>] [--since <24h|7d>]       bug-report zip (logs, doctor, config; nothing is sent)
      quit                                          quit the running zonepad app
      app                                           run the menu bar app
      --help, --version

    debug:
      debug mc-dump [--out <path>] [--overlay] [--titles]   probe Mission Control's Dock AX tree and overlay level
      debug window                                  focused window: AX focus / main window, settable, enhanced UI
      debug qc-windows [--kinds free,fixed,min,cells,async]   QC test windows placed and compared (moves them on screen)
    """

    /// Arguments that mean "run the menu bar app" when the binary runs inside a `.app` bundle: none, or only
    /// what Launch Services / Xcode add — `-psn_*` and AppKit argument-domain defaults `-NS<Key> <value>`.
    public static func isAppLaunch(_ args: [String]) -> Bool {
        var i = 0
        while i < args.count {
            let a = args[i]
            if a.hasPrefix("-psn_") {
                i += 1
            } else if a.hasPrefix("-NS"), a.count > 3, i + 1 < args.count {
                i += 2
            } else {
                return false
            }
        }
        return true
    }

    public static func parse(_ args: [String]) -> Result<CLICommand, CLIUsageError> {
        var rest = args
        var json = false
        rest.removeAll { if $0 == "--json" { json = true; return true }; return false }
        func fail(_ m: String) -> Result<CLICommand, CLIUsageError> { .failure(CLIUsageError(message: m)) }
        func req(_ r: ZonepadRequest) -> Result<CLICommand, CLIUsageError> { .success(.request(r, json: json)) }

        guard let cmd = rest.first else { return .success(.help) }
        let a = Array(rest.dropFirst())
        switch cmd {
        case "--help", "-h", "help": return a.isEmpty ? .success(.help) : fail("unexpected arguments: \(a.joined(separator: " "))")
        case "--version", "-v", "version": return a.isEmpty ? .success(.version) : fail("unexpected arguments: \(a.joined(separator: " "))")
        case "app": return a.isEmpty ? .success(.runApp) : fail("unexpected arguments: \(a.joined(separator: " "))")
        case "support" where a == ["ko-fi"]: return req(.supportKoFi)  // §26.6
        case "doctor" where a == ["--conflicts"]: return .success(.conflicts(json: json))
        case "reload", "doctor", "quit", "support", "unlock", "settings":
            guard a.isEmpty else { return fail("unexpected arguments: \(a.joined(separator: " "))") }
            switch cmd {
            case "reload": return req(.reload)
            case "doctor": return req(.doctor)  // `doctor --conflicts` is matched above
            case "support": return req(.support)
            case "unlock": return req(.unlock)
            case "settings": return req(.settings)
            default: return req(.quit)
            }
        case "language":  // §24.5
            let usage = "language needs one of: en ko status"
            guard a.count == 1 else { return fail(usage) }
            if a[0] == "status" { return req(.language(nil)) }
            guard let l = Language(rawValue: a[0]) else { return fail(usage) }
            return req(.language(l))
        case "mode":  // §23.1
            let usage = "mode needs one of: normal magnet locked status --reset"
            guard let first = a.first else { return fail(usage) }
            // §23.6 ZP-99
            if a.contains("--monitor") { return fail("--monitor was removed — the mode applies to every monitor") }
            if first == "--reset" || first == "reset" {
                guard a.count == 1 else { return fail("mode --reset takes no other arguments") }
                return req(.modeReset)
            }
            let mode: WindowMode?
            if first == "status" { mode = nil } else {
                guard let m = WindowMode(rawValue: first) else { return fail(usage) }
                mode = m
            }
            guard a.count == 1 else { return fail(usage) }
            return req(.mode(mode))
        case "place":
            guard let addr = a.first else { return fail("place needs an address like 1.3.12") }
            guard ZoneAddress.parse(addr) != nil else { return fail("invalid address '\(addr)' (monitor.preset.zones, e.g. 1.3.12 or 0.q.12qw)") }
            var app: String? = nil
            var tail = Array(a.dropFirst())
            if !tail.isEmpty {
                guard tail.first == "--app", tail.count == 2 else { return fail("unexpected arguments: \(tail.joined(separator: " "))") }
                app = tail[1]; tail = []
            }
            return req(.place(address: addr, app: app))
        case "focus":
            guard let first = a.first else { return fail("focus needs a direction or 'monitor <n>'") }
            if first == "monitor" {
                guard a.count == 2, let n = Int(a[1]), n >= 1 else { return fail("focus monitor needs a number >= 1") }
                return req(.focusMonitor(n))
            }
            guard a.count == 1, let d = Direction(rawValue: first) else { return fail("unknown direction '\(first)' (west|south|north|east)") }
            return req(.focusDirection(d))
        case "list":
            guard a.count == 1, let k = ListKind(rawValue: a[0]) else { return fail("list needs one of: monitors presets windows favorites") }
            return req(.list(k))
        case "license":
            switch (a.first, a.count) {
            case ("activate", 2): return req(.license(.activate(key: a[1])))
            case ("status", 1): return req(.license(.status))
            case ("deactivate", 1): return req(.license(.deactivate))
            case ("activate", 1): return fail("license activate needs a key")
            default: return fail("license needs one of: activate <key> | status | deactivate")
            }
        case "pin":
            if a.first == "mode" {  // §16.23
                guard a.count == 2 else { return fail("pin mode needs one of: swap overlap block status") }
                if a[1] == "status" { return req(.pinMode(nil)) }
                guard let p = OccupiedPolicy(rawValue: a[1]) else { return fail("pin mode needs one of: swap overlap block status") }
                return req(.pinMode(p))
            }
            guard a.count == 1, let c = PinCommand(rawValue: a[0]) else { return fail("pin needs one of: on off status clear") }
            return req(.pin(c))
        case "preset":
            guard a.first == "edit", a.count == 2, let key = PresetKey(rawValue: a[1]) else {
                return fail("preset needs: edit <key> (one of \(PresetKey.allCases.map(\.rawValue).joined(separator: " ")))")
            }
            return req(.editPreset(key))
        case "monitors":
            guard a.first == "order", a.count >= 2 else { return fail("monitors needs: order <n…> | order reset") }
            let tail = Array(a.dropFirst())
            if tail == ["reset"] { return req(.monitorOrderReset) }
            let numbers = tail.compactMap { Int($0) }
            guard numbers.count == tail.count, numbers.allSatisfy({ $0 >= 1 }) else {
                return fail("monitors order needs monitor numbers >= 1 (e.g. 3 1 2) or reset")
            }
            guard Set(numbers).count == numbers.count else { return fail("monitors order: each monitor once") }
            return req(.monitorOrder(numbers))
        case "report":  // §21.4
            var since = ReportRequest.defaultSince
            var out: String?
            var tail = a[...]
            while let flag = tail.popFirst() {
                switch flag {
                case "--out":
                    guard let path = tail.popFirst(), !path.hasPrefix("--") else { return fail("--out needs a folder") }
                    out = path
                case "--since":
                    guard let v = tail.popFirst(), let s = ReportRequest.parseSince(v) else {
                        return fail("--since needs a period like 24h or 7d")
                    }
                    since = s
                default: return fail("unexpected argument: \(flag)")
                }
            }
            return req(.report(since: since, out: out))
        case "debug":
            if a.first == "window" {
                guard a.count == 1 else { return fail("unexpected arguments: \(a.dropFirst().joined(separator: " "))") }
                return req(.debugWindow)
            }
            if a.first == "qc-windows" {  // §25.4
                let rest = Array(a.dropFirst())
                if rest.isEmpty { return req(.debugQCWindows(QCKind.allCases)) }
                guard rest.count == 2, rest[0] == "--kinds", let kinds = QCCheck.parseKinds(rest[1]) else {
                    return fail("debug qc-windows takes --kinds <\(QCKind.allCases.map(\.rawValue).joined(separator: ","))>")
                }
                return req(.debugQCWindows(kinds))
            }
            guard a.first == "mc-dump" else { return fail("debug needs a subcommand: mc-dump | window | qc-windows") }
            var options = MCDumpOptions()
            var tail = Array(a.dropFirst())[...]
            while let flag = tail.popFirst() {
                switch flag {
                case "--overlay": options.overlay = true
                case "--titles": options.titles = true
                case "--out":
                    guard let path = tail.popFirst(), !path.hasPrefix("--") else { return fail("--out needs a path") }
                    options.out = path
                default: return fail("unexpected argument: \(flag)")
                }
            }
            return req(.debugMissionControlDump(options))
        default:
            return fail("unknown command '\(cmd)'")
        }
    }
}
