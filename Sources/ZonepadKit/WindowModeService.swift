import AppKit
import Foundation
import ZonepadCore

/// §23 ZP-80–83: the window mode (§23.6 ZP-99: one for every monitor) — normal (free), magnet (a dropped placed window snaps to the zones of the
/// monitor's base split) and locked (a placed window goes back to the frame it was placed at). Owned by
/// `PlacementService` (`service.modes`). Main thread only.
///
/// - The modes: `[window_mode]` from the configuration, unless the menu, the CLI or `[keys] mode_cycle` set them
///   (`modeStore` = `modes.json`, kept across restarts until set back to the configuration's or `zonepad mode --reset`).
/// - Managed windows: only windows zonepad placed (a `PinStore` record, or a lock) — others are free in every mode.
/// - The mouse: `drag` turns the listen-only tap's events into drags; the app turns that tap on only while a monitor
///   is magnet or locked (`needsMouse`, §23.4).
/// - Locked windows are watched through AX (`watcher`). §23.7 ZP-101: frame changes from outside zonepad (the mouse,
///   macOS's own tiling, the app) are gathered into one change burst — it ends `burstQuietMs` after its last change
///   (at most `burstCapMs` after its first), never while the mouse button is down; then the frame is read from the
///   OS once and a window off its lock goes back once. More than `RevertBudget.maxReverts` charged bursts in 10 s
///   release the lock (ZE305). Only the app's own changes are charged: never a change while the mouse button is down
///   (the user's), a monitor change (the lock moves with its monitor), another Space / minimize, or the user's own
///   placement still landing. A restore's own AX notifications (its echo) open no burst.
/// - Magnet drops wait the same way for the dropped window's frame to settle (macOS's tile), then snap once.
public final class WindowModeService {
    unowned let service: PlacementService
    /// §23.3: the lock records (`locks.json` in the app; memory only by default). A failed write is logged (ZE405).
    public var locks = LockStore() {
        didSet { locks.onSave = { [weak self] in self?.reportStoreProblems() } }
    }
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
    /// §23.1: the modes set by the menu, the CLI and `mode_cycle` (`modes.json` in the app; memory only by default).
    public var modeStore = WindowModeStore()
    /// The left button is down now — the OS's own state (DIRECTIVES §7 ①); the app sets `systemMouseButtonDown`, the
    /// default (no button) keeps tests independent of the machine's mouse.
    public var mouseButtonDown: () -> Bool = { false }
    /// AppKit's button state: no permission (DIRECTIVES §2 — never an Input Monitoring prompt, unlike the CG event
    /// source's state queries).
    public static let systemMouseButtonDown: () -> Bool = { NSEvent.pressedMouseButtons & 1 != 0 }
    /// §23.3: the displays as the window server has them now (the app: `SystemDisplays.liveDisplays`, read through CG,
    /// never AppKit's cached list); nil = `service.displays`.
    public var liveDisplays: (() -> [DisplayInfo])?
    /// The saved mode; nil = the configuration's `[window_mode] default`.
    public var override: WindowMode? { modeStore.mode }
    /// Where the modes come from (`zonepad mode status`, doctor): `config` or `saved`.
    public var source: String { override == nil ? "config" : "saved" }

    /// §23.3: an app's own frame change is checked this long after its AX notification (well inside 1 s).
    static let lockCheckDelay = 0.3
    /// §23.1: how long the `mode_cycle` HUD stays.
    static let hudSeconds = 0.9
    /// A drag whose size changed more than this on a side is a resize (§23.2), else a move.
    static let resizeTolerance = 2.0
    /// A press this close outside a window's frame grabs its edge (macOS's resize area) or its title bar edge.
    static let grabMargin = 8.0
    /// After a launch, the first lock scan (locks whose window no longer exists go) waits this long for apps to settle.
    static let startupScanDelay = 3.0
    /// After a monitor change, AX changes in this time are the system's (windows moved along with their monitor).
    static let reconfigureHold = 1.0
    /// A change this soon after a release is still the user's (the window server's last frame of the drag).
    static let releaseGraceMs: Millis = 500
    /// §23.7 ZP-101: a change burst ends this long after its last frame change …
    static let burstQuietMs: Millis = 250
    /// … or this long after its first (a window that never settles is still checked).
    static let burstCapMs: Millis = 1500

