import Foundation
import ZonepadCore

// Spec §16.22 ZP-59: a placement onto a monitor whose visible Space is another window's full-screen app. AX moves a
// window onto that monitor's desktop Space — behind the full-screen Space, out of sight. So the target monitor is
// judged first (동작 1): `exit` pops the full-screen app out and places once it has left (2–3), giving up after 3 s
// (4); `refuse` leaves everything (해석 B). Unsure = no move (5). Also the §16.15 wait of a full-screen window itself.

/// §16.22 해석 B: the short push toward the target monitor and back that shows a refused placement.
public enum RefusalBounce {
    /// How far the window is pushed toward the target monitor (pt) and how long the push and return take (s).
    public static let distance = 24.0
    public static let duration = 0.18
    /// Perceptual duration (ms) of each leg's live spring: a spring's motion ends in about twice its perceptual
    /// duration, so the two legs take about `duration` (the live animator ends a leg at the next 0.1 s step).
    public static var legSpringMs: Int { Int((duration * 1000 / 4).rounded()) }

    /// `home` pushed `distance` toward the point `(x, y)`; nil when there is no direction (the same centre).
    static func pushed(_ home: Rect, toward x: Double, _ y: Double) -> Rect? {
        let dx = x - home.midX, dy = y - home.midY
        let length = (dx * dx + dy * dy).squareRoot()
        guard length >= 1, length.isFinite else { return nil }
        let k = min(distance, length) / length
        return Rect(x: home.x + dx * k, y: home.y + dy * k, width: home.width, height: home.height)
    }
}

/// The target monitor's full-screen app a placement waits for (`exit`).
struct TargetExit {
    let window: WindowPort
    let display: DisplayInfo
    let monitor: Int
    let pid: Int32
}

/// One placement waiting for full screen to end: the window's own (§16.15, `ownExit`), the target monitor's
/// (§16.22, `target`), or both. Main thread only.
final class FullScreenWait {
    let address: ZoneAddress
    let window: WindowPort
    let currentIndex: Int?
    let traceID: Int?
    let ownExit: Bool
    let target: TargetExit?
    var polls = 0
    var lastFrame: Rect?
    /// §16.15: equal windowed frames of the window in a row (beyond the first).
    var stable = 0
    /// §16.22: windowed reads of the target monitor in a row.
    var targetReads = 0
    var active = true
    init(address: ZoneAddress, window: WindowPort, currentIndex: Int?, traceID: Int?, ownExit: Bool, target: TargetExit?) {
        self.address = address; self.window = window; self.currentIndex = currentIndex; self.traceID = traceID
        self.ownExit = ownExit; self.target = target
    }
}

/// §30.10 ①: a hotswap of monitors `a` ⇄ `b` waiting for `windows` to leave full screen (each windowed with the same
/// frame `fullScreenStableReads` reads in a row). Main thread only.
final class HotswapWait {
    let a: Int, b: Int
    let windows: [WindowPort]
    var lastFrames: [Rect?]
    var stable: [Int]
    var polls = 0
    var active = true
    /// §30.11 R1: when the chord was let go (the `hotswap-group` line's start).
    var released: Double?
    /// §30.11 R1: Space changes seen while waiting (leaving a full-screen Space is one).
    var spaceChanges = 0
    /// §30.10 ① fix (2026-12-04 user report): the window ids listed (on screen) when the chord was let go — only these
    /// swap; windows that leaving full screen brings into view (A's desktop behind its full-screen Space) stay.
    var listed: Set<Int> = []
    init(a: Int, b: Int, windows: [WindowPort]) {
        self.a = a; self.b = b; self.windows = windows
        lastFrames = Array(repeating: nil, count: windows.count)
        stable = Array(repeating: 0, count: windows.count)
    }
}

/// What one monitor shows now (§16.22 동작 1) — the one judgement behind single placements, batch heads under
/// `refuse` (§17.8) and the wildcard's empty monitor (§16.12).
enum MonitorScreen {
    /// No full-bounds window, or only windowed ones (AX reads `AXFullScreen = false`) or the moving window itself;
    /// `windowed` = the first such window, for the trace.
    case clear(windowed: WindowSnapshot?)
    /// Another window's full-screen app (AX reads `AXFullScreen = true`).
    case fullScreen(WindowPort, WindowSnapshot)
    /// A full-bounds window AX cannot reach or whose `AXFullScreen` cannot be read.
    case ambiguous(WindowSnapshot)

