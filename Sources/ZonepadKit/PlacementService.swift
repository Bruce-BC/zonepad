import Foundation
import ZonepadCore

public enum PlacementOutcome: Equatable {
    /// `exitingFullScreen`: the window was asked to leave native full screen; it is placed once that ends (ZP-45).
    case placed(Rect), movedOnly(Rect), exitingFullScreen, noWindow, failed(String)
    /// §16.22 ZP-59: monitor `monitor` (1-based) shows a full-screen app: it was asked to leave full screen and the
    /// window is placed (raised + focused) once it has left — `target_fullscreen = "exit"`.
    case exitingTargetFullScreen(monitor: Int)
    /// §16.22: `target_fullscreen = "refuse"` and monitor `monitor` shows a full-screen app: nothing moved.
    case refusedTargetFullScreen(monitor: Int)
}

public final class PlacementService {
    public let accessibility: AccessibilityPort
    public let displays: DisplayPort
    public let feedback: FeedbackPort
    public var mover: WindowMover
    public var configuration: ZonepadConfiguration
    /// Main thread. True while a key session runs (set by `SessionController`): the shared plate belongs to its
    /// preview, so other moves (CLI `place`) land at once instead of taking the plate over for a ghost travel.
    public var plateReservedBySession = false
    private let immediate = ImmediateMover()
    /// §16.9: preset of the latest placement per display; every successful `place` records into it.
    public let recent = RecentPresets()
    /// §16.6: frames of windows zonepad placed, while they stay there.
    public let pins = PinStore()
    /// §23 ZP-80–83: window modes (normal · magnet · locked), the locks and the mouse drags.
    public private(set) lazy var modes = WindowModeService(service: self)
    /// Runs `work` after `delay` seconds on the main thread; tests replace it with a manual scheduler.
    public var schedule: (Double, @escaping () -> Void) -> Void = { delay, work in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
    /// ZP-45 full-screen exit: wait before the first check (the Space transition), poll interval, poll limit,
    /// and how many equal frames in a row count as settled.
    static let fullScreenFirstCheck = 0.35, fullScreenPoll = 0.1, fullScreenMaxPolls = 30, fullScreenStableReads = 3
    /// §32 ZP-110 (Advanced): `[hotswap] fullscreen_timeout_ms` as a poll count — the first check at 0.35 s, then one
    /// every 0.1 s (default 3250 ms = 30 checks, as before).
    static func hotswapMaxPolls(timeoutMs: Int) -> Int {
        max(1, Int(((Double(timeoutMs) / 1000 - fullScreenFirstCheck) / fullScreenPoll).rounded()) + 1)
    }
    /// §16.15 / §16.22: placements waiting for a full-screen exit (the window's own, the target monitor's, or both).
    var waits: [FullScreenWait] = []
    /// §16.19 ZP-48 step 0: `[debug] placement_trace` sink.
    public var trace = PlacementTrace()
    /// §21.2 ZP-71: the app log (ZE1xx / ZE3xx lines); nil = not logged (tests that do not look at it).
    public var log: AppLog?
    /// The app name a log line carries (never a window title).
    public var appName: (Int32) -> String = PlacementTrace.runningAppName
    /// §25.5 step 5 (ZP-94): the running tools that move windows too (K3), named in a ZE306 line; [] = none known.
    public var foreignWindowTools: () -> [String] = { [] }
    /// §25.5 ZE306 (review M7): a frame change while a mouse button is down is the user's drag, not another tool's.
    public var mouseButtonDown: () -> Bool = WindowModeService.systemMouseButtonDown
    /// The frames zonepad asked of a window lately (newest last): one that comes back late is an echo (fix round 2
    /// N1: kept per window, for `echoWindow` s only).
    private var requested: [(window: WindowPort, frame: Rect, at: Double)] = []
    /// §25.4: apps whose placements leave the recent splits alone (the qc-windows helpers while they run).
    public var unrecordedPIDs: Set<Int32> = []
    /// Seconds a request stays an echo candidate (past the last verify read, 0.8 s).
    static let echoWindow = 1.0
    /// Seconds on a steady clock (tests: the manual scheduler's time).
    public var now: () -> Double = { ProcessInfo.processInfo.systemUptime }
    private var traceSerial = 0
    /// Traced placements from their start until their landing ends (or until they give up), by serial.
    private var tracedInFlight: [Int: WindowPort] = [:]
    /// §16.21 ZP-58 fix 3 (absorbs §16.19 fix 2): the final frame is read again 0.15 / 0.4 / 0.8 s after it was
    /// applied and re-applied when an edge is more than `verifyTolerance` px off, at most `maxCorrections` times.
    /// A correction at the last of those reads gets one more read `verifyExtraRead` s later (and so on).
    static let verifyReads: [Double] = [0.15, 0.4, 0.8]
    static let verifyExtraRead = 0.4
    static let verifyTolerance = 2.0
    static let maxCorrections = 3
    /// Placements whose final frame is on its way (moving, or applied and not yet verified), oldest first.
    private var landings: [Landing] = []
    /// §17.8 (2026-12-03): true while `placeTogether` places its windows — each placement ends only its own window's
    /// earlier work (DIRECTIVES §7 ②) instead of every animation, so the group's moves start together.
    private var grouping = false
    /// §30.10 ①: the hotswap waiting for its full-screen windows to leave full screen.
    private var hotswapWait: HotswapWait?
    /// §30.11 R2: the AX windows of the chord's two monitors, found while the keys are held (by window id).
    private var hotswapPrepared: (a: Int, b: Int, ports: [Int: WindowPort])?
    private var hotswapPrepareToken = 0
    /// §17.8: the group's windows (their frames before and after the move) do not count as pinned windows while the
    /// group is placed — a batch never swaps with nor is blocked by its own windows.
    private var groupExcluded: [PinStore.Pin] = []
    /// §16.21 fix 1: apps whose `AXEnhancedUserInterface` zonepad turned off, and how many landings still need it off
    /// (windows of one app placed together, e.g. a §17.8 batch, share one bypass).
    private var enhancedUIBypass: [Int32: (count: Int, window: WindowPort)] = [:]
    /// §16.23: bypasses of landings a swap stopped, waiting for the same window's next landing (or a release).
    private var carriedBypass: [WindowPort] = []

    public init(accessibility: AccessibilityPort, displays: DisplayPort, feedback: FeedbackPort,
                mover: WindowMover, configuration: ZonepadConfiguration) {
        self.accessibility = accessibility; self.displays = displays; self.feedback = feedback
        self.mover = mover; self.configuration = configuration
    }

    public func favorites() -> [ZoneAddress] {
        FavoritesProvider.list(configuration: configuration, displayCount: displays.displays().count)
    }

    /// Pinned frames for the zone screen (spec §16.6), `[]` when pinning is off. Adopts or drops records only
    /// once their move has landed.
    public func pinnedFrames(excludingPid: Int32?, excludingFrame: Rect?) -> [Rect] {
        pins(excludingPid: excludingPid, excludingFrame: excludingFrame).map(\.frame)
    }

    /// Records that are still live; never changes the store.
    public func livePinCount() -> Int {
        guard accessibility.isTrusted() else { return pins.count }
        let moving = mover.isMoving
        return pins.liveCount(windows: accessibility.visibleWindows(), isMoving: moving)
    }

    public func orderedDisplays() -> [DisplayInfo] {
        MonitorOrdering.ordered(displays.displays(), order: configuration.monitorOrder)
    }

    /// §16.12: the monitor the wildcard tab picks for the window that would move (`pid`, `frame`, on monitor
    /// `currentIndex` of `displays`), from the visible windows and the pinned zones; nil when every monitor is occupied.
    /// Reads the window list once (AX side).
    /// §17.8: `excluding` = the other windows of a multi-mapping batch (matched by window id), left out together
    /// with any pin at their current frame.
    public func emptyMonitorIndex(pid: Int32?, frame: Rect?, displays: [DisplayInfo], currentIndex: Int?,
                                  excluding: [WindowSnapshot] = []) -> Int? {
        var i = occupancyInputs(pid: pid, frame: frame)
        // §16.22: a monitor showing a full-screen app (or unsure) is never empty, even when that window is left out
        // below; judged like a placement onto it
        let fullScreen = Set(unclearMonitors(displays: displays, windows: i.windows, excludingPid: pid,
                                             excludingFrame: frame).keys)
        if !excluding.isEmpty {
            let ids = Set(excluding.map(\.id))
            let frames = i.windows.filter { ids.contains($0.id) }.map(\.frame)  // current frames, not the listed ones
            i.windows.removeAll { ids.contains($0.id) }
            i.pinned.removeAll { p in frames.contains { PinStore.near($0, p) } }
        }
        return MonitorOccupancy.emptyMonitor(displays: displays, windows: i.windows, pinned: i.pinned, target: i.target,
                                             currentIndex: currentIndex, unavailable: fullScreen)
    }

    /// Every empty monitor (1-based) for `target`, for `zonepad list monitors`.
    func emptyMonitorIndices(target: WindowPort?) -> Set<Int> {
        let i = occupancyInputs(pid: target?.pid, frame: target?.frame)
        let displays = orderedDisplays()
        let fullScreen = Set(unclearMonitors(displays: displays, windows: i.windows, excludingPid: target?.pid,
                                             excludingFrame: target?.frame).keys)
        return Set(MonitorOccupancy.emptyMonitors(displays: displays, windows: i.windows, pinned: i.pinned,
                                                  target: i.target, unavailable: fullScreen))
    }

    private func occupancyInputs(pid: Int32?, frame: Rect?) -> (windows: [WindowSnapshot], pinned: [Rect], target: WindowSnapshot?) {
        let t = pid.flatMap { p in frame.map { WindowSnapshot(id: -1, pid: p, app: "", title: "", frame: $0) } }
        let moving = mover.isMoving  // before the list, as in `pinnedFrames`
        let windows = accessibility.visibleWindows()
        let pinned = pins.isEnabled(configuration)
            ? pins.pinnedFrames(windows: windows, excludingPid: t?.pid, excludingFrame: t?.frame, isMoving: moving) : []
        return (windows, pinned, t)
    }

    public func currentMonitorIndex(of window: WindowPort) -> Int? {
        guard let f = window.frame else { return nil }
        return MonitorOrdering.index(containing: (f.midX, f.midY), in: orderedDisplays())
    }

    /// `visualFrom`: where the move starts on screen when that is not the window (the preview plate).
    /// §16.22 ZP-59: the target monitor is judged first — a monitor showing another window's full-screen app is
    /// popped out of full screen (`exit`) or refused (`refuse`); a window is never sent behind a full-screen app.
    public func place(_ address: ZoneAddress, window: WindowPort?, visualFrom: Rect? = nil) -> PlacementOutcome {
        settleBefore(window)  // a window still animating has a stale frame (CLI place, incl. --app)
        guard let window, let current = window.frame else { feedback.beep(); return .noWindow }
        endWaits(for: window)  // a newer command for this window: an older full-screen wait never moves it later
        let ordered = orderedDisplays()
        let currentIndex = MonitorOrdering.index(containing: (current.midX, current.midY), in: ordered)
        let traceID = traceStart(address, window: window, current: current, displays: ordered, currentIndex: currentIndex)
        var targetExit: TargetExit?
        switch judgeTargetMonitor(address, window: window, current: current, displays: ordered,
                                  currentIndex: currentIndex, traceID: traceID) {
        case .proceed: break
        case .exit(let t): targetExit = t
        case .stop(let outcome): return outcome
        }
        // ZP-45: a full-screen window leaves full screen first; `0` (current monitor) stays the monitor it was on
        let ownExit = window.isFullScreen
        if ownExit { window.exitFullScreen() }
        guard ownExit || targetExit != nil else {
            return place(address, window: window, current: current, currentIndex: currentIndex, visualFrom: visualFrom,
                         traceID: traceID)
        }
        startWait(FullScreenWait(address: address, window: window, currentIndex: currentIndex, traceID: traceID,
                                 ownExit: ownExit, target: targetExit))
        return targetExit.map { .exitingTargetFullScreen(monitor: $0.monitor) } ?? .exitingFullScreen
    }

    func place(_ address: ZoneAddress, window: WindowPort, current: Rect, currentIndex: Int?,
               visualFrom: Rect?, traceID: Int? = nil) -> PlacementOutcome {
        let ordered = orderedDisplays()
        let target: Rect, monitorIndex: Int
        do {
            (monitorIndex, target) = try PlacementPlanner.target(
                for: address, displays: ordered, currentIndex: currentIndex, configuration: configuration)
        } catch {
            feedback.beep()
            if let traceID { traceEnd(traceID, window: window, event: "failed", frame: current) }
            return .failed(Self.message(for: error))
        }
        let (final, resizable) = send(window, to: target, current: current, sameMonitor: currentIndex == monitorIndex,
                                      visualFrom: visualFrom, traceID: traceID)
        if !unrecordedPIDs.contains(window.pid) { recent.record(preset: address.preset, displayID: ordered[monitorIndex - 1].id) }
        return resizable ? .placed(target) : .movedOnly(final)
    }

    /// The move of one window to a planned `target` frame, shared by a placement and a hotswap (§30): the landing
    /// (ZP-58 verify, §23.3 lock moving with the window), the mover, and the pin record. A window that cannot be
    /// resized keeps its size (position only). Returns the final frame asked for.
    private func send(_ window: WindowPort, to target: Rect, current: Rect, sameMonitor: Bool, visualFrom: Rect?,
                      traceID: Int?, reenterFullScreen: Bool = false, order: FrameOrder? = nil,
                      group: HotswapGroup? = nil) -> (final: Rect, resizable: Bool) {
        let resizable = window.isResizable
        let activeMover: WindowMover = plateReservedBySession ? immediate : mover
        let final = resizable ? target : Rect(x: target.x, y: target.y, width: current.width, height: current.height)
        // §16.21 fix 2 (C3): to another monitor (or from none) the position goes first
        let landing = Landing(window: window, final: final, resizable: resizable,
                              order: order ?? (sameMonitor ? .sizeFirst : .positionFirst),
                              traceID: traceID, mover: activeMover)
        landing.group = group
        group?.open += 1
        if takeCarried(window) { landing.bypass = true }  // §16.23: a swap stopped this window's landing first
        landing.reenterFullScreen = reenterFullScreen
        landing.lockedFrom = modes.lockFrame(of: window, near: current)  // §23.3: its lock moves with it
        landing.from = current
        // An earlier landing of this window stops now, before the mover starts: a `live` move writes in-between
        // frames that its verify reads would take for drift and pull back to its old target. Its enhanced-UI
        // bypass passes to this placement, so enhanced UI never comes back on in between.
        for old in landings where old.window.isSameWindow(as: window) {
            if old.bypass, !landing.bypass { old.bypass = false; landing.bypass = true }
            if landing.lockedFrom == nil { landing.lockedFrom = old.lockedFrom }
            end(old, event: "superseded", frame: nil, updatePin: false)
        }
        landings.append(landing)
        // every mover ends with `applyFinal` (ghost / live at the animation's end): it lands through `land`
        activeMover.move(LandingWindow(window) { [weak self] in self?.land(landing) }, to: target, from: current,
                         visualFrom: visualFrom)
        // Pin the frame the window actually reached only when it is final: the mover is idle and the window is
        // where it was sent (within the pin tolerance). Otherwise (an animation in flight, or an app still
        // resizing / clamping to its minimum size) store the planned frame unsettled and let `PinStore` adopt
        // the real one at the first liveness check after the move has landed. The verify loop replaces the
        // record with the frame it ends on (§16.19 fix 4).
        if !activeMover.isMoving, let reached = window.frame, PinStore.near(reached, final) {
            pins.record(pid: window.pid, frame: reached, settled: true)
            landing.pinned = reached
        } else {
            pins.record(pid: window.pid, frame: final, settled: false)
            landing.pinned = final
        }
        return (final, resizable)
    }

    // MARK: - monitor hotswap (§30 ZP-108)

    /// §30: the windows of monitors `a` and `b` (1-based, the monitor order) swap monitors, all at once (one mover
    /// group, §30.4). A window on a zone goes to the same zone of the other monitor, any other keeps its size and its
    /// place in proportion (§30.3, §30.10 ②). Beeps and moves nothing (false) when a monitor is missing or the same,
    /// when either shows a full-bounds window AX cannot judge (§30.2), or when neither has a window. Focus stays.
    /// §30.10 ①: full-screen windows of either monitor (`AXFullScreen` = true, also one that leaves the menu bar
    /// visible) are asked to leave full screen first; once all have settled windowed, the windows are read again and
    /// swapped, and each of them goes full screen again on the other monitor. Returns true while that wait runs.
    @discardableResult
    public func hotswap(_ a: Int, _ b: Int) -> Bool {
        let released = now()
        let prepared = takePrepared(a, b)
        endHotswapWait()  // a newer hotswap replaces one still waiting
        mover.settleAll()  // every frame is read after the animations ended (§7 ②)
        let ordered = orderedDisplays()
        guard a != b, ordered.indices.contains(a - 1), ordered.indices.contains(b - 1) else { feedback.beep(); return false }
        let windows = accessibility.visibleWindows()
        let unclear = unclearMonitors(displays: ordered, windows: windows, excludingPid: nil, excludingFrame: nil)
        let unsure = [a, b].contains { if case .ambiguous? = unclear[$0] { return true } else { return false } }
        guard !unsure else { feedback.beep(); return false }
        var found = prepared  // §30.11 R2: each window is looked up once in this hotswap
        let lookup: (WindowSnapshot) -> WindowPort? = { [accessibility] s in
            if let port = found[s.id] { return port }
            let port = accessibility.window(for: s)
            found[s.id] = port
            return port
        }
        let full = fullScreenWindows(on: [a, b], windows: windows, displays: ordered, lookup: lookup)
        guard full.isEmpty else {
            for w in full {
                endWaits(for: w)
                traceWait(w, event: "hotswap-fullscreen-exit", detail: "monitors=\(a)<>\(b)")
                w.exitFullScreen()
            }
            let wait = HotswapWait(a: a, b: b, windows: full)
            wait.released = released
            wait.listed = Set(windows.map(\.id))
            hotswapWait = wait
            scheduleHotswapPoll(wait)
            return true
        }
        return swapMonitors(a, b, displays: ordered, windows: windows, reenter: [], released: released, lookup: lookup)
    }

    /// §30.11 R2: the chord is held on monitors `a` and `b` — their windows' AX windows are found now, in the next
    /// main-thread turn (after the overlay is drawn), so letting go only lists the windows (cheap) and matches them
    /// by id; a window found here that is gone by then is left out, one that appeared since is found then.
    public func prepareHotswap(_ a: Int, _ b: Int) {
        hotswapPrepareToken += 1
        let token = hotswapPrepareToken
        hotswapPrepared = nil
        schedule(0) { [weak self] in
            guard let self, self.hotswapPrepareToken == token else { return }
            let ordered = self.orderedDisplays()
            var ports: [Int: WindowPort] = [:]
            for w in self.accessibility.visibleWindows() {
                guard let i = MonitorOrdering.index(containing: (w.frame.midX, w.frame.midY), in: ordered),
                      i == a || i == b, let port = self.accessibility.window(for: w) else { continue }
                ports[w.id] = port
            }
            self.hotswapPrepared = (a, b, ports)
        }
    }

    /// The windows `prepareHotswap` found for this pair (either order), once; [] when none (or another pair).
    private func takePrepared(_ a: Int, _ b: Int) -> [Int: WindowPort] {
        defer { hotswapPrepared = nil; hotswapPrepareToken += 1 }
        guard let p = hotswapPrepared, Set([p.a, p.b]) == Set([a, b]) else { return [:] }
        return p.ports
    }

    /// The move itself: plan from `windows` (read once, §7 ①), then every window in one mover group landing together
    /// (§30.11 R3); windows in `reenter` go full screen again when they land.
    private func swapMonitors(_ a: Int, _ b: Int, displays ordered: [DisplayInfo], windows: [WindowSnapshot],
                              reenter: [WindowPort], released: Double,
                              lookup: ((WindowSnapshot) -> WindowPort?)? = nil) -> Bool {
        let moves = MonitorHotswap.plan(windows: windows, displays: ordered, a, b, presets: configuration.presets,
                                        gap: configuration.gap, tolerance: PinStore.tolerance)
        let find = lookup ?? { [accessibility] in accessibility.window(for: $0) }
        let ports = moves.compactMap { move in find(move.window).map { (move, $0) } }
        guard !ports.isEmpty else { feedback.beep(); return false }
        let group = HotswapGroup(a: a, b: b, released: released, windows: ports.count, waited: !reenter.isEmpty)
        grouping = true
        mover.beginGroup(landingTogether: true)
        for (move, window) in ports {
            endWaits(for: window)  // an older full-screen wait never moves it later
            let current = window.frame ?? move.window.frame
            let order = Self.hotswapOrder(from: current, to: move.frame, resizable: window.isResizable)
            let id = traceHotswap(window, current: current, target: move.frame, a: a, b: b)
            send(window, to: move.frame, current: current, sameMonitor: false, visualFrom: nil, traceID: id,
                 reenterFullScreen: reenter.contains { $0.isSameWindow(as: window) }, order: order, group: group)
        }
        grouping = false
        group.started = now()
        mover.endGroup()
        return true
    }

    /// §30.11 R5: a window keeping its size (within the verify tolerance) gets one position request; one that
    /// shrinks on both sides is sized first (its in-between frame never spills off the monitor it leaves), any
    /// other goes position first (§16.21 fix 2).
    static func hotswapOrder(from current: Rect, to target: Rect, resizable: Bool) -> FrameOrder {
        let t = verifyTolerance
        if !resizable || (abs(current.width - target.width) <= t && abs(current.height - target.height) <= t) {
            return .positionOnly
        }
        return target.width <= current.width + t && target.height <= current.height + t ? .sizeFirst : .positionFirst
    }

    /// §30.11 R1: a hotswap's moves, for its `hotswap-group` trace line once every landing of it has ended.
    final class HotswapGroup {
        let a: Int, b: Int
        let released: Double
        let windows: Int
        /// It waited for full-screen windows to leave full screen first (§30.10 ①).
        let waited: Bool
        /// When the plates set off (`endGroup`).
        var started: Double?
        var firstLand: Double?
        var lastLand: Double?
        var corrections = 0
        var open = 0
        /// §30.10 ① fix: windows to go full screen again once the last landing ended.
        var reenter: [(window: WindowPort, traceID: Int?, event: String)] = []
        init(a: Int, b: Int, released: Double, windows: Int, waited: Bool) {
            self.a = a; self.b = b; self.released = released; self.windows = windows; self.waited = waited
        }
    }

    /// §30.11 R1: one placement trace per hotswapped window (`start` with `hotswap=a<>b`); nil when the trace is off.
    private func traceHotswap(_ window: WindowPort, current: Rect, target: Rect, a: Int, b: Int) -> Int? {
        guard configuration.placementTrace else { return nil }
        traceSerial += 1
        let id = traceSerial
        tracedInFlight[id] = window
        trace.record(pid: window.pid, placement: id, event: "start", frame: current,
                     detail: "hotswap=\(a)<>\(b) targetFrame=\(PlacementTrace.text(target)) "
                         + "fullscreen=\(window.isFullScreen ? "yes" : "no") resizable=\(Self.yesNo(window.isResizable))")
        return id
    }

    /// §30.11 R1: `hotswap-group` — ms from letting go to the plates setting off, ms from the first window set to the
    /// last one done, the verify corrections after that, and the window count (the trace's own `pid`).
    private func traceHotswapGroup(_ g: HotswapGroup) {
        guard configuration.placementTrace else { return }
        let ms = Self.ms
        trace.record(pid: ProcessInfo.processInfo.processIdentifier, placement: nil, event: "hotswap-group", frame: nil,
                     detail: "monitors=\(g.a)<>\(g.b) windows=\(g.windows) start_ms=\(ms(g.released, g.started)) "
                         + "land_span_ms=\(ms(g.firstLand, g.lastLand)) corrections=\(g.corrections) "
                         + "fullscreen_wait=\(g.waited ? "yes" : "no")")
    }

    /// §30.10 ① fix: checks (0.35 s + 0.1 s each, about 1.2 s) after which a wait with no Space change seen goes on.
    static let hotswapNoSpaceChangePolls = 10

    static func ms(_ from: Double?, _ to: Double?) -> String {
        guard let from, let to else { return "-" }
        return String(Int(((to - from) * 1000).rounded()))
    }

    private func reenterFullScreen(_ window: WindowPort, traceID: Int?, after event: String) {
        if let id = traceID {
            trace.record(pid: window.pid, placement: id, event: "reenter-fullscreen", frame: window.frame,
                         detail: "after=\(event) open_landings=\(landings.count)")
        }
        window.enterFullScreen()
    }

    /// §30.11 R1: how the windows that left full screen were found for the swap (`added` = not in the window list).
    private func traceWaitWindows(_ w: HotswapWait, listed: Int, added: Int, revealed: Int) {
        for window in w.windows {
            traceWait(window, event: "hotswap-fullscreen-plan",
                      detail: "listed=\(listed) added_from_ax=\(added) left_out_revealed=\(revealed)")
        }
    }

    /// §30.11 R1: a line of the full-screen wait of a hotswap (§30.10 ①), not part of a placement.
    private func traceWait(_ window: WindowPort, event: String, detail: String) {
        guard configuration.placementTrace else { return }
        trace.record(pid: window.pid, placement: nil, event: event, frame: window.frame, detail: detail)
    }

    /// §30.10 ①: the windows on monitors `monitors` (by frame centre) whose `AXFullScreen` reads true.
    private func fullScreenWindows(on monitors: [Int], windows: [WindowSnapshot], displays: [DisplayInfo],
                                   lookup: (WindowSnapshot) -> WindowPort?) -> [WindowPort] {
        var found: [WindowPort] = []
        for w in windows {
            guard let i = MonitorOrdering.index(containing: (w.frame.midX, w.frame.midY), in: displays),
                  monitors.contains(i), let port = lookup(w), port.fullScreenAttribute == true,
                  !found.contains(where: { $0.isSameWindow(as: port) }) else { continue }
            found.append(port)
        }
        return found
    }

    /// Stops a hotswap still waiting for full screen to end (a newer hotswap, quitting): nothing moves later.
    func endHotswapWait() {
        hotswapWait?.active = false
        hotswapWait = nil
    }

    private func scheduleHotswapPoll(_ w: HotswapWait) {
        schedule(w.polls == 0 ? Self.fullScreenFirstCheck : Self.fullScreenPoll) { [weak self] in
            guard let self, w.active else { return }
            self.pollHotswap(w)
        }
    }

    /// One check (§16.15's judgement per window): each window windowed with the same frame three reads in a row →
    /// read the screen again and swap; the poll limit (about 3 s) → beep, nothing moves.
    private func pollHotswap(_ w: HotswapWait) {
        for (i, window) in w.windows.enumerated() {
            let frame = window.frame
            let settled = !window.isFullScreen && frame != nil && frame == w.lastFrames[i]
            w.stable[i] = settled ? w.stable[i] + 1 : 0
            w.lastFrames[i] = frame
        }
        w.polls += 1
        // §30.10 ① fix (2026-12-04, intermittent): leaving full screen is a Space transition on that monitor — the
        // frames must be steady after that Space change (`spaceDidChange` restarts the count); with no Space change
        // seen (no notification), after `hotswapNoSpaceChangePolls` checks
        let spaceSeen = w.spaceChanges > 0 || w.polls >= Self.hotswapNoSpaceChangePolls
        if spaceSeen, w.stable.allSatisfy({ $0 + 1 >= Self.fullScreenStableReads }) {
            endHotswapWait()
            for window in w.windows {
                traceWait(window, event: "hotswap-fullscreen-left",
                          detail: "polls=\(w.polls) spaces=\(w.spaceChanges) wait_ms=\(Self.ms(w.released, now()))")
            }
            mover.settleAll()
            let ordered = orderedDisplays()
            guard ordered.indices.contains(w.a - 1), ordered.indices.contains(w.b - 1) else { feedback.beep(); return }
            // §30.10 ① fix (2026-12-04 user report: A's window left full screen, B's went to A, B stayed empty): the
            // windows that left full screen are the ports already held — each is matched to its listed window, or
            // added from its AX frame when the list (or the pid + frame match) misses it right after the transition
            let all = accessibility.visibleWindows()
            // what was on screen when the chord was let go; §32 `fullscreen_revealed = swap`: the revealed windows too
            var windows = configuration.hotswap.revealed == .swap ? all : all.filter { w.listed.contains($0.id) }
            var held: [Int: WindowPort] = [:]
            var spare = -1
            for port in w.windows {
                guard let f = port.frame else { continue }
                if let s = windows.first(where: { $0.pid == port.pid && PinStore.near($0.frame, f) }) {
                    held[s.id] = port
                } else {
                    windows.append(WindowSnapshot(id: spare, pid: port.pid, app: "", title: "", frame: f))
                    held[spare] = port
                    spare -= 1
                }
            }
            traceWaitWindows(w, listed: windows.count - (-1 - spare), added: -1 - spare, revealed: all.count - windows.count + (-1 - spare))
            _ = swapMonitors(w.a, w.b, displays: ordered, windows: windows, reenter: w.windows,
                             released: w.released ?? now(), lookup: { [accessibility] in held[$0.id] ?? accessibility.window(for: $0) })
        } else if w.polls >= Self.hotswapMaxPolls(timeoutMs: configuration.hotswap.fullScreenTimeoutMs) {
            endHotswapWait()
            for window in w.windows {
                traceWait(window, event: "hotswap-fullscreen-timeout",
                          detail: "polls=\(w.polls) spaces=\(w.spaceChanges) fullscreen=\(window.isFullScreen ? "yes" : "no")")
            }
            feedback.beep()  // still full screen: nothing moves (the windows that left stay windowed where they are)
        } else {
            scheduleHotswapPoll(w)
        }
    }

    // MARK: - swap with a pinned window (§16.23 ZP-69)

    /// The live pins (pid + frame) other than the moving window's own (`excludingPid` / `excludingFrame`); [] when
    /// pinning is off. Like `pinnedFrames`, records are adopted or dropped only once their move has landed.
    /// §23.3: a locked window holds its zone like a pin, also with pinning off (its lock is the record).
    public func pins(excludingPid: Int32?, excludingFrame: Rect?) -> [PinStore.Pin] {
        let locked = modes.lockPins(excludingPid: excludingPid, excludingFrame: excludingFrame)
        guard pins.isEnabled(configuration) else { return locked }
        // `isMoving` first: a move that lands after the list was read must not judge records against that list
        let moving = mover.isMoving
        var all = pins.pins(windows: accessibility.visibleWindows(), excludingPid: excludingPid,
                            excludingFrame: excludingFrame, isMoving: moving)
        for l in locked where !all.contains(where: { $0.pid == l.pid && PinStore.near($0.frame, l.frame) }) { all.append(l) }
        if !groupExcluded.isEmpty {
            all.removeAll { p in groupExcluded.contains { $0.pid == p.pid && PinStore.near($0.frame, p.frame) } }
        }
        return all
    }

    /// Every animation ends before a placement reads frames; inside `placeTogether` only `window`'s own.
    private func settleBefore(_ window: WindowPort?) {
        if grouping, let window { mover.settle(window) } else { mover.settleAll() }
    }

    /// §17.8 (2026-12-03) multi-mapping: places every `(address, window)` of a finished batch at once — the moves start
    /// together (one mover group: with an animation all windows travel side by side, with `none` all jump at once).
    /// - The OS state is read once before anything moves (DIRECTIVES §7 ①): each window's frame, the pins, and from
    ///   them what each placement does under `on_occupied` (`block` refuses it with a beep, `swap` swaps, else place).
    /// - The batch's own windows never count as pinned for each other (no swap with, no block by, a batch window).
    /// - Each window then goes through the single-placement path (ZP-45 / ZP-59 full screen, ZP-58 landing verify,
    ///   §23.3 locks), ending only its own earlier work (§7 ②), so no window's verify pulls another one back.
    /// Returns one outcome per item; a window that is gone is `.noWindow` (no beep: the deck already let it go).
    @discardableResult
    public func placeTogether(_ items: [(address: ZoneAddress, window: WindowPort)]) -> [PlacementOutcome] {
        mover.settleAll()
        let ordered = orderedDisplays()
        var excluded: [PinStore.Pin] = []
        var frames: [Rect?] = []
        for item in items {
            let current = item.window.frame
            frames.append(current)
            guard let current else { continue }
            excluded.append(PinStore.Pin(pid: item.window.pid, frame: current))
            let index = MonitorOrdering.index(containing: (current.midX, current.midY), in: ordered)
            if let planned = try? PlacementPlanner.target(for: item.address, displays: ordered, currentIndex: index,
                                                          configuration: configuration).frame {
                excluded.append(PinStore.Pin(pid: item.window.pid, frame: planned))
            }
        }
        groupExcluded = excluded
        defer { groupExcluded = [] }
        let actions = zip(items, frames).map { item, current in
            current.map { occupiedAction(item.address, window: item.window, current: $0, displays: ordered) }
        }
        grouping = true
        mover.beginGroup()
        var outcomes: [PlacementOutcome] = []
        for (item, action) in zip(items, actions) {
            switch action {
            case nil: outcomes.append(.noWindow)
            case .refuse?: feedback.beep(); outcomes.append(.failed("zone locked"))
            case .swap?: outcomes.append(swap(item.address, window: item.window))
            case .place?: outcomes.append(place(item.address, window: item.window))
            }
        }
        grouping = false
        mover.endGroup()
        return outcomes
    }

    private enum GroupAction { case place, swap, refuse }

    /// What `on_occupied` does to one window of a group: the pins its zones hit (the group's own left out).
    private func occupiedAction(_ address: ZoneAddress, window: WindowPort, current: Rect,
                                displays: [DisplayInfo]) -> GroupAction {
        guard pins.isEnabled(configuration) else { return .place }
        let index = MonitorOrdering.index(containing: (current.midX, current.midY), in: displays)
        var zoneFrames: [Int: Rect] = [:]
        for zone in address.zones {
            let single = ZoneAddress(monitor: address.monitor, preset: address.preset, zones: [zone])
            zoneFrames[zone] = try? PlacementPlanner.target(for: single, displays: displays, currentIndex: index,
                                                            configuration: configuration).frame
        }
        let plan = OccupiedPlacement.plan(policy: pins.occupiedPolicy(configuration), zones: address.zones,
                                          zoneFrames: zoneFrames,
                                          pinned: pins(excludingPid: window.pid, excludingFrame: current).map(\.frame),
                                          previous: current)
        switch plan.action {
        case .refuse: return .refuse
        case .swap: return .swap
        default: return .place
        }
    }

    /// `swap`: places `window` at `address` and sends the window pinned there to the moving window's previous frame.
    /// - First every animation settles and the moving window's waits and landings end (DIRECTIVES §7 ②); a landing's
    ///   enhanced-UI bypass passes to the window's next landing, so enhanced UI never comes back on in between (§16.21).
    /// - Then the OS state decides (DIRECTIVES §7 ①): the moving window's frame is read again, the pins are evaluated
    ///   again (an unsettled record adopts its window's real frame) and the swap is planned once more — the partner,
    ///   and the §16.23 fallbacks (two or more pinned windows, a previous frame overlapping the target: overlap).
    /// - The previous frame = that re-read frame (its settled pin frame when it sits in its pinned zone), fitted into a
    ///   visible frame when it was full screen or off every display.
    /// - The pinned window moves only when the placement went ahead; it lands at once through the verified path (the
    ///   coordinator animates one window at a time, and that one is the moving window). When it cannot be found or
    ///   reached the moving window stays placed (an overlap, in effect): a `swap-failed` trace line, no beep. A window
    ///   that ignores the move is left by its landing's verify loop (`gave-up`), its pin kept where it is.
    /// - Both pin records follow: the moving window's at its zone (`place`), the other's at the frame it lands on.
    @discardableResult
    public func swap(_ address: ZoneAddress, window: WindowPort?, visualFrom: Rect? = nil) -> PlacementOutcome {
        settleBefore(window)
        guard let window, window.frame != nil else { feedback.beep(); return .noWindow }
        endWaits(for: window)
        stopLandings(window)
        guard let current = window.frame else { releaseCarried(window); feedback.beep(); return .noWindow }
        let ordered = orderedDisplays()
        let currentIndex = MonitorOrdering.index(containing: (current.midX, current.midY), in: ordered)
        let own = pins.pinnedFrame(pid: window.pid, near: current, settledOnly: true) ?? current
        let previous = OccupiedPlacement.displacedFrame(previous: own, fullScreen: window.isFullScreen, displays: ordered)
        let pinsNow = pins(excludingPid: window.pid, excludingFrame: current)
        var zoneFrames: [Int: Rect] = [:]
        for zone in address.zones {
            let single = ZoneAddress(monitor: address.monitor, preset: address.preset, zones: [zone])
            zoneFrames[zone] = try? PlacementPlanner.target(for: single, displays: ordered, currentIndex: currentIndex,
                                                            configuration: configuration).frame
        }
        let plan = OccupiedPlacement.plan(policy: .swap, zones: address.zones, zoneFrames: zoneFrames,
                                          pinned: pinsNow.map(\.frame), previous: previous)
        var partner: (pin: PinStore.Pin, window: WindowPort?)?
        if case .swap(let frame) = plan.action, let pin = pinsNow.first(where: { $0.frame == frame }) {
            let found = pinnedWindow(pin, other: window)
            if let found { endWaits(for: found); stopLandings(found) }
            partner = (pin, found)
        }
        let outcome = place(address, window: window, visualFrom: visualFrom)
        switch outcome {
        case .placed, .movedOnly: break
        case .exitingFullScreen, .exitingTargetFullScreen: releaseCarried(window)  // the landing comes after the wait
        case .noWindow, .failed, .refusedTargetFullScreen:  // nothing moved: the pinned window stays
            releaseCarried(window)
            if let w = partner?.window { releaseCarried(w) }
            return outcome
        }
        guard let partner else {
            // planned again on the OS state: no pinned window there any more, or a §16.23 fallback (overlap)
            let reason = plan.occupants.isEmpty ? "no-pinned-window" : plan.occupants.count >= 2 ? "pins" : "previous-overlaps"
            traceSwap(pid: window.pid, event: "swap-skipped", frame: current, detail: "reason=\(reason)")
            return outcome
        }
        guard let displaced = partner.window, let from = displaced.frame else {
            if let w = partner.window { releaseCarried(w) }
            traceSwap(pid: partner.pin.pid, event: "swap-failed", frame: partner.pin.frame,
                      detail: "reason=gone to=\(PlacementTrace.text(previous))")
            return outcome
        }
        let traceID = traceSwap(pid: displaced.pid, event: "swap", frame: from, detail: "to=\(PlacementTrace.text(previous))")
        moveDisplaced(displaced, from: from, to: previous, traceID: traceID,
                      lockedFrom: modes.lockFrame(of: displaced, near: from))
        return outcome
    }

    // MARK: - window modes (§23)

    /// §23.2 / §23.3: puts `window` at `frame` at once through the verified landing (a locked window back to its lock, a
    /// magnet resize onto zone edges).
    /// - Never over the user's own placement of the window: while one waits for a full-screen exit or is still landing,
    ///   nothing happens (false) — the placement decides where the window goes (and moves its lock).
    /// - Otherwise only this window's work ends first (DIRECTIVES §7 ②): its animation, and an earlier restore still
    ///   verifying; other windows' animations run on. Its frame is read again (§7 ①).
    /// - `lockedFrom` = the lock the window holds; a restore never moves it (a frame the window is clamped to is not
    ///   adopted as its lock).
    @discardableResult
    public func restore(_ window: WindowPort, to frame: Rect, lockedFrom: Rect?) -> Bool {
        guard !isWaiting(window), !isPlacing(window) else { return false }
        mover.settle(window)
        stopLandings(window)
        guard let from = window.frame else { releaseCarried(window); return false }
        moveDisplaced(window, from: from, to: frame, traceID: nil, lockedFrom: lockedFrom, restoring: true)
        return true
    }

    /// A landing of `window` is still applying or verifying its frame.
    func isLanding(_ window: WindowPort) -> Bool { landings.contains { $0.window.isSameWindow(as: window) } }

    /// A placement of `window` (a key session, the CLI, a swap, a magnet drop — not a lock restore) is still landing.
    func isPlacing(_ window: WindowPort) -> Bool {
        landings.contains { !$0.restoring && $0.window.isSameWindow(as: window) }
    }

    /// A placement of `window` waits for a full-screen exit (§16.15 / §16.22).
    func isWaiting(_ window: WindowPort) -> Bool { waits.contains { $0.active && $0.window.isSameWindow(as: window) } }

    /// The window of `pin`'s pid at the pin frame (within the pin tolerance) that is not `other`; nil = gone or AX
    /// cannot reach it.
    private func pinnedWindow(_ pin: PinStore.Pin, other: WindowPort) -> WindowPort? {
        let candidates = accessibility.visibleWindows().filter { $0.pid == pin.pid && PinStore.near($0.frame, pin.frame) }
        for snapshot in candidates {
            if let w = accessibility.window(for: snapshot), !w.isSameWindow(as: other) { return w }
        }
        return nil
    }

    /// Ends `window`'s landings (verify / correct) now, before it is moved again. A landing's enhanced-UI bypass is
    /// not released: it is carried to the window's next landing (`takeCarried`), or released by `releaseCarried`.
    private func stopLandings(_ window: WindowPort) {
        for old in landings where old.window.isSameWindow(as: window) {
            if old.bypass { old.bypass = false; carriedBypass.append(old.window) }
            end(old, event: "superseded", frame: nil, updatePin: false)
        }
    }

    /// Takes one bypass `stopLandings` kept for `window`; true = the new landing owns it.
    private func takeCarried(_ window: WindowPort) -> Bool {
        guard let i = carriedBypass.firstIndex(where: { $0.isSameWindow(as: window) }) else { return false }
        carriedBypass.remove(at: i)
        return true
    }

    /// No landing took `window`'s carried bypass: release it (enhanced UI back on when it was the last).
    private func releaseCarried(_ window: WindowPort) {
        while takeCarried(window) { releaseBypass(pid: window.pid, traceID: nil) }
    }

    /// The displaced window's move: lands at once through the verified path (§16.21), its pin recorded like `place`'s.
    private func moveDisplaced(_ window: WindowPort, from: Rect, to frame: Rect, traceID: Int?, lockedFrom: Rect?,
                               restoring: Bool = false) {
        let ordered = orderedDisplays()
        let fromIndex = MonitorOrdering.index(containing: (from.midX, from.midY), in: ordered)
        let toIndex = MonitorOrdering.index(containing: (frame.midX, frame.midY), in: ordered)
        let resizable = window.isResizable
        let final = resizable ? frame : Rect(x: frame.x, y: frame.y, width: from.width, height: from.height)
        let landing = Landing(window: window, final: final, resizable: resizable,
                              order: fromIndex == toIndex ? .sizeFirst : .positionFirst, traceID: traceID, mover: immediate)
        if takeCarried(window) { landing.bypass = true }
        landing.lockedFrom = lockedFrom
        landing.restoring = restoring
        landings.append(landing)
        immediate.move(LandingWindow(window) { [weak self] in self?.land(landing) }, to: frame, from: from, visualFrom: nil)
        if let reached = window.frame, PinStore.near(reached, final) {
            pins.record(pid: window.pid, frame: reached, settled: true)
            landing.pinned = reached
        } else {
            pins.record(pid: window.pid, frame: final, settled: false)
            landing.pinned = final
        }
    }

    /// One swap trace line (its own placement serial, closed by the landing); nil and nothing written when the trace
    /// is off.
    @discardableResult
    private func traceSwap(pid: Int32, event: String, frame: Rect?, detail: String) -> Int? {
        guard configuration.placementTrace else { return nil }
        traceSerial += 1
        trace.record(pid: pid, placement: traceSerial, event: event, frame: frame, detail: detail)
        return event == "swap" ? traceSerial : nil
    }

    // MARK: - landing: enhanced-UI bypass, order, verify and correct (§16.21 ZP-58)

    /// One placement's final frame: applied, re-read, corrected. Main thread only.
    final class Landing {
        let window: WindowPort
        let final: Rect
        let resizable: Bool
        let order: FrameOrder
        let traceID: Int?
        /// The mover that moved it (`moving=` in the trace).
        let mover: WindowMover
        /// What `place` recorded in `PinStore`; replaced by the frame the landing ends on.
        var pinned: Rect?
        /// §23.3: the lock the window held when it started moving; moved to the frame it lands on (or dropped).
        var lockedFrom: Rect?
        /// §23.3: a lock restore (`restore`) — it never moves the lock, and a lock check may replace it.
        var restoring = false
        var corrections = 0
        /// The off-target frame read just before the last correction (fix round 1: a correction that changes
        /// nothing ends the landing).
        var lastOffRead: Rect?
        /// §25.5 ZE306: a verify read found it in place (a later read off = moved by something else), and the
        /// fight was logged (once per landing).
        var wasReached = false
        var fightLogged = false
        /// Fix round 2 N1: the off frame last taken for zonepad's own echo in this landing.
        var echoed: Rect?
        /// Where the window was when this placement started (its animation runs from here to `final`).
        var from: Rect?
        var bypass = false
        /// §30.10 ①: a hotswapped window that was full screen goes full screen again once it is in place.
        var reenterFullScreen = false
        /// §30.11 R1: the hotswap it is part of (its `hotswap-group` line).
        var group: HotswapGroup?
        var active = true
        init(window: WindowPort, final: Rect, resizable: Bool, order: FrameOrder, traceID: Int?, mover: WindowMover) {
            self.window = window; self.final = final; self.resizable = resizable; self.order = order
            self.traceID = traceID; self.mover = mover
        }
    }

    /// The final frame arrives (from the mover): enhanced UI is turned off when on (unless the bypass came over
    /// from a superseded landing), the frame is applied in order, and the first verify read is scheduled. A landing
    /// superseded before its final frame arrived applies nothing: the newer placement wins.
    private func land(_ l: Landing) {
        guard l.active else { return }
        if let g = l.group, g.firstLand == nil { g.firstLand = now() }
        if !l.bypass { acquireBypass(l) }
        apply(l)
        l.group?.lastLand = now()
        scheduleVerify(l, index: 0)
    }

    private func apply(_ l: Landing) {
        let pid = l.window.pid
        let t = now()
        requested.removeAll { t - $0.at > Self.echoWindow }
        requested.append((l.window, l.final, t))
        if let id = l.traceID {
            let event = l.corrections == 0 ? (l.resizable ? "setFrame" : "setOrigin") : "correct"
            trace.record(pid: pid, placement: id, event: event, frame: l.final,
                         detail: "n=\(l.corrections)" + (l.resizable ? " order=\(l.order.rawValue)" : ""))
        }
        guard l.resizable else { l.window.setOrigin(x: l.final.x, y: l.final.y); return }
        var observe: ((FrameStep) -> Void)?
        if let id = l.traceID {
            var n = 0
            observe = { [weak self] step in
                n += 1
                self?.trace.record(pid: pid, placement: id, event: "step", frame: l.window.frame,
                                   detail: "n=\(l.corrections) request=\(n):\(step.rawValue)")
            }
        }
        // §30.11 R5: a position-only first write; a correction (the size moved after all) uses the full order
        let order: FrameOrder = l.corrections > 0 && l.order == .positionOnly ? .positionFirst : l.order
        l.window.setFrame(l.final, order: order, afterStep: observe)
    }

    /// Seconds from the landing of verify read `index` (0.15, 0.4, 0.8, then every 0.4 s after a correction).
    static func verifyTime(_ index: Int) -> Double {
        index < verifyReads.count ? verifyReads[index]
            : verifyReads[verifyReads.count - 1] + Double(index - verifyReads.count + 1) * verifyExtraRead
    }

    private func scheduleVerify(_ l: Landing, index: Int) {
        let delay = Self.verifyTime(index) - (index == 0 ? 0 : Self.verifyTime(index - 1))
        schedule(delay) { [weak self] in self?.verify(l, index: index) }
    }

    private func verify(_ l: Landing, index: Int) {
        guard l.active else { return }
        let frame = l.window.frame
        let reached = frame.map { Self.reached($0, l.final, resizable: l.resizable) }
        if let id = l.traceID {
            trace.record(pid: l.window.pid, placement: id, event: "reread", frame: frame,
                         detail: "after=\(String(format: "%.2f", Self.verifyTime(index))) moving=\(l.mover.isMoving ? "yes" : "no") "
                             + "off=\(reached == false ? "yes" : "no")")
        }
        guard let frame, let reached else { end(l, event: "gone", frame: nil, updatePin: false); return }
        // no beep on giving up: the window stays where it is
        if !reached, l.wasReached, !l.mover.isMoving, !mouseButtonDown(), !isOwnEcho(frame, of: l) { logFight(l, frame: frame) }
        if reached {
            l.wasReached = true
            l.lastOffRead = nil
            if index + 1 < Self.verifyReads.count { scheduleVerify(l, index: index + 1) }
            else { end(l, event: "settled", frame: frame, updatePin: true) }
        } else if let previous = l.lastOffRead, Self.reached(frame, previous, resizable: true) {
            // the last correction changed nothing (cell snapping, minimum size, an app ignoring the request)
            end(l, event: "gave-up", frame: frame, updatePin: true, reason: "no-effect")
        } else if l.corrections < Self.maxCorrections {
            l.lastOffRead = frame
            l.corrections += 1
            apply(l)
            scheduleVerify(l, index: index + 1)
        } else {
            end(l, event: "gave-up", frame: frame, updatePin: true, reason: "max-corrections")
        }
    }

    /// Within `verifyTolerance` on every edge; a window that cannot be resized is judged by its origin only.
    static func reached(_ f: Rect, _ target: Rect, resizable: Bool) -> Bool {
        let t = verifyTolerance
        guard abs(f.x - target.x) <= t, abs(f.y - target.y) <= t else { return false }
        return !resizable || (abs(f.width - target.width) <= t && abs(f.height - target.height) <= t)
    }

    /// Ends a landing (once): enhanced UI back on when it was the last to need it off, the pin moved to the frame
    /// it ended on, the trace closed.
    private func end(_ l: Landing, event: String, frame: Rect?, updatePin: Bool, reason: String? = nil) {
        guard l.active else { return }
        l.active = false
        landings.removeAll { $0 === l }
        releaseBypass(l)
        if updatePin, let frame, let pinned = l.pinned {
            pins.replace(pid: l.window.pid, old: pinned, with: frame)
        }
        if event == "gone" || (updatePin && frame != nil) {  // §23.3: superseded / stopped landings change no lock
            modes.landingEnded(window: l.window, lockedFrom: l.lockedFrom, frame: updatePin ? frame : nil, gone: event == "gone",
                               restoring: l.restoring)
        }
        if let id = l.traceID {
            traceEnd(id, window: l.window, event: event, frame: frame,
                     detail: "corrections=\(l.corrections)" + (reason.map { " reason=\($0)" } ?? ""))
        }
        if event == "gave-up" { logGaveUp(l, frame: frame, reason: reason) }
        // §30.10 ① fix (2026-12-04, intermittent): full screen again only once the window went through every verify
        // read, and — in a hotswap — once every landing of it ended (the Space transition never runs under another
        // window's landing, ZE304)
        let reenter = l.reenterFullScreen && (event == "settled" || event == "gave-up")
        if reenter, l.group == nil { reenterFullScreen(l.window, traceID: l.traceID, after: event) }
        if reenter, let g = l.group { g.reenter.append((l.window, l.traceID, event)) }
        if let g = l.group {
            l.group = nil
            g.corrections += l.corrections
            g.open -= 1
            if g.open == 0 {
                traceHotswapGroup(g)
                for r in g.reenter { reenterFullScreen(r.window, traceID: r.traceID, after: r.event) }
            }
        }
    }

    /// §21.1: the verify loop gave up (§16.21) — ZE302 when the position was reached but not the size (the window
    /// refused the size change), else ZE301. Pid and app name only, never a title.
    private func logGaveUp(_ l: Landing, frame: Rect?, reason: String?) {
        guard let log else { return }
        let sizeRefused = frame.map { f in
            abs(f.x - l.final.x) <= Self.verifyTolerance && abs(f.y - l.final.y) <= Self.verifyTolerance
        } ?? false
        log.error(sizeRefused ? .ze302 : .ze301,
                  logFields(l.window.pid, placement: l.traceID)
                      + [("target", AppLog.frame(l.final)), ("actual", AppLog.frame(frame)),
                         ("retries", String(l.corrections)), ("reason", reason ?? "-")])
    }

    /// Review M7: a frame zonepad itself asked of this window lately (an earlier request applied late, within
    /// `echoWindow`), or one strictly on the way from where the placement started to its target (a late animation
    /// step: every edge the same share of the way, the ends excluded), is zonepad's own — no ZE306.
    /// Fix round 2 N1: never the frame the placement started from (a tiler pulling the window back), never another
    /// window's request (a tiler swapping windows of one app), and never the same off frame twice in one landing (an
    /// echo is corrected once; coming back after that is a fight).
    func isOwnEcho(_ f: Rect, of l: Landing) -> Bool {
        if let e = l.echoed, Self.reached(f, e, resizable: true) { return false }
        let echo = ownEcho(f, of: l)
        if echo { l.echoed = f }
        return echo
    }

    private func ownEcho(_ f: Rect, of l: Landing) -> Bool {
        if let from = l.from, Self.reached(f, from, resizable: l.resizable) { return false }
        let t0 = now()
        if requested.contains(where: { t0 - $0.at <= Self.echoWindow && $0.window.isSameWindow(as: l.window)
                                        && Self.reached(f, $0.frame, resizable: l.resizable) }) { return true }
        guard let from = l.from else { return false }
        // an animation step: every edge the same share of the way from `from` to `final`
        let t = Self.verifyTolerance
        var shares: [Double] = []
        for (v, a, b) in [(f.x, from.x, l.final.x), (f.y, from.y, l.final.y), (f.width, from.width, l.final.width),
                          (f.height, from.height, l.final.height)] {
            if abs(b - a) <= t { if abs(v - a) > t { return false }; continue }
            shares.append((v - a) / (b - a))
        }
        guard let lo = shares.min(), let hi = shares.max() else { return false }
        return lo >= Self.stepShare.lowerBound && hi <= Self.stepShare.upperBound && hi - lo <= 0.05
    }

    /// §25.5 step 5: the window was in place, then moved off by another process — WARN ZE306 once per landing with
    /// the running K3 tools (the corrections go on as before; a lock fight is ZE305's, §23.3).
    private func logFight(_ l: Landing, frame: Rect) {
        guard !l.fightLogged, let log else { return }
        l.fightLogged = true
        let tools = foreignWindowTools()
        log.warn(.ze306, logFields(l.window.pid, placement: l.traceID)
                     + [("target", AppLog.frame(l.final)), ("actual", AppLog.frame(frame)),
                        ("tools", tools.isEmpty ? "-" : tools.joined(separator: ",")),
                        ("cause", tools.isEmpty ? "unknown" : "tool")])  // review M7 / fix round 2 N4
    }

    /// The share of the way from start to target a late animation step may be at (the start and the target excluded).
    static let stepShare = 0.05...0.95

    /// An app quit: its windows are gone — their echo candidates go, and its locks and pins (`WindowModeService`).
    public func appTerminated(pid: Int32) {
        requested.removeAll { $0.window.pid == pid }
        modes.appTerminated(pid: pid)
    }

    /// `placement=<serial|-> pid=<pid> app=<name>` — the fields every placement log line starts with.
    func logFields(_ pid: Int32, placement: Int?) -> [(String, String)] {
        [("placement", placement.map(String.init) ?? "-"), ("pid", String(pid)), ("app", appName(pid))]
    }

    private func acquireBypass(_ l: Landing) {
        let pid = l.window.pid
        if var entry = enhancedUIBypass[pid] {
            entry.count += 1
            enhancedUIBypass[pid] = entry
            l.bypass = true
            return
        }
        guard l.window.appEnhancedUserInterface == true else { return }  // false or absent: never touched
        l.window.setAppEnhancedUserInterface(false)
        enhancedUIBypass[pid] = (1, l.window)
        l.bypass = true
        if let id = l.traceID { trace.record(pid: pid, placement: id, event: "enhancedUI", frame: nil, detail: "off") }
    }

    private func releaseBypass(_ l: Landing) {
        guard l.bypass else { return }
        l.bypass = false
        releaseBypass(pid: l.window.pid, traceID: l.traceID)
    }

    private func releaseBypass(pid: Int32, traceID: Int?) {
        guard var entry = enhancedUIBypass[pid] else { return }
        entry.count -= 1
        guard entry.count == 0 else { enhancedUIBypass[pid] = entry; return }
        enhancedUIBypass[pid] = nil
        entry.window.setAppEnhancedUserInterface(true)
        if let id = traceID { trace.record(pid: pid, placement: id, event: "enhancedUI", frame: nil, detail: "restored") }
    }

    /// Stops every landing now (no more corrections) and turns enhanced UI back on — before quitting. Full-screen
    /// waits stop too (nothing moves after this).
    public func endLandings() {
        for l in landings { end(l, event: "stopped", frame: nil, updatePin: false) }
        endAllWaits()
        endHotswapWait()
    }

    /// §16.21 C4: the focused window for a session or `zonepad place`, through the capture fallback (AXFocusedWindow
    /// → AXMainWindow → front-most standard window); traced as `capture` / `capture-failed` when the trace is on. A
    /// failure does not beep here: the one beep comes where the missing target is used (`place` → `.noWindow`,
    /// monitor `0` → the session ends), as before.
    public func captureFocusedWindow() -> WindowPort? {
        let capture = accessibility.focusedWindowCapture()
        if case .failed(let pid, let reason) = capture, let log {  // §21.1 ZE103 (§16.21 C4)
            log.error(.ze103, [("pid", pid.map(String.init) ?? "-"), ("app", pid.map(appName) ?? "-"),
                               ("reason", reason.rawValue)])
        }
        guard configuration.placementTrace else { return capture.window }
        switch capture {
        case .captured(let w, let source):
            trace.record(pid: w.pid, placement: nil, event: "capture", frame: w.frame,
                         detail: "source=\(source.rawValue) resizable=\(w.isResizable ? "yes" : "no") "
                             + "enhancedUI=\(Self.yesNo(w.appEnhancedUserInterface))")
        case .failed(let pid, let reason):
            trace.record(pid: pid ?? 0, placement: nil, event: "capture-failed", frame: nil, detail: "reason=\(reason.rawValue)")
        }
        return capture.window
    }

    static func yesNo(_ b: Bool?) -> String { b.map { $0 ? "yes" : "no" } ?? "n/a" }

    // MARK: - placement trace (§16.19 ZP-48 step 0)

    /// Logs the start of a placement and returns its serial; nil (nothing logged, nothing scheduled) when off.
    private func traceStart(_ address: ZoneAddress, window: WindowPort, current: Rect, displays: [DisplayInfo],
                            currentIndex: Int?) -> Int? {
        guard configuration.placementTrace else { return nil }
        traceSerial += 1
        let id = traceSerial
        tracedInFlight[id] = window
        let target = try? PlacementPlanner.target(for: address, displays: displays, currentIndex: currentIndex,
                                                  configuration: configuration).frame
        // an app whose enhanced UI a landing in flight turned off still counts as on
        let enhanced = enhancedUIBypass[window.pid] != nil ? true : window.appEnhancedUserInterface
        trace.record(pid: window.pid, placement: id, event: "start", frame: current,
                     detail: "target=\(address.text(using: configuration.presets[address.preset])) targetFrame=\(target.map(PlacementTrace.text) ?? "none") "
                         + "fullscreen=\(window.isFullScreen ? "yes" : "no") enhancedUI=\(Self.yesNo(enhanced))")
        return id
    }

    func traceEnd(_ id: Int, window: WindowPort, event: String, frame: Rect?, detail: String? = nil) {
        trace.record(pid: window.pid, placement: id, event: event, frame: frame, detail: detail)
        tracedInFlight[id] = nil
    }

    /// `NSWorkspace.activeSpaceDidChangeNotification` (main): logged for every traced placement still in flight.
    public func spaceDidChange() {
        // §21.1 ZE304: a Space change with a placement still landing or waiting (it may land on the wrong Space)
        if let log, !landings.isEmpty || !waits.isEmpty {
            log.warn(.ze304, [("landings", String(landings.count)), ("waits", String(waits.count))])
        }
        if let w = hotswapWait, w.active {  // §30.11 R1: a Space change while full screen is being left
            w.spaceChanges += 1
            w.stable = Array(repeating: 0, count: w.windows.count)  // steady reads count from this change on
            for window in w.windows {
                traceWait(window, event: "hotswap-space-change", detail: "polls=\(w.polls) fullscreen=\(window.isFullScreen ? "yes" : "no")")
            }
        }
        for (id, window) in tracedInFlight.sorted(by: { $0.key < $1.key }) {
            trace.record(pid: window.pid, placement: id, event: "space-change", frame: window.frame,
                         detail: "fullscreen=\(window.isFullScreen ? "yes" : "no")")
        }
    }

    static func message(for error: Error) -> String {
        guard let e = error as? PlacementError else { return "\(error)" }
        switch e {
        case .monitorOutOfRange(let n): return "monitor \(n) is not connected"
        case .presetUnavailable(let k): return "preset \(k.rawValue) is not available"
        case .notRectangle(let z): return "zones \(z.sorted().map(String.init).joined()) do not form a rectangle"
        case .noCurrentMonitor: return "cannot determine the current monitor"
        }
    }

    @discardableResult
    public func focus(_ direction: Direction) -> Bool { focusNeighbor(direction) != nil }

    /// Focuses the nearest window in `direction` from `source` (nil = the focused window) and returns it;
    /// beeps and returns nil when there is none. In a key session `source` is the session's target (§16.4).
    @discardableResult
    public func focusNeighbor(_ direction: Direction, from source: WindowPort? = nil) -> WindowPort? {
        mover.settleAll()  // frames read below must be final
        guard let source = source ?? accessibility.focusedWindow(), let sf = source.frame else {
            feedback.beep(); return nil
        }
        let candidates = accessibility.visibleWindows().filter { !($0.frame == sf && $0.pid == source.pid) }
        guard let chosen = FocusEngine.best(from: sf, direction: direction, candidates: candidates),
              let target = accessibility.window(for: chosen) else {
            feedback.beep(); return nil
        }
        activate(target, at: chosen.frame)
        return target
    }

    /// §17.8: raises + focuses `window` (the batch's first window at the end); nothing when it has no frame (gone).
    public func focus(window: WindowPort) {
        guard let frame = window.frame else { return }
        activate(window, at: frame)
    }

    /// Focuses the window of a hint label (§16.4); beeps and returns nil when it is gone.
    @discardableResult
    public func focusWindow(_ snapshot: WindowSnapshot) -> WindowPort? {
        guard let target = accessibility.window(for: snapshot) else { feedback.beep(); return nil }
        activate(target, at: snapshot.frame)
        return target
    }

    @discardableResult
    public func focusMonitor(_ choice: MonitorChoice, from window: WindowPort?) -> Bool {
        mover.settleAll()
        let ordered = orderedDisplays()
        let index: Int
        switch choice {
        case .index(let i): index = i
        case .current:
            guard let w = window, let c = currentMonitorIndex(of: w) else { feedback.beep(); return false }
            index = c
        }
        guard index >= 1, index <= ordered.count else { feedback.beep(); return false }
        let frame = ordered[index - 1].frame
        guard let chosen = accessibility.visibleWindows().first(where: { frame.contains(x: $0.frame.midX, y: $0.frame.midY) }),
              let target = accessibility.window(for: chosen) else {
            feedback.beep(); return false
        }
        activate(target, at: chosen.frame)
        return true
    }

    func activate(_ target: WindowPort, at frame: Rect) {
        target.focus()
        if configuration.cursorFollowsFocus { accessibility.moveCursor(toX: frame.midX, y: frame.midY) }
    }

    /// Throws when the list cannot be encoded (e.g. a non-finite frame); never reports that as an empty list.
    /// Human-readable `list` output for the CLI without --json: the kind on the first line, then one line per item.
    public func listText(_ kind: ListKind) -> String {
        func n(_ v: Double) -> String { v.isFinite ? String(Int(v.rounded())) : "?" }
        func at(_ r: Rect) -> String { "\(n(r.width))x\(n(r.height)) at \(n(r.x)),\(n(r.y))" }
        var lines = [kind.rawValue]
        switch kind {
        case .monitors:
            // §16.18: the order mode on the first line; number, name and UUID first on each line
            lines[0] += "  order: \(monitorOrderLabel)"
            // §16.12: orientation and whether the monitor is empty for the window `place` would move
            mover.settleAll()
            let empty = emptyMonitorIndices(target: accessibility.focusedWindow())
            for (i, d) in orderedDisplays().enumerated() {
                let o = Orientation.of(width: d.visibleFrame.width, height: d.visibleFrame.height).rawValue
                lines.append("\(i + 1)  \(d.name ?? "-")  \(d.id)  \(at(d.frame))  usable \(at(d.visibleFrame))  \(o)"
                             + (empty.contains(i + 1) ? "  empty" : ""))
            }
        case .presets:
            for k in PresetKey.allCases {
                guard let g = configuration.presets[k] else { continue }
                let zones = g.readingOrder.map { String(g.label(for: $0)) }.joined(separator: " ")  // §16.20 grid letters
                lines.append("\(k.rawValue)  \(g.name)  \(g.rows) rows × \(g.columns) columns  zones \(zones)")
            }
        case .favorites:
            for (i, a) in favorites().enumerated() { lines.append("★\(i + 1)  \(a.text(using: configuration.presets[a.preset]))") }
        case .windows:
            mover.settleAll()
            for w in accessibility.visibleWindows() {
                lines.append("\(w.id)  \(w.app) — \(w.title)  \(at(w.frame))")
            }
        }
        return lines.joined(separator: "\n")
    }

    /// §16.18: how the monitors are numbered now.
    var monitorOrderLabel: String {
        let locked = configuration.monitorOrderInConfigFile
        switch configuration.monitorOrder {
        case .leftToRight: return locked ? "left-to-right (config.toml)" : "left-to-right"
        case .topToBottom: return locked ? "top-to-bottom (config.toml)" : "top-to-bottom"
        case .uuids: return locked ? "uuids (config.toml)" : "custom (layouts.toml)"
        }
    }

    public func listJSON(_ kind: ListKind) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data: Data
        switch kind {
        case .monitors:
            struct Item: Encodable {
                let index: Int, id: String, name: String?, frame: Rect, visibleFrame: Rect, orientation: String, empty: Bool
            }
            mover.settleAll()
            let empty = emptyMonitorIndices(target: accessibility.focusedWindow())
            let items = orderedDisplays().enumerated().map { i, d in
                Item(index: i + 1, id: d.id, name: d.name, frame: d.frame, visibleFrame: d.visibleFrame,
                     orientation: Orientation.of(width: d.visibleFrame.width, height: d.visibleFrame.height).rawValue,
                     empty: empty.contains(i + 1))
            }
            data = try encoder.encode(items)
        case .presets:
            struct Item: Encodable { let key: String, name: String, rows: Int, columns: Int, zones: [Int] }
            let items = PresetKey.allCases.compactMap { k in
                configuration.presets[k].map {
                    Item(key: k.rawValue, name: $0.name, rows: $0.rows, columns: $0.columns, zones: $0.zones)
                }
            }
            data = try encoder.encode(items)
        case .favorites:
            struct Item: Encodable { let index: Int, address: String }
            data = try encoder.encode(favorites().enumerated().map {
                Item(index: $0.offset + 1, address: $0.element.text(using: configuration.presets[$0.element.preset]))
            })
        case .windows:
            mover.settleAll()
            data = try encoder.encode(accessibility.visibleWindows())
        }
        return String(decoding: data, as: UTF8.self)
    }
}