    /// One locked window watched through AX.
    final class Watch {
        let window: WindowPort
        var frame: Rect
        var token: AnyObject?
        var budget = RevertBudget()
        var checkPending = false
        /// The next check is not the app's doing (mouse down, monitor change, back from another Space): no budget.
        var uncharged = false
        /// Off screen at the last check (another Space, minimized, hidden): allowed; checked again on return.
        var away = false
        /// Paired by the restart scan from a full-screen window (a guess: pid + display, DIRECTIVES §7 ①). Confirmed
        /// when the window leaves full screen onto its lock; anywhere else the guess was wrong and the lock goes.
        var inferred = false
        /// §23.7: the open change burst — when it began (nil = none open) and the serial of its latest change.
        var burstStart: Millis?
        var burstSerial = 0
        /// An echo ignored while a restore landed was off the lock (the window moved under it): looked at again when
        /// that restore ends (`landingEnded`).
        var echoOffLock = false
        init(window: WindowPort, frame: Rect) { self.window = window; self.frame = frame }
    }
    private(set) var watches: [Watch] = []
    /// The mode of each display when the modes were last applied (a change to locked locks the placed windows).
    private var applied: [String: WindowMode] = [:]

    /// The drag in progress: what it does on release, and the zones it shows.
    private enum ActiveDrag {
        case magnet(DragWindow, hit: MagnetHit?)
        case locked(DragWindow, frame: Rect)
        var window: DragWindow {
            switch self {
            case .magnet(let w, _), .locked(let w, _): return w
            }
        }
        var mode: WindowMode {
            switch self {
            case .magnet: return .magnet
            case .locked: return .locked
            }
        }
    }
    private var active: ActiveDrag?
    private var overlayShown = false
    private var hudSerial = 0
    /// The first lock scan after the launch has not run yet (it waits for Accessibility).
    private var startupScanPending = false
    /// A monitor change is settling (`reconfigureHold`).
    private var holding = false
    private var holdSerial = 0
    /// A poll for a release the tap may have lost is scheduled.
    private var releasePollPending = false
    private var lastRelease: Millis?
    /// §23.7: the magnet drop waiting for its window to settle (a newer drop or a new press drops it).
    private var dropSerial = 0
    /// ZE404 / ZE405 lines already written (once each).
    private var loggedProblems: Set<String> = []

    /// §23.2: mouse events → drags of managed windows; every release checks the changes made while it was down.
    public private(set) lazy var drag: DragWatcher = {
        let d = DragWatcher(windowAt: { [weak self] p in self?.dragWindow(at: p) }, emit: { [weak self] e in self?.handle(e) })
        d.onRelease = { [weak self] in self?.released() }
        return d
    }()

    init(service: PlacementService) {
        self.service = service
        locks.onSave = { [weak self] in self?.reportStoreProblems() }
    }

    // MARK: - modes

    /// §23.6 ZP-99: one mode for every monitor — the saved one, else config.toml's `[window_mode] default`.
    public var mode: WindowMode { override ?? service.configuration.windowMode }

    /// §23.4: listen to the mouse only while the mode is magnet or locked.
    public var needsMouse: Bool { mode != .normal }

    /// The display holding the centre of `frame` (zonepad's order) and the mode.
    func display(of frame: Rect) -> (index: Int, info: DisplayInfo, mode: WindowMode)? {
        let ordered = service.orderedDisplays()
        guard let i = MonitorOrdering.index(containing: (frame.midX, frame.midY), in: ordered) else { return nil }
        return (i, ordered[i - 1], mode)
    }

    /// `zonepad mode <m>` and the menu: every monitor.
    public func setMode(_ mode: WindowMode) {
        save(mode)
    }

    /// §23.1 `[keys] mode_cycle`: the next mode, with a short HUD where the focused window is.
    public func cycle() {
        save(mode.next)
        showHUD(Self.hudText(mode), lock: false)
    }

    /// `zonepad mode --reset`: the saved mode goes; `[window_mode] default` from config.toml applies again.
    public func resetModes() {
        modeStore.set(nil)
        reportStoreProblems()
        apply()
    }

    /// §24: the settings window saved `[window_mode] default` — the saved (menu / CLI) mode goes, config.toml rules.
    /// Returns how to put it back (the window's undo); nil = none was saved.
    public func dropSaved() -> (() -> Void)? {
        guard let saved = modeStore.mode else { return nil }
        resetModes()
        return { [weak self] in
            guard let self else { return }
            self.modeStore.set(saved)
            self.reportStoreProblems()
            self.apply()
        }
    }

