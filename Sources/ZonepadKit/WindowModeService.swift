import Foundation
import ZonepadCore

/// §23 ZP-80–83: window modes per monitor — normal (free), magnet (a dropped placed window snaps to the zones of the
/// monitor's base split) and locked (a placed window goes back to the frame it was placed at). Owned by
/// `PlacementService` (`service.modes`). Main thread only.
///
/// - The modes: `[window_mode]` from the configuration, unless the menu, the CLI or `[keys] mode_cycle` set them
///   (`override`, until the app restarts — like `zonepad pin on|off`).
/// - Managed windows: only windows zonepad placed (a `PinStore` record, or a lock) — others are free in every mode.
/// - The mouse: `drag` turns the listen-only tap's events into drags; the app turns that tap on only while a monitor
///   is magnet or locked (`needsMouse`, §23.4).
/// - Locked windows are watched through AX (`watcher`): a frame the app changes goes back within `lockCheckDelay`; more
///   than `RevertBudget.maxReverts` reverts in 10 s release the lock (ZE305).
public final class WindowModeService {
    unowned let service: PlacementService
    /// §23.3: the lock records (`locks.json` in the app; memory only by default).
    public var locks = LockStore()
    /// AX moved / resized / destroyed of locked windows; nil = not watched (tests that do not look at it).
    public var watcher: WindowWatchPort?
    /// Drag preview, lock HUD and mode HUD; nil = nothing drawn.
    public var overlay: OverlayPort?
    /// false while a key session owns the overlay (the drag and the HUD then draw nothing).
    public var overlayAvailable: () -> Bool = { true }
    /// Clock of the fight guard (ms).
    public var now: () -> Millis = MonotonicClock.now
    /// The modes changed (menu icon, mouse tap on / off).
    public var onChange: (() -> Void)?
    /// Set by the menu, the CLI and `mode_cycle`; nil = the configuration's `[window_mode]`.
    public private(set) var override: WindowModeTable?

    /// §23.3: an app's own frame change is checked this long after its AX notification (well inside 1 s).
    static let lockCheckDelay = 0.3
    /// §23.1: how long the `mode_cycle` HUD stays.
    static let hudSeconds = 0.9
    /// A drag whose size changed more than this on a side is a resize (§23.2), else a move.
    static let resizeTolerance = 2.0

    /// One locked window watched through AX.
    final class Watch {
        let window: WindowPort
        var frame: Rect
        var token: AnyObject?
        var budget = RevertBudget()
        var checkPending = false
        init(window: WindowPort, frame: Rect) { self.window = window; self.frame = frame }
    }
    private(set) var watches: [Watch] = []
    /// The mode of each display when the modes were last applied (a change to locked locks the placed windows).
    private var applied: [String: WindowMode] = [:]

    /// The drag in progress: what it does on release, and the zones it shows.
    private enum ActiveDrag {
        case magnet(DragWindow, hit: MagnetHit?)
        case locked(DragWindow, frame: Rect)
    }
    private var active: ActiveDrag?
    private var overlayShown = false
    private var hudSerial = 0

    /// §23.2: mouse events → drags of managed windows.
    public private(set) lazy var drag = DragWatcher(
        windowAt: { [weak self] p in self?.dragWindow(at: p) },
        emit: { [weak self] e in self?.handle(e) })

    init(service: PlacementService) { self.service = service }

    // MARK: - modes

    public var table: WindowModeTable { override ?? service.configuration.windowModes }

    /// The mode of each monitor in zonepad's order (menu icon, `zonepad mode status`).
    public func modes() -> [WindowMode] { table.modes(for: service.orderedDisplays().map(\.id)) }

    /// §23.4: listen to the mouse only while a connected monitor is magnet or locked.
    public var needsMouse: Bool { table.needsMouse(displayUUIDs: service.displays.displays().map(\.id)) }

    /// The display holding the centre of `frame` (zonepad's order) and its mode.
    func display(of frame: Rect) -> (index: Int, info: DisplayInfo, mode: WindowMode)? {
        let ordered = service.orderedDisplays()
        guard let i = MonitorOrdering.index(containing: (frame.midX, frame.midY), in: ordered) else { return nil }
        return (i, ordered[i - 1], table.mode(for: ordered[i - 1].id))
    }

