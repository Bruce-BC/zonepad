import AppKit
import ZonepadCore

/// §16.19 ZP-48 step 0: one line per placement event, for diagnosing windows that do not end up in their zone
/// (`[debug] placement_trace`). Diagnosis only — nothing here changes a window. Lines carry the time, pid, app
/// name, a placement serial, the event and a frame; never a window title. `PlacementService` calls it only while
/// the option is on, so nothing (no folder, no file) is written when it is off.
/// §16.21 ZP-58 events: `capture` / `capture-failed` (the session's target, before any placement: `placement=-`),
/// `start` (with `enhancedUI=yes|no|n/a`), `enhancedUI` (bypass `off` / `restored`), `setFrame` / `setOrigin`
/// (the first application, with its `order`), `step` (the frame read right after each AX request), `reread`
/// (the verify reads), `correct` (a re-application), `settled` / `gave-up` / `gone` / `superseded` (the end).
public final class PlacementTrace {
    public static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Zonepad/placement.log")
    }

    static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        f.timeZone = .current
        return f
    }()

    private let write: (String) -> Void
    private let now: () -> Date
    private let appName: (Int32) -> String

    /// `write` gets one complete line (with its newline stripped); tests pass a recorder instead of the file.
    public init(write: @escaping (String) -> Void = PlacementTrace.fileWriter(url: PlacementTrace.defaultURL),
                now: @escaping () -> Date = Date.init,
                appName: @escaping (Int32) -> String = PlacementTrace.runningAppName) {
        self.write = write; self.now = now; self.appName = appName
    }

    func record(pid: Int32, placement: Int?, event: String, frame: Rect?, detail: String? = nil) {
        write(Self.line(time: now(), pid: pid, app: appName(pid), placement: placement, event: event, frame: frame,
                        detail: detail))
    }

    /// `2026-12-02T20:15:01.250+09:00 pid=4242 app="Brave Browser" placement=3 event=setFrame frame=-1920,25,960x527 …`
    /// `placement` nil (`placement=-`) = not part of a placement (the capture).
    static func line(time: Date, pid: Int32, app: String, placement: Int?, event: String, frame: Rect?,
                     detail: String?) -> String {
        let name = app.replacingOccurrences(of: "\"", with: "'").replacingOccurrences(of: "\n", with: " ")
        let serial = placement.map(String.init) ?? "-"
        var l = "\(isoFormatter.string(from: time)) pid=\(pid) app=\"\(name)\" placement=\(serial) event=\(event) "
            + "frame=\(frame.map(text) ?? "none")"
        if let detail, !detail.isEmpty { l += " " + detail }
        return l
    }

    /// `x,y,wxh` in AX points; whole numbers without decimals, others with one.
    static func text(_ r: Rect) -> String {
        func n(_ v: Double) -> String {
            guard v.isFinite else { return "?" }
            return v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v)
        }
        return "\(n(r.x)),\(n(r.y)),\(n(r.width))x\(n(r.height))"
    }

    public static func runningAppName(_ pid: Int32) -> String {
        NSRunningApplication(processIdentifier: pid)?.localizedName ?? "?"
    }

    /// Appends each line to `url`; the folder and the file are created at the first line only.
    public static func fileWriter(url: URL) -> (String) -> Void {
        { line in
            let fm = FileManager.default
            let data = Data((line + "\n").utf8)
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
    }
}