    /// Saved until changed or reset; the configuration's own mode is not saved (config.toml rules again).
    private func save(_ m: WindowMode) {
        modeStore.set(m == service.configuration.windowMode ? nil : m)
        reportStoreProblems()
        apply()
    }

    public static func hudText(_ mode: WindowMode) -> String { L10n.t("menu.modeLine", mode.title) }

    /// The configuration changed: saved modes stay (they beat the file until set back or reset).
    public func configurationChanged() { apply() }

    /// At launch (§23.3): the saved modes and the locks as they were — a restart keeps both. Locks whose window no
    /// longer exists go at the first window scan, `startupScanDelay` later (or once Accessibility is granted).
    public func start() {
        startupScanPending = true
        apply()
        service.schedule(Self.startupScanDelay) { [weak self] in self?.startupScan() }
    }

    private func startupScan() {
        guard startupScanPending, service.accessibility.isTrusted() else { return }
        startupScanPending = false
        let all = service.accessibility.allWindows()  // other Spaces, minimized and hidden windows too
        let unmatched = locks.locks.filter { l in !all.contains { $0.pid == l.pid && PinStore.near($0.frame, l.frame) } }
        // §23.3 허용: a window in native full screen covers its display, not its lock. Its lock stays when that app has
        // a display-sized window on the lock's display — the window list alone decides (AX rarely reaches another
        // Space); a lock with no such window on its own display was a window closed while zonepad was off.
        let displays = liveDisplays?() ?? service.displays.displays()
        var groups: [String: (locks: [LockStore.Lock], windows: [WindowSnapshot])] = [:]
        for snap in all {
            guard let d = displays.first(where: { PinStore.near($0.frame, snap.frame) }) else { continue }
            groups["\(snap.pid) \(d.id)", default: ([], [])].windows.append(snap)
        }
        for l in unmatched { groups["\(l.pid) \(l.display)", default: ([], [])].locks.append(l) }
        locks.remove { l in unmatched.contains(l) && (groups["\(l.pid) \(l.display)"]?.windows.isEmpty ?? true) }
        // Watched only one-to-one (one such lock, one such window of that app on that display) and when AX reaches it
        // and says full screen — never a window of the same app that zonepad did not place (§23.1, DIRECTIVES §7 ①).
        // Otherwise the lock waits without a watch until its window is on screen at its frame (`syncWatches`).
        for g in groups.values where g.locks.count == 1 && g.windows.count == 1 {
            guard let window = service.accessibility.window(for: g.windows[0]), window.isFullScreen,
                  !watches.contains(where: { $0.window.isSameWindow(as: window) }) else { continue }
            watch(window, frame: g.locks[0].frame)
            watches.first { $0.window.isSameWindow(as: window) }?.inferred = true
        }
        reportStoreProblems()
        syncWatches()
        onChange?()
    }

    /// Accessibility came (or went): the locks get their AX watches, and the first scan runs if it waited.
    public func permissionChanged() {
        guard service.accessibility.isTrusted() else { return }
        if startupScanPending { startupScan() } else { syncWatches() }
    }

    /// §23.1: a monitor that becomes locked locks the windows zonepad placed on it at their frame now; a monitor that
    /// leaves the locked mode forgets its locks. Detached monitors and quit apps drop theirs (§23.3).
    public func apply() {
        let displays = service.orderedDisplays()
        let ids = displays.map(\.id)
        locks.prune(connected: Set(ids), isRunning: isRunning)
        moveWatches(locks.reproject(displays: displays))
        var unlockedDisplays: Set<String> = []
        var newlyLocked: Set<String> = []
        for id in ids {
            let mode = self.mode
            if mode != .locked { unlockedDisplays.insert(id) } else if applied[id] != .locked { newlyLocked.insert(id) }
            applied[id] = mode
        }
        locks.removeAll(displays: unlockedDisplays)
        if !newlyLocked.isEmpty { lockPlacedWindows(on: newlyLocked, displays: displays) }
        if let a = active, display(of: a.window.startFrame)?.mode != a.mode {
            drag.reset()  // its monitor left the drag's mode: no drop, no revert
            cancelDrag()
        }
        syncWatches()
        reportStoreProblems()
        onChange?()
    }