    /// `zonepad mode <m> [--monitor n]` and the menu. nil = applied; else the error message.
    @discardableResult
    public func setMode(_ mode: WindowMode, monitor: Int?) -> String? {
        var t = table
        if let monitor {
            let ordered = service.orderedDisplays()
            guard monitor >= 1, monitor <= ordered.count else { return "no monitor \(monitor) (monitors 1–\(ordered.count))" }
            t.set(mode, display: ordered[monitor - 1].id)
        } else {
            t.set(mode, display: nil)
        }
        override = t
        apply()
        return nil
    }

    /// §23.1 `[keys] mode_cycle`: every monitor to the next mode, with a short HUD where the focused window is.
    public func cycle() {
        override = table.cycled()
        apply()
        showHUD(Self.hudText(table.defaultMode), lock: false)
    }

    public static func hudText(_ mode: WindowMode) -> String { "Mode: \(mode.title)" }

    /// The configuration changed: an override stays (it beats the file until the app restarts).
    public func configurationChanged() { apply() }

    /// §23.1: a monitor that becomes locked locks the windows zonepad placed on it at their frame now; a monitor that
    /// leaves the locked mode forgets its locks. Detached monitors and quit apps drop theirs (§23.3).
    public func apply() {
        let displays = service.orderedDisplays()
        let ids = displays.map(\.id)
        locks.prune(connected: Set(ids), isRunning: isRunning)
        var unlockedDisplays: Set<String> = []
        var newlyLocked: Set<String> = []
        for id in ids {
            let mode = table.mode(for: id)
            if mode != .locked { unlockedDisplays.insert(id) } else if applied[id] != .locked { newlyLocked.insert(id) }
            applied[id] = mode
        }
        locks.removeAll(displays: unlockedDisplays)
        if !newlyLocked.isEmpty { lockPlacedWindows(on: newlyLocked, displays: displays) }
        syncWatches()
        onChange?()
    }

    /// Whether a process still runs (tests replace it).
    public var isRunning: (Int32) -> Bool = { kill($0, 0) == 0 || errno == EPERM }

    private func lockPlacedWindows(on ids: Set<String>, displays: [DisplayInfo]) {
        let windows = service.accessibility.visibleWindows()
        for pin in service.pins.pins(windows: windows, excludingPid: nil, excludingFrame: nil, isMoving: service.mover.isMoving) {
            guard let i = MonitorOrdering.index(containing: (pin.frame.midX, pin.frame.midY), in: displays),
                  ids.contains(displays[i - 1].id) else { continue }
            locks.lock(pid: pin.pid, frame: pin.frame, display: displays[i - 1].id)
        }
    }

    // MARK: - locks

    /// The lock frame of `window` now at `frame` (a placement records it as the landing's `lockedFrom`).
    func lockFrame(pid: Int32, near frame: Rect) -> Rect? { locks.lock(pid: pid, near: frame)?.frame }

    /// A landing ended (§16.21): on a locked monitor the window is locked at the frame it reached (its old lock
    /// replaced — a keyboard placement or a §16.23 swap moves a locked window and keeps it locked there); elsewhere its
    /// old lock goes. `frame` nil = it did not land (`gone` = the window closed).
    func landingEnded(window: WindowPort, lockedFrom: Rect?, frame: Rect?, gone: Bool) {
        if gone {
            if let lf = lockedFrom { locks.remove(pid: window.pid, near: lf) }
            unwatch(window)
            return
        }
        guard let frame else { return }
        if let d = display(of: frame), d.mode == .locked {
            locks.lock(pid: window.pid, frame: frame, display: d.info.id, replacing: lockedFrom)
            watch(window, frame: frame)
        } else if let lf = lockedFrom {
            locks.remove(pid: window.pid, near: lf)
            unwatch(window)
        }
    }

    /// 「이 창 고정 풀기」 / `zonepad unlock` / `[keys] unlock`: false = the window was not locked.
    @discardableResult
    public func unlock(_ window: WindowPort?) -> Bool {
        guard let window, let f = window.frame else { return false }
        let watched = watches.first { $0.window.isSameWindow(as: window) }
        let removed = locks.remove(pid: window.pid, near: watched?.frame ?? f) || locks.remove(pid: window.pid, near: f)
        unwatch(window)
        return removed
    }

    /// An app quit (§23.3): its locks go.
    public func appTerminated(pid: Int32) {
        locks.removeAll(pid: pid)
        syncWatches()
    }

    /// Monitors were attached or detached: a detached monitor's locks go; the mouse may be needed or not any more.
    public func displaysChanged() { apply() }

