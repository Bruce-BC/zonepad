import Darwin
import Foundation
import ZonepadCore

/// Task 9 fix round 2 (spec §21.3): SIGTERM (`kill`, an installer's fallback, launchd at logout) quits through the
/// normal path instead of ending the process at once, so `applicationWillTerminate` removes `running.json` and the
/// next launch does not report a false ZE901. Not a crash handler: it only turns a polite "please quit" into the
/// same quit as the menu; crashes still leave the marker and macOS's `.ips`.
public enum TerminationSignal {
    /// Ignores the default action of SIGTERM and runs `handler` on `queue` instead (the app: main →
    /// `NSApp.terminate(nil)`). Keep the returned source alive.
    public static func install(queue: DispatchQueue = .main, handler: @escaping () -> Void) -> DispatchSourceSignal {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: queue)
        source.setEventHandler(handler: handler)
        source.resume()
        return source
    }
}

/// Spec §21.1: ZE101 when Accessibility trust is missing or lost, ZE203 when Secure Input turns on — each once per
/// change of its own state, so a toggle of the other one never logs it again (review minor 1).
public struct PermissionLogFilter {
    private var trusted: Bool?
    private var secureInput: Bool?
    public init() {}

    public mutating func codes(trusted t: Bool, secureInput s: Bool) -> [ErrorCode] {
        var out: [ErrorCode] = []
        if t != trusted, !t { out.append(.ze101) }
        if s != secureInput, s { out.append(.ze203) }
        trusted = t
        secureInput = s
        return out
    }
}