    /// Whether a process still runs (tests replace it).
    public var isRunning: (Int32) -> Bool = { kill($0, 0) == 0 || errno == EPERM }

    private func lockPlacedWindows(on ids: Set<String>, displays: [DisplayInfo]) {
        let windows = service.accessibility.visibleWindows()
        for pin in service.pins.pins(windows: windows, excludingPid: nil, excludingFrame: nil, isMoving: service.mover.isMoving) {
            guard let i = MonitorOrdering.index(containing: (pin.frame.midX, pin.frame.midY), in: displays),
                  ids.contains(displays[i - 1].id) else { continue }
            locks.lock(pid: pin.pid, frame: pin.frame, display: displays[i - 1].id, visible: displays[i - 1].visibleFrame)
        }
    }

    // MARK: - locks

    /// The lock frame of `window` now at `frame` (a placement records it as the landing's `lockedFrom`): its watched
    /// lock — also when the app moved it off its lock — else a lock near `frame`.
    func lockFrame(of window: WindowPort, near frame: Rect) -> Rect? {
        if let w = watches.first(where: { $0.window.isSameWindow(as: window) }), locks.lock(pid: w.window.pid, near: w.frame) != nil {
            return w.frame
        }
        return locks.lock(pid: window.pid, near: frame)?.frame
    }