    /// Locks as pins (§23.3: a locked window holds its zone even with pinning off); `excluding` = the moving window.
    func lockPins(excludingPid: Int32?, excludingFrame: Rect?) -> [PinStore.Pin] {
        locks.locks.compactMap { l in
            if let p = excludingPid, let f = excludingFrame, l.pid == p, PinStore.near(l.frame, f) { return nil }
            return PinStore.Pin(pid: l.pid, frame: l.frame)
        }
    }

    // MARK: - AX watches (§23.3 app-driven changes)

    private func watch(_ window: WindowPort, frame: Rect) {
        if let w = watches.first(where: { $0.window.isSameWindow(as: window) }) { w.frame = frame; return }
        let w = Watch(window: window, frame: frame)
        w.token = watcher?.watch(window, onChange: { [weak self, weak w] in
            guard let self, let w else { return }
            self.windowChanged(w)
        }, onDestroyed: { [weak self, weak w] in
            guard let self, let w else { return }
            self.locks.remove(pid: w.window.pid, near: w.frame)
            self.watches.removeAll { $0 === w }
        })
        watches.append(w)
    }

    private func unwatch(_ window: WindowPort) { watches.removeAll { $0.window.isSameWindow(as: window) } }

    /// Watches for every lock (after a restart or a mode change), and none for a lock that went.
    private func syncWatches() {
        watches.removeAll { w in locks.lock(pid: w.window.pid, near: w.frame) == nil }
        let missing = locks.locks.filter { l in !watches.contains { $0.window.pid == l.pid && PinStore.near($0.frame, l.frame) } }
        guard !missing.isEmpty, service.accessibility.isTrusted() else { return }
        let windows = service.accessibility.visibleWindows()
        for l in missing {
            guard let snap = windows.first(where: { $0.pid == l.pid && PinStore.near($0.frame, l.frame) }),
                  let window = service.accessibility.window(for: snap) else { continue }
            watch(window, frame: l.frame)
        }
    }

    /// AX says a locked window moved or resized: the user's drag is handled at its release; zonepad's own landing is
    /// not a change; anything else is checked shortly after (one check per burst of notifications).
    func windowChanged(_ w: Watch) {
        drag.windowChanged(w.window)
        if drag.pressedWindow?.window.isSameWindow(as: w.window) == true { return }
        guard !w.checkPending else { return }
        w.checkPending = true
        service.schedule(Self.lockCheckDelay) { [weak self, weak w] in
            guard let self, let w else { return }
            w.checkPending = false
            self.check(w)
        }
    }

    private func check(_ w: Watch) {
        guard watches.contains(where: { $0 === w }), !service.isLanding(w.window),
              drag.pressedWindow?.window.isSameWindow(as: w.window) != true else { return }
        guard let f = w.window.frame else { return }
        // §23.3 허용: full screen (it comes back to the locked frame when it leaves), minimize, another Space
        if PinStore.near(f, w.frame) || w.window.isFullScreen { return }
        guard w.budget.allow(at: now()) else {
            // §23.3 다투기 방지: the app keeps moving it — release instead of fighting
            locks.remove(pid: w.window.pid, near: w.frame)
            watches.removeAll { $0 === w }
            service.log?.warn(.ze305, service.logFields(w.window.pid, placement: nil)
                                + [("locked", AppLog.frame(w.frame)), ("actual", AppLog.frame(f)),
                                   ("reverts", String(RevertBudget.maxReverts))])
            onChange?()
            return
        }
        service.restore(w.window, to: w.frame, lockedFrom: w.frame)
    }

    // MARK: - drags (§23.2 · §23.3)

    /// A press at `p`: the front-most window there, when zonepad placed it on a magnet monitor (a pin) or it is locked.
    func dragWindow(at p: Point) -> DragWindow? {
        guard active == nil else { return nil }
        let snapshots = service.accessibility.visibleWindows()
        guard let snap = snapshots.first(where: { $0.frame.contains(x: p.x, y: p.y) }),
              let d = display(of: snap.frame) else { return nil }
        let managed: Bool
        switch d.mode {
        case .normal: managed = false
        case .magnet: managed = service.pins.pinnedFrame(pid: snap.pid, near: snap.frame) != nil
        case .locked: managed = locks.lock(pid: snap.pid, near: snap.frame) != nil
        }
        guard managed, let window = service.accessibility.window(for: snap) else { return nil }
        return DragWindow(window: window, startFrame: snap.frame)
    }

