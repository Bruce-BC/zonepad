import Foundation

public enum ListKind: String, Codable, Sendable { case monitors, presets, windows, favorites }

public enum PinCommand: String, Codable, Sendable { case on, off, status, clear }

public enum ZonepadRequest: Codable, Equatable, Sendable {
    case place(address: String, app: String?)
    case focusDirection(Direction)
    case focusMonitor(Int)
    case list(ListKind)
    case pin(PinCommand)
    case reload
    case doctor
    case quit
}

public struct ZonepadResponse: Codable, Equatable, Sendable {
    public var ok: Bool
    public var message: String
    public var json: String?
    public init(ok: Bool, message: String, json: String? = nil) {
        self.ok = ok; self.message = message; self.json = json
    }
}

public enum CLICommand: Equatable {
    case help, version, runApp
    case request(ZonepadRequest, json: Bool)
}

public struct CLIUsageError: Error, Equatable {
    public var message: String
    public init(message: String) { self.message = message }
}

public enum CLIParser {
    public static let helpText = """
    usage: zonepad <command> [options]

    commands:
      place <monitor.preset.zones> [--app <name>]   place the focused (or named app's) window, e.g. 1.3.12
      focus <west|south|north|east>                 move focus in a direction
      focus monitor <n>                             move focus to monitor n
      list <monitors|presets|windows|favorites> [--json]   list state
      pin <on|off|status|clear>                     placed-zone pinning: toggle, show, forget records
      reload                                        reload config.toml
      doctor                                        check config, shortcuts, permission
      quit                                          quit the running zonepad app
      app                                           run the menu bar app
      --help, --version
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
        case "reload", "doctor", "quit":
            guard a.isEmpty else { return fail("unexpected arguments: \(a.joined(separator: " "))") }
            return req(cmd == "reload" ? .reload : cmd == "doctor" ? .doctor : .quit)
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
        case "pin":
            guard a.count == 1, let c = PinCommand(rawValue: a[0]) else { return fail("pin needs one of: on off status clear") }
            return req(.pin(c))
        default:
            return fail("unknown command '\(cmd)'")
        }
    }
}