    /// A landing ended (§16.21): on a locked monitor the window is locked at the frame it reached (its old lock
    /// replaced — a keyboard placement or a §16.23 swap moves a locked window and keeps it locked there); elsewhere its
    /// old lock goes. `frame` nil = it did not land (`gone` = the window closed).
    /// A restore (`restoring`) never moves the lock: a frame the window could not leave (clamped by its monitor or its
    /// minimum size) is not adopted as its lock.
    func landingEnded(window: WindowPort, lockedFrom: Rect?, frame: Rect?, gone: Bool, restoring: Bool = false) {
        if gone {
            if let lf = lockedFrom { locks.remove(pid: window.pid, near: lf) }
            unwatch(window)
            return
        }
        guard let frame else { return }
        if restoring {
            // §23.7: changes while the restore landed were its echo (its verification answered them); one that moved
            // the window and a restore that still ended off its lock (it gave up against them) is a change from
            // outside — a new burst decides once. A window that never moved (it refuses the frame) is not fought again.
            if let w = watches.first(where: { $0.window.isSameWindow(as: window) }) {
                let moved = w.echoOffLock
                w.echoOffLock = false
                if moved, !PinStore.near(frame, w.frame) { noteChange(w) }
            }
            return
        }
        if let d = display(of: frame), d.mode == .locked {
            locks.lock(pid: window.pid, frame: frame, display: d.info.id, visible: d.info.visibleFrame, replacing: lockedFrom)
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

    /// Monitors were attached, detached, moved or changed resolution: a detached monitor's locks go, the others move
    /// with their monitor (§23.3); the mouse may be needed or not any more. AX changes in the next
    /// `reconfigureHold` are the system's: every locked window is checked once after it, at no budget.
    public func displaysChanged() {
        hold()
        apply()
    }

    /// A display reconfiguration begins (`CGDisplayRegisterReconfigurationCallback`, before macOS moves windows and
    /// before AppKit's screens notification): checks hold from now until `reconfigureHold` after the last change.
    public func displaysWillChange() { hold() }

    private func hold() {
        holdSerial += 1
        if !holding { trace("reconfigure-hold", pid: nil) }
        holding = true
        let serial = holdSerial
        service.schedule(Self.reconfigureHold) { [weak self] in
            guard let self, self.holdSerial == serial else { return }
            self.holding = false
            self.trace("reconfigure-end", pid: nil)
            for w in self.watches { w.uncharged = true; self.check(w, charge: false) }
        }
    }

    /// The active Space changed (§23.3 허용: another Space): watches for locked windows now reachable, and every locked
    /// window is checked against its lock at no budget (a window back from another Space is not an app's move).
    public func spaceChanged() {
        syncWatches()
        for w in watches { w.uncharged = true; scheduleCheck(w) }
    }

    /// The listen-only mouse tap stopped (no magnet / locked monitor, or no permission): a press it saw may never be
    /// released — the drag ends without a drop, its HUD / zone preview goes.
    public func mouseStopped() {
        drag.reset()
        cancelDrag()
        released()
    }

    /// The drag in progress is dropped (no drop, no revert); what it showed goes.
    public func cancelDrag() {
        active = nil
        hideOverlay()
    }

    /// Locks moved with their monitor: their watches follow, checked next at no budget.
    private func moveWatches(_ moved: [(pid: Int32, old: Rect, new: Rect)]) {
        for m in moved {
            for w in watches where w.window.pid == m.pid && PinStore.near(w.frame, m.old) {
                w.frame = m.new
                w.uncharged = true
            }
        }
    }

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
        // only the window on screen at the lock's frame (pid + frame, like `PinStore`) — a full-screen window is paired
        // in the restart scan alone (`startupScan`)
        for l in missing {
            guard let snap = windows.first(where: { $0.pid == l.pid && PinStore.near($0.frame, l.frame) }),
                  let window = service.accessibility.window(for: snap) else { continue }
            watch(window, frame: l.frame)
        }
    }

    /// AX says a locked window moved or resized: one more change of its burst (§23.7), checked when the burst ends.
    func windowChanged(_ w: Watch) {
        drag.windowChanged(w.window)
        if holding { w.uncharged = true }  // moved along with its monitor
        // §23.7: zonepad's own restore is landing — its frames are its echo, not a change from outside
        if service.isLanding(w.window), !service.isPlacing(w.window) {
            let f = w.window.frame
            if let f, !PinStore.near(f, w.frame) { w.echoOffLock = true }
            trace("echo", w, [("frame", AppLog.frame(f))])
            return
        }
        trace("change", w, [("frame", AppLog.frame(w.window.frame)), ("mouse", mouseIsDown ? "down" : "up")])
        noteChange(w)
    }

    /// §23.7: `w`'s burst gets a change now — it ends `burstQuietMs` after the last one, at most `burstCapMs` after the
    /// first; then `check` reads the frame from the OS once.
    private func noteChange(_ w: Watch) {
        let t = now()
        if w.burstStart == nil { w.burstStart = t }
        w.burstSerial += 1
        let serial = w.burstSerial
        let left = Self.burstCapMs - (t - (w.burstStart ?? t))
        let delay = Double(max(0, min(Self.burstQuietMs, left))) / 1000
        service.schedule(delay) { [weak self, weak w] in
            guard let self, let w, w.burstSerial == serial else { return }
            w.burstStart = nil
            self.trace("burst-end", w, [])
            self.check(w, charge: true)  // never while the mouse is down: then it waits for the release (`released`)
        }
    }

    private func scheduleCheck(_ w: Watch) {
        guard !w.checkPending else { return }
        w.checkPending = true
        service.schedule(Self.lockCheckDelay) { [weak self, weak w] in
            guard let self, let w else { return }
            w.checkPending = false
            self.check(w, charge: true)
        }
    }

    /// The left button is down: a press the tap saw, or the OS's own state (a press from before the tap).
    private var mouseIsDown: Bool { drag.isMouseDown || mouseButtonDown() }

    /// §23.3: a locked window off its lock goes back — unless the change is allowed or not the app's own.
    /// `charge` = an app's change counts against the fight budget (ZE305).
    private func check(_ w: Watch, charge: Bool) {
        guard watches.contains(where: { $0 === w }) else { return }
        // never while the mouse button is down: the change is the user's, checked at the release
        if mouseIsDown { w.uncharged = true; pollRelease(); return }
        // a monitor change is settling: checked once it has (`displaysChanged`)
        if holding { w.uncharged = true; return }
        // the user's own placement of this window owns it (its landing moves the lock; DIRECTIVES §7 ②)
        guard !service.isPlacing(w.window), !service.isWaiting(w.window) else { return }
        // the lock's monitor as it is now (DIRECTIVES §7 ①): detached = the lock goes; moved = the lock moves along
        guard confirmDisplay(w) else { return }
        guard let f = w.window.frame else { return }
        var charged = charge && !w.uncharged && !recentlyReleased
        w.uncharged = false
        if PinStore.near(f, w.frame) { w.away = false; w.inferred = false; return }  // an inferred pairing confirmed
        // §23.3 허용: full screen (it comes back to the locked frame when it leaves)
        if w.window.isFullScreen { return }
        // §23.3 허용: another Space, minimized, hidden — checked again (at no budget) when it is back
        guard isOnScreen(w.window.pid, frame: f) else { w.away = true; return }
        if w.inferred {
            // out of full screen, not at the lock: the restart scan's guess was another window of the app (the locked
            // one closed while zonepad was off) — the OS frame wins: the lock goes, the window stays free (§23.1)
            locks.remove(pid: w.window.pid, near: w.frame)
            watches.removeAll { $0 === w }
            onChange?()
            return
        }
        if w.away { w.away = false; charged = false }
        if charged, !w.budget.allow(at: now()) {
            trace("ze305", w, [("actual", AppLog.frame(f))])
            // §23.3 다투기 방지: the app keeps moving it — release instead of fighting
            locks.remove(pid: w.window.pid, near: w.frame)
            watches.removeAll { $0 === w }
            service.log?.warn(.ze305, service.logFields(w.window.pid, placement: nil)
                                + [("locked", AppLog.frame(w.frame)), ("actual", AppLog.frame(f)),
                                   ("reverts", String(RevertBudget.maxReverts))])
            onChange?()
            return
        }
        settledOffLock(w, frame: f, charged: charged)
    }

    /// §23.7: a locked window settled off its lock (once per burst). The rule's open choice — go back (권고: locked =
    /// 「마우스로 창 이동 불가」, the default) or keep the frame macOS gave it as the new lock (`[window_mode]
    /// locked_accepts_os_tile`, a user decision still pending) — switches here and nowhere else. For now: go back.
    private func settledOffLock(_ w: Watch, frame f: Rect, charged: Bool) {
        trace("restore", w, [("lock", AppLog.frame(w.frame)), ("actual", AppLog.frame(f)), ("charged", charged ? "yes" : "no")])
        service.restore(w.window, to: w.frame, lockedFrom: w.frame)  // ends its landings / animation first (DIRECTIVES §7 ②)
    }

    private var recentlyReleased: Bool { lastRelease.map { now() - $0 < Self.releaseGraceMs } ?? false }

    /// The window is on the screen now (the on-screen window list, not AX: AX keeps the frame of a window on another
    /// Space or minimized).
    private func isOnScreen(_ pid: Int32, frame: Rect) -> Bool {
        service.accessibility.visibleWindows().contains { $0.pid == pid && PinStore.near($0.frame, frame) }
    }

    /// The lock of `w` against the displays as they are now: false = its monitor is gone (its locks go) or the lock
    /// went. A monitor that moved or changed resolution moves its locks (`LockStore.reproject`).
    private func confirmDisplay(_ w: Watch) -> Bool {
        guard let lock = locks.lock(pid: w.window.pid, near: w.frame) else {
            watches.removeAll { $0 === w }
            return false
        }
        let connected = liveDisplays?() ?? service.displays.displays()
        guard connected.contains(where: { $0.id == lock.display }) else {
            locks.removeAll(displays: [lock.display])
            reportStoreProblems()
            syncWatches()
            onChange?()
            return false
        }
        moveWatches(locks.reproject(displays: connected))
        return true
    }

    /// Every release: the locked windows changed while the button was down get a burst from now (§23.7: macOS may
    /// still be applying its tile), checked when it settles — at no budget (`uncharged`).
    private func released() {
        lastRelease = now()
        for w in watches where w.uncharged {
            w.burstStart = nil  // the cap counts from the release
            noteChange(w)
        }
    }

    /// Changes wait for the release. When the OS says the button is up but no release came (the tap lost it), the
    /// press is forgotten after `lockCheckDelay` and the changes are checked.
    private func pollRelease() {
        guard !releasePollPending else { return }
        releasePollPending = true
        service.schedule(Self.lockCheckDelay) { [weak self] in
            guard let self else { return }
            self.releasePollPending = false
            if self.mouseButtonDown() { self.pollRelease(); return }
            if self.drag.isMouseDown { self.drag.reset(); self.cancelDrag() }
            self.released()
        }
    }

    /// ZE404 (a state file unreadable at launch, kept as `.corrupt`) and ZE405 (a state file could not be written),
    /// once each.
    private func reportStoreProblems() {
        guard let log = service.log else { return }
        for p in [locks.loadProblem, modeStore.loadProblem].compactMap({ $0 }) where loggedProblems.insert("load " + p).inserted {
            log.warn(.ze404, [("detail", p)])
        }
        for e in [locks.saveError, modeStore.saveError].compactMap({ $0 }) where loggedProblems.insert("save " + e).inserted {
            log.warn(.ze405, [("detail", e)])
        }
    }

    // MARK: - drags (§23.2 · §23.3)

    /// A press at `p`: the front-most window there, when zonepad placed it on a magnet monitor (a pin) or it is locked.
    /// A press up to `grabMargin` outside a window's frame (its resize area, its title bar's edge) counts as on it —
    /// unless another window strictly contains the point (that window gets the press).
    func dragWindow(at p: Point) -> DragWindow? {
        guard active == nil else { return nil }
        let snapshots = service.accessibility.visibleWindows()
        let m = Self.grabMargin
        // the window strictly under the point first; the margin only where no window strictly contains it
        let strict = snapshots.first { $0.frame.contains(x: p.x, y: p.y) }
        guard let snap = strict ?? snapshots.first(where: { s in
                  p.x >= s.frame.minX - m && p.x < s.frame.maxX + m && p.y >= s.frame.minY - m && p.y < s.frame.maxY + m
              }),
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
            case .magnet(let w, _)?: dropWhenSettled(w, cursor: cursor, shift: shift)
            case .locked(let w, let frame)?:
                // §23.3 되돌림, §23.7: once the frames after the release settle (macOS's tile), not against each of them
                if let watch = watches.first(where: { $0.window.isSameWindow(as: w.window) }) {
                    watch.uncharged = true  // `released` (right after) opens its burst from the release
                } else {
                    service.restore(w.window, to: frame, lockedFrom: frame)  // not watched: at once, as before
                }
            case nil: break
            }
        }
    }

    public static var lockedHUDText: String { L10n.t("overlay.lockedHUD") }

    /// §23.2: the zones under the cursor on a magnet monitor with a base split (the last split placed there).
    func magnetHit(_ cursor: Point) -> MagnetHit? {
        let displays = service.orderedDisplays()
        var grids: [String: PresetGrid] = [:]
        for d in displays where mode == .magnet {
            if let key = service.recent.preset(forDisplay: d.id), let g = service.configuration.presets[key] { grids[d.id] = g }
        }
        return MagnetMath.hit(cursor: cursor, displays: displays, basePresets: grids, gap: service.configuration.gap)
    }

    /// §23.7: the dropped window's frame is read every `burstQuietMs` until two reads agree (at most `burstCapMs`) —
    /// macOS's tile lands first — then the drop snaps once. A new press or a placement of the window drops the wait.
    private func dropWhenSettled(_ w: DragWindow, cursor: Point, shift: Bool) {
        guard !shift else { return }  // §23.2: shift = this one drop is free
        dropSerial += 1
        let serial = dropSerial, start = now()
        let released = w.window.frame  // the user's gesture (move or resize) is the frame at the release, not macOS's tile
        var last = released
        func poll() {
            service.schedule(Double(Self.burstQuietMs) / 1000) { [weak self] in
                guard let self, self.dropSerial == serial else { return }
                guard !self.mouseIsDown, !self.service.isPlacing(w.window) else { return }  // the user has it again
                let f = w.window.frame
                if f != last, self.now() - start < Self.burstCapMs { last = f; poll(); return }
                self.dropMagnet(w, cursor: cursor, shift: false, releasedFrame: released)
            }
        }
        poll()
    }

    private func dropMagnet(_ w: DragWindow, cursor: Point, shift: Bool, releasedFrame: Rect?) {
        guard !shift, let now = w.window.frame else { return }  // §23.2: shift = this one drop is free
        let s = w.startFrame, g = releasedFrame ?? now
        let resized = abs(g.width - s.width) > Self.resizeTolerance || abs(g.height - s.height) > Self.resizeTolerance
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

    // MARK: - trace (§23.7)

    /// `[trace] lock` lines in the app log at debug level (`[debug] log_level = "debug"`): pid · app · frames — never
    /// a window title.
    private func trace(_ event: String, _ w: Watch, _ fields: [(String, String)]) {
        trace(event, pid: w.window.pid, fields)
    }

    private func trace(_ event: String, pid: Int32?, _ fields: [(String, String)] = []) {
        guard let log = service.log, log.level >= .debug else { return }
        let who = pid.map { service.logFields($0, placement: nil) } ?? []
        log.log(.debug, nil, [("trace", "lock"), ("event", event)] + who + fields)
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