    func handle(_ event: DragEvent) {
        switch event {
        case .began(let w):
            guard let d = display(of: w.startFrame) else { return }
            switch d.mode {
            case .normal: active = nil
            case .magnet: active = .magnet(w, hit: nil)
            case .locked:
                guard let lock = locks.lock(pid: w.window.pid, near: w.startFrame) else { active = nil; return }
                active = .locked(w, frame: lock.frame)
                if overlayAvailable() {  // §23.3: 「고정됨」 while it is dragged
                    overlay?.show(.hud(display: d.info, text: Self.lockedHUDText, lock: true))
                    overlayShown = true
                }
            }
        case .moved(_, let cursor):
            guard case .magnet(let w, let old)? = active else { return }
            let hit = magnetHit(cursor)
            guard hit != old else { return }
            active = .magnet(w, hit: hit)
            showPreview(hit)
        case .ended(_, let cursor, let shift):
            let ended = active
            active = nil
            hideOverlay()
            switch ended {
            case .magnet(let w, _)?: dropMagnet(w, cursor: cursor, shift: shift)
            case .locked(let w, let frame)?: service.restore(w.window, to: frame, lockedFrom: frame)  // §23.3 되돌림
            case nil: break
            }
        }
    }

    public static let lockedHUDText = "Locked"

    /// §23.2: the zones under the cursor on a magnet monitor with a base split (the last split placed there).
    func magnetHit(_ cursor: Point) -> MagnetHit? {
        let displays = service.orderedDisplays()
        var grids: [String: PresetGrid] = [:]
        for d in displays where table.mode(for: d.id) == .magnet {
            if let key = service.recent.preset(forDisplay: d.id), let g = service.configuration.presets[key] { grids[d.id] = g }
        }
        return MagnetMath.hit(cursor: cursor, displays: displays, basePresets: grids, gap: service.configuration.gap)
    }

    private func dropMagnet(_ w: DragWindow, cursor: Point, shift: Bool) {
        guard !shift, let now = w.window.frame else { return }  // §23.2: shift = this one drop is free
        let s = w.startFrame
        let resized = abs(now.width - s.width) > Self.resizeTolerance || abs(now.height - s.height) > Self.resizeTolerance
        if resized {
            // §23.2 크기 조절: edges within 20 pt of a zone edge of the base split move onto it
            guard let d = display(of: now), d.mode == .magnet, let key = service.recent.preset(forDisplay: d.info.id),
                  let grid = service.configuration.presets[key] else { return }
            let snapped = MagnetMath.snapEdges(frame: now, grid: grid, usable: d.info.visibleFrame, gap: service.configuration.gap)
            if snapped != now { service.restore(w.window, to: snapped, lockedFrom: nil) }
            return
        }
        guard let hit = magnetHit(cursor), let key = service.recent.preset(forDisplay: hit.displayID) else { return }
        _ = service.place(ZoneAddress(monitor: .index(hit.displayIndex), preset: key, zones: hit.zones), window: w.window)
    }

    // MARK: - overlay

    private func showPreview(_ hit: MagnetHit?) {
        guard let hit, overlayAvailable(), let key = service.recent.preset(forDisplay: hit.displayID),
              let grid = service.configuration.presets[key],
              let display = service.orderedDisplays().first(where: { $0.id == hit.displayID }) else {
            hideOverlay(); return
        }
        var frames: [Int: Rect] = [:]
        for z in grid.zones {
            if let c = grid.cells(of: z) {
                frames[z] = LayoutEngine.frame(for: c, in: grid, usable: display.visibleFrame, gap: service.configuration.gap)
            }
        }
        overlay?.show(.zones(display: display, grid: grid, frames: frames, lit: hit.zones, pending: [], rejected: []))
        overlayShown = true
    }

    /// Hides what this service showed — never a key session's overlay that took over meanwhile.
    private func hideOverlay() {
        guard overlayShown else { return }
        overlayShown = false
        if overlayAvailable() { overlay?.hide() }
    }

    private func showHUD(_ text: String, lock: Bool) {
        guard overlayAvailable(), let overlay else { return }
        let ordered = service.orderedDisplays()
        let frame = service.accessibility.isTrusted() ? service.accessibility.focusedWindow()?.frame : nil
        let display = frame.flatMap { f in MonitorOrdering.index(containing: (f.midX, f.midY), in: ordered).map { ordered[$0 - 1] } }
            ?? ordered.first
        guard let display else { return }
        overlay.show(.hud(display: display, text: text, lock: lock))
        overlayShown = true
        hudSerial += 1
        let serial = hudSerial
        service.schedule(Self.hudSeconds) { [weak self] in
            guard let self, self.hudSerial == serial, self.active == nil else { return }
            self.hideOverlay()
        }
    }
}