/// The window a mover gets for one placement: everything passes through to `base`, except the final frame
/// (`applyFinal`), which lands through `PlacementService` (§16.21) the first time; later calls apply plainly.
final class LandingWindow: WindowPort {
    let base: WindowPort
    private var onLand: (() -> Void)?
    init(_ base: WindowPort, onLand: @escaping () -> Void) { self.base = base; self.onLand = onLand }

    var frame: Rect? { base.frame }
    var isFullScreen: Bool { base.isFullScreen }
    var fullScreenAttribute: Bool? { base.fullScreenAttribute }
    var isResizable: Bool { base.isResizable }
    var pid: Int32 { base.pid }
    func setFrame(_ r: Rect) { base.setFrame(r) }
    func setFrame(_ r: Rect, order: FrameOrder, afterStep: ((FrameStep) -> Void)?) {
        base.setFrame(r, order: order, afterStep: afterStep)
    }
    func setOrigin(x: Double, y: Double) { base.setOrigin(x: x, y: y) }
    func focus() { base.focus() }
    func exitFullScreen() { base.exitFullScreen() }
    func enterFullScreen() { base.enterFullScreen() }
    var appEnhancedUserInterface: Bool? { base.appEnhancedUserInterface }
    func setAppEnhancedUserInterface(_ on: Bool) { base.setAppEnhancedUserInterface(on) }
    func isSameWindow(as other: WindowPort) -> Bool { base.isSameWindow(as: (other as? LandingWindow)?.base ?? other) }

    func applyFinal(_ target: Rect) {
        guard let land = onLand else { base.applyFinal(target); return }
        onLand = nil
        land()
    }
}
