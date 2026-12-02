import Foundation
import ZonepadCore

public enum PlacementOutcome: Equatable {
    /// `exitingFullScreen`: the window was asked to leave native full screen; it is placed once that ends (ZP-45).
    case placed(Rect), movedOnly(Rect), exitingFullScreen, noWindow, failed(String)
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
    /// Runs `work` after `delay` seconds on the main thread; tests replace it with a manual scheduler.
    public var schedule: (Double, @escaping () -> Void) -> Void = { delay, work in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
    /// ZP-45 full-screen exit: wait before the first check (the Space transition), poll interval, poll limit,
    /// and how many equal frames in a row count as settled.
    static let fullScreenFirstCheck = 0.35, fullScreenPoll = 0.1, fullScreenMaxPolls = 30, fullScreenStableReads = 3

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
        guard pins.isEnabled(configuration) else { return [] }
        // `isMoving` first: a move that lands after the list was read must not judge records against that list
        let moving = mover.isMoving
        return pins.pinnedFrames(windows: accessibility.visibleWindows(), excludingPid: excludingPid,
                                 excludingFrame: excludingFrame, isMoving: moving)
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
    public func emptyMonitorIndex(pid: Int32?, frame: Rect?, displays: [DisplayInfo], currentIndex: Int?) -> Int? {
        let i = occupancyInputs(pid: pid, frame: frame)
        return MonitorOccupancy.emptyMonitor(displays: displays, windows: i.windows, pinned: i.pinned, target: i.target,
                                             currentIndex: currentIndex)
    }

    /// Every empty monitor (1-based) for `target`, for `zonepad list monitors`.
    func emptyMonitorIndices(target: WindowPort?) -> Set<Int> {
        let i = occupancyInputs(pid: target?.pid, frame: target?.frame)
        return Set(MonitorOccupancy.emptyMonitors(displays: orderedDisplays(), windows: i.windows, pinned: i.pinned,
                                                  target: i.target))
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
    public func place(_ address: ZoneAddress, window: WindowPort?, visualFrom: Rect? = nil) -> PlacementOutcome {
        mover.settleAll()  // a window still animating has a stale frame (CLI place, incl. --app)
        guard let window, let current = window.frame else { feedback.beep(); return .noWindow }
        let ordered = orderedDisplays()
        let currentIndex = MonitorOrdering.index(containing: (current.midX, current.midY), in: ordered)
        if window.isFullScreen {
            // ZP-45: leave full screen first; `0` (current monitor) stays the monitor the full-screen window was on
            window.exitFullScreen()
            awaitWindowedThenPlace(address, window: window, currentIndex: currentIndex, polls: 0, lastFrame: nil, stable: 0)
            return .exitingFullScreen
        }
        return place(address, window: window, current: current, currentIndex: currentIndex, visualFrom: visualFrom)
    }

    private func awaitWindowedThenPlace(_ address: ZoneAddress, window: WindowPort, currentIndex: Int?,
                                        polls: Int, lastFrame: Rect?, stable: Int) {
        schedule(polls == 0 ? Self.fullScreenFirstCheck : Self.fullScreenPoll) { [weak self] in
            guard let self else { return }
            let frame = window.frame
            let settled = !window.isFullScreen && frame != nil && frame == lastFrame
            let count = settled ? stable + 1 : 0
            if count + 1 >= Self.fullScreenStableReads, let frame {
                self.mover.settleAll()
                _ = self.place(address, window: window, current: frame, currentIndex: currentIndex, visualFrom: nil)
            } else if polls + 1 >= Self.fullScreenMaxPolls {
                self.feedback.beep()  // still full screen (or never settled): leave it where it is
            } else {
                self.awaitWindowedThenPlace(address, window: window, currentIndex: currentIndex,
                                            polls: polls + 1, lastFrame: frame, stable: count)
            }
        }
    }

    private func place(_ address: ZoneAddress, window: WindowPort, current: Rect, currentIndex: Int?,
                       visualFrom: Rect?) -> PlacementOutcome {
        let ordered = orderedDisplays()
        let target: Rect, monitorIndex: Int
        do {
            (monitorIndex, target) = try PlacementPlanner.target(
                for: address, displays: ordered, currentIndex: currentIndex, configuration: configuration)
        } catch {
            feedback.beep()
            return .failed(Self.message(for: error))
        }
        let resizable = window.isResizable
        let activeMover: WindowMover = plateReservedBySession ? immediate : mover
        activeMover.move(window, to: target, from: current, visualFrom: visualFrom)
        recent.record(preset: address.preset, displayID: ordered[monitorIndex - 1].id)
        // Pin the frame the window actually reached only when it is final: the mover is idle and the window is
        // where it was sent (within the pin tolerance). Otherwise (an animation in flight, or an app still
        // resizing / clamping to its minimum size) store the planned frame unsettled and let `PinStore` adopt
        // the real one at the first liveness check after the move has landed.
        let final = resizable ? target : Rect(x: target.x, y: target.y, width: current.width, height: current.height)
        if !activeMover.isMoving, let reached = window.frame, PinStore.near(reached, final) {
            pins.record(pid: window.pid, frame: reached, settled: true)
        } else {
            pins.record(pid: window.pid, frame: final, settled: false)
        }
        return resizable ? .placed(target) : .movedOnly(final)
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

    private func activate(_ target: WindowPort, at frame: Rect) {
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
            // §16.12: orientation and whether the monitor is empty for the window `place` would move
            mover.settleAll()
            let empty = emptyMonitorIndices(target: accessibility.focusedWindow())
            for (i, d) in orderedDisplays().enumerated() {
                let o = Orientation.of(width: d.visibleFrame.width, height: d.visibleFrame.height).rawValue
                lines.append("\(i + 1)  \(at(d.frame))  usable \(at(d.visibleFrame))  \(o)" + (empty.contains(i + 1) ? "  empty" : ""))
            }
        case .presets:
            for k in PresetKey.allCases {
                guard let g = configuration.presets[k] else { continue }
                lines.append("\(k.rawValue)  \(g.name)  \(g.rows) rows × \(g.columns) columns  zones \(g.zones.map(String.init).joined(separator: " "))")
            }
        case .favorites:
            for (i, a) in favorites().enumerated() { lines.append("★\(i + 1)  \(a.text)") }
        case .windows:
            mover.settleAll()
            for w in accessibility.visibleWindows() {
                lines.append("\(w.id)  \(w.app) — \(w.title)  \(at(w.frame))")
            }
        }
        return lines.joined(separator: "\n")
    }

    public func listJSON(_ kind: ListKind) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data: Data
        switch kind {
        case .monitors:
            struct Item: Encodable {
                let index: Int, id: String, frame: Rect, visibleFrame: Rect, orientation: String, empty: Bool
            }
            mover.settleAll()
            let empty = emptyMonitorIndices(target: accessibility.focusedWindow())
            let items = orderedDisplays().enumerated().map { i, d in
                Item(index: i + 1, id: d.id, frame: d.frame, visibleFrame: d.visibleFrame,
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
            data = try encoder.encode(favorites().enumerated().map { Item(index: $0.offset + 1, address: $0.element.text) })
        case .windows:
            mover.settleAll()
            data = try encoder.encode(accessibility.visibleWindows())
        }
        return String(decoding: data, as: UTF8.self)
    }
}