    var isClear: Bool { if case .clear = self { return true }; return false }
    var isFullScreen: Bool { if case .fullScreen = self { return true }; return false }
}

/// What the placement does after the target monitor was judged.
enum TargetJudgement {
    case proceed
    case exit(TargetExit)
    case stop(PlacementOutcome)
}

extension PlacementService {
    /// A layer-0 window covering a monitor's whole bounds within this many points is a full-screen candidate.
    static let fullBoundsTolerance = 1.0

    static func coversDisplay(_ f: Rect, _ d: Rect) -> Bool {
        let t = fullBoundsTolerance
        return f.x <= d.x + t && f.y <= d.y + t && f.maxX >= d.maxX - t && f.maxY >= d.maxY - t
    }

    /// Windows of the on-screen list (the active Spaces only) that cover `display`'s whole bounds, front to back,
    /// except the window being moved (pid + frame within the pin tolerance).
    static func fullBoundsWindows(on display: DisplayInfo, windows: [WindowSnapshot], excludingPid: Int32?,
                                  excludingFrame: Rect?) -> [WindowSnapshot] {
        windows.filter { w in
            guard coversDisplay(w.frame, display.frame) else { return false }
            if let p = excludingPid, let f = excludingFrame, w.pid == p, PinStore.near(w.frame, f) { return false }
            return true
        }
    }

    /// §16.22 동작 1 for `display` from the on-screen list `windows`: full-bounds candidates (except the moving window,
    /// by pid + frame, or `moving` itself) resolved through AX (`window(for:)` = pid + frame) — `AXFullScreen` true
    /// wins over every other candidate, then unsure (unreachable or unreadable), then windowed (false).
    func judgeScreen(_ display: DisplayInfo, windows: [WindowSnapshot], excludingPid: Int32?, excludingFrame: Rect?,
                     moving: WindowPort? = nil) -> MonitorScreen {
        var unsure: WindowSnapshot?, windowed: WindowSnapshot?
        for c in Self.fullBoundsWindows(on: display, windows: windows, excludingPid: excludingPid,
                                        excludingFrame: excludingFrame) {
            guard let port = accessibility.window(for: c) else { unsure = unsure ?? c; continue }
            if let moving, port.isSameWindow(as: moving) { windowed = windowed ?? c; continue }
            switch port.fullScreenAttribute {
            case true?: return .fullScreen(port, c)
            case false?: windowed = windowed ?? c
            case nil: unsure = unsure ?? c
            }
        }
        if let unsure { return .ambiguous(unsure) }
        return .clear(windowed: windowed)
    }

    /// Each monitor (1-based, `displays` order) that is not clear, judged from `windows`; AX is asked only for
    /// full-bounds candidates.
    func unclearMonitors(displays: [DisplayInfo], windows: [WindowSnapshot], excludingPid: Int32?,
                         excludingFrame: Rect?) -> [Int: MonitorScreen] {
        var result: [Int: MonitorScreen] = [:]
        for (i, d) in displays.enumerated() {
            let screen = judgeScreen(d, windows: windows, excludingPid: excludingPid, excludingFrame: excludingFrame)
            if !screen.isClear { result[i + 1] = screen }
        }
        return result
    }

    /// §17.8 under `refuse`: the monitors a batch head (`pid`, `frame`) is refused for now — another window's
    /// full-screen app, as a single placement judges it (unsure is left to the placement: no move, ZE307).
    public func fullScreenMonitorIndices(pid: Int32?, frame: Rect?, displays: [DisplayInfo]) -> Set<Int> {
        Set(unclearMonitors(displays: displays, windows: accessibility.visibleWindows(), excludingPid: pid,
                            excludingFrame: frame).filter { $0.value.isFullScreen }.keys)
    }

    /// §16.22 동작 1 + the mode: the target monitor of `address` judged from the on-screen list and AX.
    /// - A full-bounds window whose AX window reads `AXFullScreen = true` → the monitor shows a full-screen app:
    ///   `exit` asks it to leave (once: a wait already waiting for it asked) and the placement waits; `refuse` beeps,
    ///   bounces the window and moves nothing.
    /// - A full-bounds window AX cannot reach, or whose `AXFullScreen` cannot be read → unsure: no move, beep, ZE307.
    /// - None, or every one reads `AXFullScreen = false` (on the visible desktop Space: nothing goes behind it), or the
    ///   moving window itself (§16.15 path) → the placement goes on.
    func judgeTargetMonitor(_ address: ZoneAddress, window: WindowPort, current: Rect, displays: [DisplayInfo],
                            currentIndex: Int?, traceID: Int?) -> TargetJudgement {
        // an address that does not resolve fails (and beeps) on the placement path
        guard let monitor = try? PlacementPlanner.target(for: address, displays: displays, currentIndex: currentIndex,
                                                          configuration: configuration).monitorIndex else { return .proceed }
        let display = displays[monitor - 1]
        func log(_ pid: Int32, _ result: String, error: Bool = false) {
            traceTarget(traceID, window: window, monitor: monitor, display: display, pid: pid, result: result, error: error)
        }
        switch judgeScreen(display, windows: accessibility.visibleWindows(), excludingPid: window.pid,
                           excludingFrame: current, moving: window) {
        case .clear(let windowed):
            if let windowed { log(windowed.pid, "none") }
            return .proceed
        case .ambiguous(let snapshot):
            feedback.beep()
            log(snapshot.pid, "ambiguous", error: true)
            if let traceID { traceEnd(traceID, window: window, event: "failed", frame: current) }
            return .stop(.failed("cannot tell whether monitor \(monitor) is showing a full-screen app; not moved"))
        case .fullScreen(let port, let snapshot):
            if configuration.targetFullScreen == .refuse {
                feedback.beep()
                if !window.isFullScreen { bounce(window, from: current, toward: display) }
                log(snapshot.pid, "refused")
                if let traceID { traceEnd(traceID, window: window, event: "refused", frame: current) }
                return .stop(.refusedTargetFullScreen(monitor: monitor))
            }
            let asked = waits.contains { $0.active && $0.target?.window.isSameWindow(as: port) == true }
            if !asked { port.exitFullScreen() }
            return .exit(TargetExit(window: port, display: display, monitor: monitor, pid: snapshot.pid))
        }
    }

    /// §16.22 해석 B in a batch (§17.8): the machine refused the head for monitor `monitor`; it bounces toward it.
    public func bounceRefused(_ window: WindowPort, towardMonitor monitor: Int) {
        let displays = orderedDisplays()
        guard displays.indices.contains(monitor - 1), let frame = window.frame, !window.isFullScreen else { return }
        bounce(window, from: frame, toward: displays[monitor - 1])
    }

    private func bounce(_ window: WindowPort, from home: Rect, toward display: DisplayInfo) {
        guard let pushed = RefusalBounce.pushed(home, toward: display.frame.midX, display.frame.midY) else { return }
        mover.bounce(window, from: home, to: pushed)
    }

    /// The `target-fullscreen` trace line: monitor number, display id, the full-screen app's pid, the result
    /// (`exited` · `timeout` · `ambiguous` · `none` · `refused`), and the error code when it is one; never a title.
    private func traceTarget(_ id: Int?, window: WindowPort, monitor: Int, display: DisplayInfo, pid: Int32,
                             result: String, error: Bool = false) {
        if error {  // §21.1 ZE307 in the app log whether or not the trace is on
            log?.error(.ze307, logFields(window.pid, placement: id)
                + [("monitor", String(monitor)), ("result", result), ("fullscreen_app", appName(pid))])
        }
        guard let id else { return }
        trace.record(pid: window.pid, placement: id, event: "target-fullscreen", frame: display.frame,
                     detail: "monitor=\(monitor) display=\(display.id) app-pid=\(pid) result=\(result)"
                         + (error ? " code=\(ErrorCode.targetFullScreen)" : ""))
    }

    // MARK: - waits (§16.15 + §16.22 동작 3–4)

    func startWait(_ w: FullScreenWait) {
        waits.append(w)
        schedulePoll(w)
    }

    /// Order rule (b): a newer command for `window` — a placement, or a key session taking it as its target — ends
    /// its older waits first, so they never move it later.
    public func endWaits(for window: WindowPort) {
        for w in waits where w.active && w.window.isSameWindow(as: window) { finish(w, event: "superseded", frame: nil) }
    }

    func endAllWaits() {
        for w in waits where w.active { finish(w, event: "stopped", frame: nil) }
    }

    private func finish(_ w: FullScreenWait, event: String?, frame: Rect?) {
        w.active = false
        waits.removeAll { $0 === w }
        if let event, let id = w.traceID { traceEnd(id, window: w.window, event: event, frame: frame) }
    }

    private func schedulePoll(_ w: FullScreenWait) {
        schedule(w.polls == 0 ? Self.fullScreenFirstCheck : Self.fullScreenPoll) { [weak self] in
            guard let self, w.active else { return }
            self.poll(w)
        }
    }

    /// One check: the window's own exit ends after equal windowed frames three times in a row (§16.15); the target
    /// monitor's after three windowed reads in a row — its full-screen window not full screen AND no full-bounds
    /// window left on that monitor's on-screen list. Both done → placed (+ raised and focused after a target exit);
    /// the poll limit (about 3 s) → no move, beep (ZE307 for the target).
    private func poll(_ w: FullScreenWait) {
        let frame = w.window.frame
        let fullScreen = w.window.isFullScreen
        var ownDone = true
        if w.ownExit {
            let settled = !fullScreen && frame != nil && frame == w.lastFrame
            w.stable = settled ? w.stable + 1 : 0
            ownDone = w.stable + 1 >= Self.fullScreenStableReads
        }
        var targetDone = true, targetText = ""
        if let t = w.target {
            let left = !t.window.isFullScreen
                && Self.fullBoundsWindows(on: t.display, windows: accessibility.visibleWindows(),
                                          excludingPid: w.window.pid, excludingFrame: frame).isEmpty
            w.targetReads = left ? w.targetReads + 1 : 0
            targetDone = w.targetReads >= Self.fullScreenStableReads
            targetText = " target-fullscreen=\(left ? "no" : "yes")"
        }
        if let id = w.traceID {
            trace.record(pid: w.window.pid, placement: id, event: "fullscreen-poll", frame: frame,
                         detail: "n=\(w.polls + 1) fullscreen=\(fullScreen ? "yes" : "no")" + targetText)
        }
        w.lastFrame = frame
        w.polls += 1
        if ownDone && targetDone, let frame {
            finish(w, event: nil, frame: nil)
            if let t = w.target {
                traceTarget(w.traceID, window: w.window, monitor: t.monitor, display: t.display, pid: t.pid, result: "exited")
            }
            mover.settleAll()
            let outcome = place(w.address, window: w.window, current: frame, currentIndex: w.currentIndex,
                                visualFrom: nil, traceID: w.traceID)
            // the popped-out app came back in front on that monitor's desktop: the placed window goes over it
            if w.target != nil {
                switch outcome {
                case .placed(let r), .movedOnly(let r): activate(w.window, at: r)
                default: break
                }
            }
        } else if w.polls >= Self.fullScreenMaxPolls || (ownDone && targetDone) {
            // the limit, or the window went away while waiting
            feedback.beep()  // still full screen (or never settled): leave it where it is
            if w.ownExit && !ownDone {  // §21.1 ZE303 (§16.15): the window's own full-screen exit never settled
                log?.error(.ze303, logFields(w.window.pid, placement: w.traceID) + [("polls", String(w.polls))])
            }
            if let t = w.target, !targetDone {
                traceTarget(w.traceID, window: w.window, monitor: t.monitor, display: t.display, pid: t.pid,
                            result: "timeout", error: true)
            }
            finish(w, event: "gave-up", frame: frame)
        } else {
            schedulePoll(w)
        }
    }
}
