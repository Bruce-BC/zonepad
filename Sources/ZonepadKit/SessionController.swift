import CoreGraphics
import Foundation
import ZonepadCore

/// Thread-safe display count read by `handle()` off the main thread (nil = not cached).
public final class DisplayCountCache: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Int?
    public init() {}
    public var value: Int? {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}

/// What the effect side knows about the running session, read by `handle()` on the input thread (spec §16).
/// The effect side writes it: the current monitor once the target is captured at `.beginSession` (and again
/// after an in-session focus move), the recent presets (§16.9) and the favourites (§16.3) at capture and after
/// each placement (favourites also when a configuration takes effect), the locked zones (§16.6) whenever a
/// zone screen is shown.
public final class SessionContextCache: @unchecked Sendable {
    public struct Values: Equatable, Sendable {
        /// 1-based index of the monitor holding the captured window; nil before capture or without a window.
        public var currentMonitor: Int?
        public var recentPresets: [Int: PresetKey] = [:]
        public var lastPreset: PresetKey?
        /// Favourites in cycle order; with pinning on, those covering a locked zone are left out.
        public var favorites: [ZoneAddress] = []
        /// Zones of the zone screen shown last that a pinned window covers under `on_occupied = block`; [] when pinning
        /// is off.
        public var locked: Set<Int> = []
        /// §16.23: the same zones under `swap` / `overlap` (placed into; after the free zones in the tab cycle).
        public var occupied: Set<Int> = []
        /// §16.12: the monitor the first tab on the numbers jumps to (wildcard on, read after the capture); nil = none.
        public var wildcardMonitor: Int?
        /// §16.12 / §16.13: orientation and frame of each monitor in the current order (1-based / index 0 = monitor 1).
        public var orientations: [Int: Orientation] = [:]
        public var monitorFrames: [Rect] = []
        /// §17.3: labelled windows of the shown picker; nil while no picker list is known.
        public var pickerWindowCount: Int?
        /// §17.8: zones of the zone screen shown last that windows placed earlier in the batch cover (their pins);
        /// [] outside a batch or with pinning off; the machine ignores it with `allow_same_zone`.
        public var batchCovered: Set<Int> = []
        /// §20.2: labels of the shown multi picker that cannot be picked (Mission Control thumbnails no window matched).
        public var pickerUnselectable: Set<Int> = []
        /// §16.22: monitors showing a full-screen app, read for the batch head under `target_fullscreen = "refuse"`.
        public var fullScreenMonitors: Set<Int> = []
        /// §16.18: display UUIDs in the current order, for the order editor.
        public var monitorIDs: [String] = []
        /// §21.3 (Task 9 fix round 3): a notice waits for an answer (`[keys] notice` on the monitor numbers).
        public var noticePending = false
        public init() {}
    }
    private let lock = NSLock()
    private var stored = Values()
    public init() {}
    public var value: Values {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
    /// Read-modify-write under one lock.
    public func update(_ body: (inout Values) -> Void) {
        lock.lock(); defer { lock.unlock() }
        body(&stored)
    }
    public func context(monitorCount: Int) -> InputContext {
        let v = value
        var c = InputContext(monitorCount: monitorCount, favorites: v.favorites, locked: v.locked,
                             currentMonitor: v.currentMonitor, recentPresets: v.recentPresets, lastPreset: v.lastPreset,
                             wildcardMonitor: v.wildcardMonitor, orientations: v.orientations, monitorFrames: v.monitorFrames,
                             pickerWindowCount: v.pickerWindowCount, batchCovered: v.batchCovered,
                             pickerUnselectable: v.pickerUnselectable)
        c.fullScreenMonitors = v.fullScreenMonitors
        c.monitorIDs = v.monitorIDs
        c.occupied = v.occupied
        c.noticePending = v.noticePending
        return c
    }
}

/// Runs the keyboard flow: `InputMachine` decides synchronously (swallow or pass), the resulting
/// effects (AX, overlay, beeps) run through `schedule` so an event-tap callback never blocks on them.
/// The target window is captured once per session, right after the first scene of `.beginSession`'s batch is
/// shown (§16.2: no AX call before the numbers are drawn), and changes only by an in-session focus move (§16.4).
/// A picker session (§17 ZP-40) captures nothing at its start: its target is the window picked (`.pickWindow`).
///
/// Threading: `handle`, `tick`, `reset` and `updateConfiguration` are confined to one thread (the tap
/// thread in the app); effect blocks run wherever `schedule` sends them (main in the app). `handle`
/// makes no AppKit/AX call when `displayCount` is cached.
public final class SessionController {
    public let service: PlacementService
    let overlay: OverlayPort
    let feedback: FeedbackPort
    let clock: () -> Millis

    /// Runs effect work in order; inline by default (tests), `DispatchQueue.main.async` in the app.
    public var schedule: (@escaping () -> Void) -> Void = { $0() }
    /// When set, `handle` reads the monitor count from here instead of querying `DisplayPort`.
    public let displayCount = DisplayCountCache()
    /// Session context `handle` passes to the machine; written on the effect side.
    public let context = SessionContextCache()
    /// Effect side (main in the app): runs each time a configuration takes effect, i.e. only while idle.
    public var configurationApplied: ((ZonepadConfiguration) -> Void)?
    /// Zone preview plate (§5.4 미리보기 판); nil = no plate (tests that do not look at it). Effect side.
    public var plate: PlatePort?
    /// macOS 「동작 줄이기」 for the plate (read at each use). Effect side.
    public var motion: MotionSettings = SystemMotionSettings()
    /// Effect side → input thread: runs a block where `handle` runs (inline by default, `tap.perform` in the
    /// app). Used when the effect side cannot carry a stage out, so the machine does not keep swallowing keys.
    public var performOnInputThread: (@escaping () -> Void) -> Void = { $0() }
    /// §17.4: icons, AX titles and previews for the window picker; nil = cards with the list's title or app name
    /// only (tests that do not look at them). Effect side.
    public var pickerSource: WindowPickerSourcePort?
    /// §17.3: how long the picker waits for previews before it stops looking for them.
    static let previewBudget: TimeInterval = 0.15
    /// §20.2 ZP-57 stage A: the real Mission Control for the window picker (`[look] native`); nil = the replica
    /// always (tests that do not look at it). Effect side.
    public var missionControl: MissionControlPort?
    /// §20.2: how long the picker waits for Mission Control's thumbnails to settle before it shows the replica.
    static let missionControlTimeout: TimeInterval = 0.6
    /// §20.2: how each thumbnail of the last Mission Control picker was matched to a window, in label order (debug).
    public private(set) var lastMissionControlMatch: [MCMatchRule] = []
    /// §16.17 / §16.18: where the editors keep what they save (`layouts.toml` beside config.toml); nil = not kept.
    public var layoutsURL: URL?
    /// §21.3 (Task 9 fix round 3): answers the pending notice (true = primary, false = close); nil = no notices
    /// (tests that do not look at them). Effect side.
    public var answerNotice: ((Bool) -> Void)?

    /// Internal (not private) for the editor glue in `SessionController+Editors.swift`; input thread only.
    var machine: InputMachine
    /// Latest configuration received; the machine and the service apply it only when idle.
    private var latest: ZonepadConfiguration
    /// Input thread: counts sessions, so a cancel request from an older session's effects is ignored.
    var sessionSerial = 0
    // effect-side state: touched only inside scheduled blocks
    var target: WindowPort?
    /// The captured window's frame, resizability and full-screen state, read once per session at the first preview.
    private var targetGeometry: (frame: Rect, resizable: Bool, fullScreen: Bool)??
    private(set) var scene: OverlayScene?
    /// Frame this session last gave the plate; nil = the session shows no plate.
    private var plateTarget: Rect?
    /// True from `.beginSession` until `.endSession` (an idle focus chord also emits `.focus`).
    private var inSession = false
    /// Whether this session has shown a scene yet (the first one is timed for `lastPrefixLatencyMs`).
    private var sessionShown = false
    /// Fix round 1: this session waited for Mission Control before its first frame — not a prefix → overlay sample.
    private var untimedSession = false
    /// Timestamp and configuration of the effect batch that is running.
    private var batchEventTime: Millis = 0
    private var batchConfiguration = ZonepadConfiguration.defaults
    /// §16.2: set at `.beginSession`; the session's first `show` (or the batch end, when nothing is shown)
    /// flushes the frame and then reads the target.
    private var pendingCapture = false
    /// Windows behind the shown hint labels, in label order (§16.4).
    private var hintWindows: [WindowSnapshot] = []
    /// Locked zones per display id + preset for this target; cleared when the target or the session changes.
    private var lockCache: [String: ZoneLocks] = [:]
    /// §16.12: the empty monitor for this session's target (wildcard on), shown as the `⇥ tab` keycap.
    private var wildcardMonitor: Int?
    /// §16.13 / §16.14: the cursors the machine reported last; reset when their stage is shown afresh.
    private var monitorCursor: Int?
    private var presetCursor: PresetKey?
    /// §17.3: the shown picker's cards in label order and what is drawn for them; [] when no picker is shown.
    private var pickerCards: [PickerCard] = []
    private var pickerViews: [PickerCardView] = []
    /// Bumped whenever a picker opens or goes, so previews that arrive late are dropped.
    private var pickerToken = 0
    /// §17.8: the shown picker is the multi picker; `multiSelection` = its picks in order (label indices).
    private var pickerMulti = false
    private var multiSelection: [WindowRef] = []
    /// §20.2 stage A: the shown picker is the real Mission Control — its thumbnails in label order, the window each
    /// one matched (nil = none) and its label; nil while the replica (or no picker) is shown.
    private struct NativePicker {
        var thumbnails: [MCThumbnail]
        var windows: [PickerWindow?]
        var rules: [MCMatchRule]
        var labels: [String?]
    }
    private var native: NativePicker?
    /// The multi selection as the machine last reported it (unmatched thumbnails included), to beep once per pick.
    private var multiRaw: [WindowRef] = []
    /// §17.8 batch (effect side): each picked window as listed, its AX window (resolved once at `.beginBatch`, so a
    /// window that moves stays reachable) and its card; the refs still to place (head first) and the zones of the
    /// shown screen the batch filled, as the machine reported them last.
    private var batchWindows: [WindowRef: PickerWindow] = [:]
    private var batchPorts: [WindowRef: WindowPort] = [:]
    private var batchViews: [WindowRef: PickerCardView] = [:]
    private var batchFirst: WindowRef?
    private var batchRemaining: [WindowRef] = []
    private var batchFilled: Set<Int> = []
    /// The ref the session's target was last set to (the head), so a redraw does not re-read it.
    private var batchTargetRef: WindowRef?
    /// App icon of the window placed in each zone, per zone screen (`"<monitor>|<preset>"`).
    private var batchIcons: [String: [Int: CGImage]] = [:]
    /// Frames the batch placed windows at: their pins do not lock zones for the next heads (they are `filled`).
    private var batchPlacedFrames: [(frame: Rect, ref: WindowRef)] = []
    /// The card of the window just placed, flying to its zone on screen `screen`; nil once another screen is shown.
    private var departing: (card: PickerCardView, screen: String)?

    public init(service: PlacementService, overlay: OverlayPort, feedback: FeedbackPort,
                clock: @escaping () -> Millis, configuration: ZonepadConfiguration) {
        self.service = service; self.overlay = overlay; self.feedback = feedback; self.clock = clock
        self.machine = InputMachine(configuration: configuration)
        self.latest = configuration
        service.configuration = configuration
    }

    /// §16.2: ms from the prefix event's timestamp to the session's first frame committed (`overlay.show` +
    /// `overlay.flush`), for the last session that showed something; nil until then. Effect side.
    public private(set) var lastPrefixLatencyMs: Int?
    /// `overlay_delay_ms` that held that first frame back (not part of `lastPrefixLatencyMs`); 0 = shown at once.
    public private(set) var lastPrefixDelayMs = 0

    public var deadline: Millis? { machine.deadline }
    public var isIdle: Bool { machine.stage == .idle }

    /// §18.8 license gate, read on the input thread for an idle zonepad chord only; false = the chord passes through
    /// to the app and starts nothing. Must be thread-safe (`LicenseService.allowsTiling`).
    public var tilingAllowed: () -> Bool = { true }
    /// Effect side (through `schedule`): a zonepad chord was let through because of the gate (trial-expired notice).
    public var onBlockedChord: (() -> Void)?
    /// §24.3: true while the settings window records a chord (input thread; the app gives a lock-protected flag).
    public var passThrough: () -> Bool = { false }

    /// Returns whether the key event must be swallowed.
    @discardableResult
    public func handle(_ event: InputEvent) -> Bool {
        // monitor count only matters inside modal stages; idle keystrokes stay cheap
        let idle = machine.stage == .idle
        // §24.3: the settings window records a chord — zonepad's idle chords reach it instead of starting anything
        if idle, case .keyDown(let stroke, _) = event, machine.isIdleChord(stroke), passThrough() { return false }
        if idle, case .keyDown(let stroke, _) = event, !stroke.isRepeat, machine.isIdleChord(stroke), !tilingAllowed() {
            if let notice = onBlockedChord { schedule(notice) }
            return false
        }
        let count = idle ? 0 : (displayCount.value ?? service.displays.displays().count)
        let result = machine.handle(event, context: idle ? InputContext(monitorCount: 0) : context.context(monitorCount: count))
        if result.effects.contains(.beginSession) { sessionSerial += 1 }
        if !result.effects.isEmpty {
            let effects = result.effects
            let config = machine.configuration
            let serial = sessionSerial
            let at = event.at
            schedule { [weak self] in self?.run(effects, configuration: config, session: serial, at: at) }
        }
        return result.swallow
    }

    public func tick() { handle(.tick(at: clock())) }

    /// Re-reads the display count into the cache; call where `DisplayPort` may be queried (main).
    public func refreshDisplayCount() { displayCount.value = service.displays.displays().count }

    /// Applies at once when idle; during a session it waits until the session ends.
    public func updateConfiguration(_ configuration: ZonepadConfiguration) {
        latest = configuration
        machine.updateConfiguration(configuration)
        if machine.stage == .idle {
            schedule { [weak self] in self?.apply(configuration) }
        }
    }

    /// Back to idle without placing (event tap disabled, permission lost): a keyUp may have been lost.
    /// Keys whose keyDown was swallowed keep their keyUp swallowed.
    public func reset() {
        machine.reset(configuration: latest)
        let config = latest
        schedule { [weak self] in
            guard let self else { return }
            self.endSession(configuration: config)
        }
    }

    /// Input thread: ends session `serial` if it is still the running one (its effects found no target).
    private func cancel(session serial: Int) {
        guard serial == sessionSerial else { return }
        let effects = machine.cancel()
        guard !effects.isEmpty else { return }
        let config = machine.configuration
        let at = clock()
        schedule { [weak self] in self?.run(effects, configuration: config, session: serial, at: at) }
    }

    // MARK: - effects

    /// Effect side: nothing to show for this stage (no captured window for monitor `0`, display gone):
    /// beep, hide, and end the session on the input thread instead of letting it swallow keys until the timeout.
    func abandon(session serial: Int) {
        feedback.beep()
        hide()
        performOnInputThread { [weak self] in self?.cancel(session: serial) }
    }

    func run(_ effects: [InputEffect], configuration: ZonepadConfiguration, session serial: Int, at eventTime: Millis) {
        batchEventTime = eventTime
        batchConfiguration = configuration
        var rejected: Set<Int>?
        var dropRest = false  // the session was abandoned mid-batch: later effects must not show anything again
        var refusedHead: (ref: WindowRef, address: ZoneAddress)?  // §16.22: goes back to the deck after this batch
        for effect in effects {
            if dropRest { break }
            switch effect {
            case .beginSession:
                hidePlate(configuration)
                service.plateReservedBySession = true
                inSession = true
                sessionShown = false
                untimedSession = false
                target = nil
                targetGeometry = nil
                scene = nil
                hintWindows = []
                lockCache = [:]
                wildcardMonitor = nil
                dropPicker()
                dropBatch()
                context.update {
                    $0.currentMonitor = nil; $0.locked = []; $0.occupied = []; $0.batchCovered = []; $0.wildcardMonitor = nil
                    $0.fullScreenMonitors = []
                }
                if displayCount.value != nil { refreshDisplayCount() }
                pendingCapture = true  // §16.2: the target is read right after the first frame is on screen
            case .showObservation:
                monitorCursor = nil
                departing = nil
                let displays = service.orderedDisplays()
                refreshDisplayContext(displays)
                show(observationScene(displays))
            case .monitorCursor(let n):
                monitorCursor = n
                show(observationScene(service.orderedDisplays()))
            case .showPresets(let choice):
                hidePlate(configuration)
                departing = nil
                context.update { $0.locked = []; $0.occupied = [] }  // until the next zone screen computes its own
                presetCursor = nil
                if !showPresets(choice, configuration: configuration) { abandon(session: serial); continue }
            case .presetCursor(let choice, let preset):
                presetCursor = preset
                if !showPresets(choice, configuration: configuration) { abandon(session: serial); continue }
            case .showZones(let choice, let preset):
                hidePlate(configuration)  // nothing pressed yet: session start, or right after a reject
                pruneBatch(session: serial)  // §17.8: a window closed while the batch waited leaves the deck
                if !inSession { dropRest = true; continue }  // …and the batch (so the session) may have ended with it
                refreshFullScreenMonitors(configuration)  // §16.22: read again for each zone screen of a batch
                guard let s = zonesScene(choice, preset, lit: [], pending: [], configuration: configuration) else {
                    abandon(session: serial); continue
                }
                show(s)
            case .preview(let choice, let preset, let zones, let pending):
                // §16.23: a swap over two or more pinned windows overlaps instead — the caption says so before the release
                let caption = occupiedPlan(ZoneAddress(monitor: choice, preset: preset, zones: zones),
                                           configuration: configuration, fresh: false).plan.caption
                guard let s = zonesScene(choice, preset, lit: zones, pending: pending, configuration: configuration,
                                         caption: caption) else {
                    hidePlate(configuration); continue
                }
                show(s)
                updatePlate(choice, preset, zones: zones, configuration: configuration)
            case .previewFavorite(let index, let address):
                // the name plate keeps the number `zonepad list favorites` prints, even when locks shortened the cycle
                let number = (service.favorites().firstIndex(of: address) ?? index) + 1
                var caption = "★\(number) \(address.text(using: configuration.presets[address.preset]))"  // §16.20 letters
                // §16.23: a swap that falls back to overlap says so here too
                if let note = occupiedPlan(address, configuration: configuration, fresh: false).plan.caption { caption += " · \(note)" }
                guard let s = zonesScene(address.monitor, address.preset, lit: address.zones, pending: [],
                                         configuration: configuration, caption: caption) else {
                    hidePlate(configuration); continue
                }
                show(s)
                updatePlate(address.monitor, address.preset, zones: address.zones, configuration: configuration)
            case .showHints:
                hidePlate(configuration)
                let labels = configuration.focusControlLabels
                hintWindows = Array(service.accessibility.visibleWindows().prefix(labels.count))
                show(.hints(zip(labels, hintWindows).map { HintMark(label: $0.name, frame: $1.frame) }))
            case .focusHint(let index):
                guard hintWindows.indices.contains(index) else { feedback.beep(); continue }
                _ = service.focusWindow(hintWindows[index])
            case .showWindowPicker:
                hidePlate(configuration)
                pendingCapture = false  // §17.3: the target is the window picked, read at `.pickWindow`
                if !showPicker(configuration, multi: false) { abandon(session: serial); dropRest = true }
            case .showMultiPicker:
                hidePlate(configuration)
                dropBatch()  // review fix 1: `g` again during a batch starts over; the old deck must not linger
                pendingCapture = false  // §17.8: the batch, not the focused window, is what gets placed
                if !showPicker(configuration, multi: true) { abandon(session: serial); dropRest = true }
            case .multiSelection(let refs):
                if let native {
                    // §20.2: a thumbnail no window matched never joins; the machine refuses it once it knows the
                    // labels, this covers a key typed while Mission Control was still opening
                    let blocked = { (i: WindowRef) in !native.windows.indices.contains(i) || native.windows[i] == nil }
                    if refs.contains(where: { blocked($0) && !multiRaw.contains($0) }) { feedback.beep() }
                    multiRaw = refs
                    multiSelection = refs.filter { !blocked($0) }
                } else {
                    multiSelection = refs
                }
                switch scene {
                case .windowPicker: show(pickerScene())
                case .missionControl: show(missionControlScene())
                default: break
                }
            case .beginBatch(let refs):
                beginBatch(refs, configuration: configuration, session: serial)
            case .batchState(let remaining, let filled):
                batchRemaining = remaining
                batchFilled = filled
                retargetBatchHead(configuration)
                pruneBatch(session: serial)
                if !inSession { dropRest = true }  // every remaining window was gone: the session ended inside
            case .placeBatchHead(let address):
                if let ref = placeBatchHead(address, configuration: configuration) { refusedHead = (ref, address) }
            case .focusBatchFirst:
                if let ref = batchFirst, let window = batchPorts[ref] { service.focus(window: window) }
            case .pickWindow(let index):
                if !pickWindow(index, configuration: configuration) {
                    hide()
                    performOnInputThread { [weak self] in self?.cancel(session: serial) }
                    dropRest = true
                }
            case .hideOverlay:
                hidePlate(configuration)
                hide()
            case .reject(let reason):
                feedback.beep()
                if case .notRectangle(let zones) = reason { rejected = zones }
                // §16.22 해석 B: a batch head refused for a full-screen monitor bounces toward it
                if case .targetFullScreen(let n) = reason, let target { service.bounceRefused(target, towardMonitor: n) }
            case .place(let address):
                // the window goes where the plate is on screen now (§5.10); a ghost travel takes the plate over
                let visualFrom = plateTarget == nil ? nil : plate?.plateFrame
                hidePlate(configuration)
                service.plateReservedBySession = false  // the session's own move: the plate is free to travel
                // §16.6: a lock may have appeared after the zone screen was computed (the machine saw an old set);
                // §16.23: under swap / overlap the pins there are read again for the same reason
                let occupied = occupiedPlan(address, configuration: configuration, fresh: true)
                if occupied.plan.action == .refuse { feedback.beep(); continue }
                if occupied.swapWith != nil {
                    service.swap(address, window: target, visualFrom: visualFrom)  // planned again on the OS state
                } else {
                    _ = service.place(address, window: target, visualFrom: visualFrom)  // free zone, or overlap
                }
                refreshRecentPresets()
                refreshFavorites(configuration)
            case .focusMonitor(let choice):
                _ = service.focusMonitor(choice, from: target)
            case .focus(let direction):
                // §16.4: inside a session the focus moves from the target, and the new window becomes the target.
                // The machine re-entered the numbers stage, which dropped its monitor cursor: drop the ring too.
                if inSession { monitorCursor = nil }
                guard let focused = service.focusNeighbor(direction, from: inSession ? target : nil) else {
                    if inSession { redrawObservationIfChanged(service.orderedDisplays()) }
                    continue
                }
                // §17.8: in a batch the focus moves, but the head stays what gets placed
                if inSession, batchRemaining.isEmpty { retarget(focused, configuration: configuration) }
            case .endSession:
                endSession(configuration: configuration)
            // §16.17 / §16.18 editors (SessionController+Editors.swift)
            case .showSplitSlots(let choice):
                hidePlate(configuration)
                if !showSplitSlots(choice, configuration: configuration) { abandon(session: serial); continue }
            case .showSplitEditor(let choice, let preset, let editor):
                hidePlate(configuration)
                if !showSplitEditor(choice, preset, editor) { abandon(session: serial); continue }
            case .saveSplit(let preset, let grid):
                saveSplit(preset, grid)
            case .clearSplit(let preset):
                clearSplit(preset)
            case .showMonitorOrder(let editor):
                hidePlate(configuration)
                showMonitorOrder(editor)
            case .saveMonitorOrder(let ids):
                changeMonitorOrder(.uuids(ids), configuration: configuration)
            case .resetMonitorOrder:
                changeMonitorOrder(nil, configuration: configuration)
            case .answerNotice(let choice):
                answerNotice?(choice)
            case .cycleWindowMode:  // §23.1: idle, no session
                service.modes.cycle()
            case .unlockTarget:  // §23.3: the session's window; a window that was not locked beeps
                if !service.modes.unlock(target) { feedback.beep() }
            }
        }
        if pendingCapture {  // nothing shown (silent armed stage)
            pendingCapture = false
            captureTarget(configuration)
        }
        // §16.22 해석 B: the service refused a head the machine had let through (the monitor turned full screen after
        // the context was read): the machine puts it back on top of the deck, after this batch of effects
        if let refusedHead, !dropRest {
            performOnInputThread { [weak self] in
                self?.returnBatchHead(refusedHead.ref, address: refusedHead.address, session: serial)
            }
        }
        // the red mark lands on the scene shown after the reject (the machine re-emits `.showZones`)
        if let rejected, case .zones(let d, let g, let f, let lit, let pending, _, let locked, let caption, let deck, let mark) = scene {
            show(.zones(display: d, grid: g, frames: f, lit: lit, pending: pending, rejected: rejected,
                        locked: locked, caption: caption, deck: deck, pinMark: mark))
        }
    }

    /// Effect side: reads the session's target once the first scene is up (§16.2).
    private func captureTarget(_ configuration: ZonepadConfiguration) {
        // a running window animation ends at its final state before the new target is read (§5.10)
        service.mover.settleAll()
        retarget(service.captureFocusedWindow(), configuration: configuration)  // §16.21 C4: fallback + trace
        refreshRecentPresets()
    }

    /// Effect side: `window` becomes the session's target; everything derived from the old one is dropped.
    /// Order rule (b): a full-screen wait of an earlier command for that window ends here (§16.22), so it never
    /// moves the window under this session or after it.
    private func retarget(_ window: WindowPort?, configuration: ZonepadConfiguration) {
        if let window { service.endWaits(for: window) }
        target = window
        targetGeometry = nil
        lockCache = [:]
        // one AX frame read and one display list for everything derived here
        let displays = service.orderedDisplays()
        let frame = window?.frame
        let current = frame.flatMap { MonitorOrdering.index(containing: ($0.midX, $0.midY), in: displays) }
        context.update { $0.currentMonitor = current }
        refreshFavorites(configuration)
        refreshWildcard(configuration, displays: displays, pid: window?.pid, frame: frame, current: current)
    }

    /// Effect side, after the first frame (§16.2): the empty monitor for the target (§16.12) and the monitors'
    /// orientations; the monitor numbers on screen get the `⇥ tab` keycap (redrawn only when that changes them).
    func refreshWildcard(_ configuration: ZonepadConfiguration, displays: [DisplayInfo], pid: Int32?, frame: Rect?,
                                 current: Int?) {
        refreshDisplayContext(displays)
        // §17.8: every window still in the batch is left out of the empty-monitor test, not only the head
        let wildcard = inSession && configuration.wildcardEnabled
            ? service.emptyMonitorIndex(pid: pid, frame: frame, displays: displays, currentIndex: current,
                                        excluding: batchRemaining.compactMap { batchWindows[$0] }) : nil
        wildcardMonitor = wildcard
        context.update { $0.wildcardMonitor = wildcard }
        refreshFullScreenMonitors(configuration, displays: displays, pid: pid, frame: frame)
        redrawObservationIfChanged(displays)
    }

    /// §16.22 해석 B: the monitors the batch head is refused for (the machine keeps the head in the deck), judged
    /// like a single placement onto them; [] outside a batch or under `exit`.
    private func refreshFullScreenMonitors(_ configuration: ZonepadConfiguration, displays: [DisplayInfo]? = nil,
                                           pid: Int32? = nil, frame: Rect? = nil) {
        guard inSession, !batchRemaining.isEmpty, configuration.targetFullScreen == .refuse else {
            context.update { $0.fullScreenMonitors = [] }
            return
        }
        let head = displays == nil ? target : nil  // a zone screen: the session's target is the head
        let fullScreen = service.fullScreenMonitorIndices(pid: head?.pid ?? pid, frame: head?.frame ?? frame,
                                                          displays: displays ?? service.orderedDisplays())
        context.update { $0.fullScreenMonitors = fullScreen }
    }

    /// Orientation and frame of each monitor, for the preset tab fallback and the monitor arrows (§16.12, §16.13).
    func refreshDisplayContext(_ displays: [DisplayInfo]) {
        var orientations: [Int: Orientation] = [:]
        for (i, d) in displays.enumerated() {
            orientations[i + 1] = Orientation.of(width: d.visibleFrame.width, height: d.visibleFrame.height)
        }
        context.update {
            $0.orientations = orientations; $0.monitorFrames = displays.map(\.frame); $0.monitorIDs = displays.map(\.id)
        }
    }

    /// The monitor numbers with the wildcard keycap and the monitor cursor (§16.12, §16.14).
    private func observationScene(_ displays: [DisplayInfo]) -> OverlayScene {
        .observation(displays: displays, wildcard: wildcardMonitor, cursor: monitorCursor)
    }

    /// Redraws the monitor numbers when they are on screen and the keycap or the cursor changed.
    private func redrawObservationIfChanged(_ displays: [DisplayInfo]) {
        guard case .observation = scene else { return }
        let next = observationScene(displays)
        if next != scene { show(next) }
    }

    /// The preset card for `choice`; false when its display is gone. The tile marked `⇥ tab` is the preset the
    /// machine picks on tab (same rule, same context); `presetCursor` is the arrow cursor (§16.13).
    private func showPresets(_ choice: MonitorChoice, configuration: ZonepadConfiguration) -> Bool {
        guard let display = display(for: choice) else { return false }
        let recent = context.context(monitorCount: 0).recentPreset(for: choice, configuration: configuration)
        show(.presets(display: display, presets: configuration.presets, recent: recent, cursor: presetCursor))
        return true
    }

    /// Effect side: copies the service's recent presets (§16.9), keyed by the current monitor order.
    func refreshRecentPresets() {
        let snapshot = service.recent.snapshot(orderedDisplayIDs: service.orderedDisplays().map(\.id))
        context.update { $0.recentPresets = snapshot.byIndex; $0.lastPreset = snapshot.last }
    }

    /// Effect side: the favourites the cycle may preview (§16.3); with pinning on, those that cover a zone a
    /// pinned window holds are left out under `block` (§16.6) and come after the others under `swap` / `overlap`
    /// (§16.23, each part in list order). Without a session no pin is checked (no target to exclude).
    private func refreshFavorites(_ configuration: ZonepadConfiguration) {
        var list = service.favorites()
        if inSession, service.pins.isEnabled(configuration) {
            let held = list.map { !occupiedPlan($0, configuration: configuration, fresh: false).plan.occupants.isEmpty }
            let free = zip(list, held).filter { !$0.1 }.map(\.0)
            if service.pins.occupiedPolicy(configuration) == .block {
                list = free
            } else {
                list = free + zip(list, held).filter { $0.1 }.map(\.0)
            }
        }
        context.update { $0.favorites = list }
    }

    private func endSession(configuration: ZonepadConfiguration) {
        // the next session's window is not captured yet
        context.update { $0.currentMonitor = nil; $0.locked = []; $0.occupied = []; $0.wildcardMonitor = nil }
        wildcardMonitor = nil
        monitorCursor = nil
        presetCursor = nil
        hidePlate(configuration)
        service.plateReservedBySession = false
        inSession = false
        target = nil
        targetGeometry = nil
        hintWindows = []
        lockCache = [:]
        dropPicker()
        dropBatch()
        hide()
        apply(configuration)
    }

    // MARK: - window picker (§17 ZP-40)

    /// The real Mission Control with labels (§20.2 stage A) when `[look] native` allows it and it opens and settles,
    /// else the replica (Task 5). False when there is no window to pick.
    private func showPicker(_ configuration: ZonepadConfiguration, multi: Bool) -> Bool {
        if showMissionControlPicker(configuration, multi: multi) { return true }
        return showWindowPicker(configuration, multi: multi)
    }

    /// §20.2 stage A: opens Mission Control, waits (on this thread, at most `missionControlTimeout`) for its
    /// thumbnails to settle, matches each to a listed window and labels them in the picker's order. False — with
    /// Mission Control closed again — when the look is off, there is no bridge, it does not open or does not settle.
    private func showMissionControlPicker(_ configuration: ZonepadConfiguration, multi: Bool) -> Bool {
        guard configuration.lookNative, let mc = missionControl else { return false }
        if scene != nil { hide() }  // the monitor numbers (multi key) must not stay over Mission Control
        untimedSession = true  // the first frame waits for Mission Control (the replica fallback too)
        // the list is read before Mission Control is up: the real windows, not Mission Control's own
        let displays = service.orderedDisplays()
        let windows = service.accessibility.visibleWindows()
        let titles = pickerSource?.titles(for: windows) ?? [:]
        guard mc.open() else { return false }
        guard let found = mc.thumbnails(timeout: Self.missionControlTimeout) else { mc.close(); return false }
        let matches = MissionControlMatcher.match(thumbnails: found.map { (frame: $0.frame, title: $0.title) }, windows: windows,
                                                  titles: titles, displays: displays)
        let order = MissionControlMatcher.labelOrder(found.map(\.frame), displays: displays)
        let keys = configuration.focusControlLabels
        let picker = NativePicker(thumbnails: order.map { found[$0] }, windows: order.map { matches[$0].window },
                                  rules: order.map { matches[$0].rule }, labels: order.indices.map { $0 < keys.count ? keys[$0].name : nil })
        native = picker
        lastMissionControlMatch = picker.rules
        pickerToken += 1
        pickerMulti = multi
        multiSelection = []
        multiRaw = []
        let labelled = min(found.count, keys.count)
        let unselectable = multi ? Set((0..<labelled).filter { picker.windows[$0] == nil }) : []
        context.update { $0.pickerWindowCount = labelled; $0.pickerUnselectable = unselectable }
        // §17.8: the cards the batch deck shows for the picked windows
        pickerViews = picker.thumbnails.indices.map { i in
            let thumb = picker.thumbnails[i]
            guard let w = picker.windows[i] else {
                return PickerCardView(id: -(i + 1), frame: thumb.frame, from: thumb.frame, label: picker.labels[i], title: "",
                                      icon: nil, preview: nil)
            }
            return PickerCardView(id: w.id, frame: thumb.frame, from: w.frame, label: picker.labels[i],
                                  title: Self.cardTitle(ax: titles[w.id], window: w), icon: pickerSource?.icon(pid: w.pid),
                                  preview: nil)
        }
        show(missionControlScene())
        return true
    }

    /// The badges over Mission Control: the multi picker marks the picks (order badge, border) and dims the
    /// thumbnails it cannot take; a thumbnail beyond the labels is dimmed in both.
    private func missionControlScene() -> OverlayScene {
        guard let native else { return .missionControl([], multi: pickerMulti) }
        let badges = native.thumbnails.indices.map { i in
            let position = pickerMulti ? multiSelection.firstIndex(of: i) : nil
            return MCBadgeView(frame: native.thumbnails[i].frame, label: native.labels[i], order: position.map { $0 + 1 },
                               highlighted: position != nil,
                               dimmed: native.labels[i] == nil || (pickerMulti && native.windows[i] == nil))
        }
        return .missionControl(badges, multi: pickerMulti)
    }

    /// The window behind label `index` of the shown picker (a replica card, or the window a thumbnail matched).
    private func pickerWindow(_ index: Int) -> PickerWindow? {
        if let native {
            return native.labels.indices.contains(index) && native.labels[index] != nil ? native.windows[index] : nil
        }
        return pickerCards.indices.contains(index) && pickerCards[index].label != nil ? pickerCards[index].window : nil
    }

    /// §20.2: the pick on Mission Control — AXPress on the thumbnail (macOS raises its window and closes Mission
    /// Control); refused → zonepad closes Mission Control and raises the matched window over AX. False (beeped) when
    /// the label has no thumbnail, or the press was refused and no window matched.
    private func pickMissionControlWindow(_ index: Int, configuration: ZonepadConfiguration) -> Bool {
        guard let picker = native, let mc = missionControl, picker.labels.indices.contains(index),
              picker.labels[index] != nil else {
            dropPicker()  // closes Mission Control
            feedback.beep()
            return false
        }
        let thumbnail = picker.thumbnails[index], window = picker.windows[index], rule = picker.rules[index]
        native = nil  // this pick closes Mission Control itself (or the press does): `dropPicker` must not
        dropPicker()
        service.mover.settleAll()  // a running window animation ends before the target's frame is read (§5.10)
        if mc.press(thumbnail) {
            // fix round 1: macOS raised the thumbnail's own window — only a title match is trusted over the focus;
            // a position + aspect match is a guess among look-alike windows
            let trusted = rule == .title ? window : nil
            retarget(trusted.flatMap { service.accessibility.window(for: $0) } ?? service.captureFocusedWindow(),
                     configuration: configuration)
        } else {
            mc.close()
            guard let window else { feedback.beep(); return false }
            guard let port = service.focusWindow(window) else { return false }  // focusWindow beeped
            retarget(port, configuration: configuration)
        }
        refreshRecentPresets()
        return true
    }

    /// Lists the windows, labels them and shows their cards (the session's first frame, so the latency is timed
    /// here); then, after that frame, the AX titles and — with Screen Recording already allowed — the previews.
    /// False when there is no window to pick.
    private func showWindowPicker(_ configuration: ZonepadConfiguration, multi: Bool = false) -> Bool {
        let displays = service.orderedDisplays()
        let windows = service.accessibility.visibleWindows()
        pickerCards = WindowPicker.assign(windows: windows, displays: displays, labels: configuration.focusControlLabels)
        guard !pickerCards.isEmpty else { dropPicker(); return false }
        pickerToken += 1
        pickerMulti = multi
        multiSelection = []
        let labelled = pickerCards.filter { $0.label != nil }.count
        context.update { $0.pickerWindowCount = labelled }
        pickerViews = pickerCards.map { card in
            PickerCardView(id: card.window.id, frame: card.frame, from: card.window.frame, label: card.label?.name,
                           title: Self.cardTitle(ax: nil, window: card.window),
                           icon: pickerSource?.icon(pid: card.window.pid), preview: nil)
        }
        show(pickerScene())
        guard let source = pickerSource else { return true }
        let titles = source.titles(for: pickerCards.map(\.window))
        let titled = zip(pickerViews, pickerCards).map { view, card in
            var v = view
            v.title = Self.cardTitle(ax: titles[card.window.id], window: card.window)
            return v
        }
        if titled != pickerViews { pickerViews = titled; show(pickerScene()) }
        if source.canCapturePreviews() {
            let token = pickerToken
            source.capturePreviews(pickerCards.map(\.window), budget: Self.previewBudget) { [weak self] previews in
                self?.schedule { [weak self] in self?.applyPreviews(previews, token: token) }
            }
        }
        return true
    }

    /// A card's title: the AX title, else the list's title, else the app name.
    static func cardTitle(ax: String?, window: PickerWindow) -> String {
        if let ax, !ax.isEmpty { return ax }
        return window.title.isEmpty ? window.app : window.title
    }

    /// Effect side: swaps the previews into the cards of the picker that asked for them, if it is still shown.
    private func applyPreviews(_ previews: [Int: CGImage], token: Int) {
        guard token == pickerToken, case .windowPicker = scene, !previews.isEmpty else { return }
        pickerViews = pickerViews.map { view in
            var v = view
            if let p = previews[view.id] { v.preview = p }
            return v
        }
        show(pickerScene())
    }

    /// The picker's scene; the multi picker (§17.8) marks the picks: order badge, bright border, the cards not
    /// picked a little darker once something is picked. Label index = card index (labels go to the first cards).
    private func pickerScene() -> OverlayScene {
        guard pickerMulti else { return .windowPicker(pickerViews) }
        let anyPicked = !multiSelection.isEmpty
        let views = pickerViews.enumerated().map { i, view in
            var v = view
            let position = multiSelection.firstIndex(of: i)
            v.order = position.map { $0 + 1 }
            v.highlighted = position != nil
            v.alpha = v.label == nil ? PickerCardView.unlabeledAlpha : (anyPicked && position == nil ? Self.unpickedAlpha : 1)
            return v
        }
        return .windowPicker(views, multi: true)
    }

    /// §17.8 「선택 안 된 카드 = 조금 더 어둡게」.
    static let unpickedAlpha = 0.7

    /// Raises + focuses the window with label `index`, which becomes the session's target (the next effect
    /// shows the monitor numbers for it). False when that label has no window or AX cannot reach it (beeped).
    private func pickWindow(_ index: Int, configuration: ZonepadConfiguration) -> Bool {
        if native != nil { return pickMissionControlWindow(index, configuration: configuration) }
        let card = pickerCards.indices.contains(index) && pickerCards[index].label != nil ? pickerCards[index] : nil
        dropPicker()
        guard let card else { feedback.beep(); return false }
        // a running window animation ends at its final state before the target's frame is read (§5.10)
        service.mover.settleAll()
        guard let window = service.focusWindow(card.window) else { return false }  // focusWindow beeped
        retarget(window, configuration: configuration)
        refreshRecentPresets()
        return true
    }

    private func dropPicker() {
        if !pickerCards.isEmpty || !pickerViews.isEmpty { pickerToken += 1 }
        if native != nil {
            native = nil
            missionControl?.close()  // §20.2: esc, timeout, the batch's confirm
        }
        pickerCards = []
        pickerViews = []
        pickerMulti = false
        multiSelection = []
        multiRaw = []
        context.update { $0.pickerWindowCount = nil; $0.pickerUnselectable = [] }
    }

    // MARK: - multi-mapping batch (§17.8 ZP-55)

    /// The picked windows become the batch: each resolved to its AX window now (a lookup by frame would miss it
    /// once it moved), the head becomes the session's target without being raised, the picker goes.
    private func beginBatch(_ refs: [WindowRef], configuration: ZonepadConfiguration, session serial: Int) {
        dropBatch()
        for ref in refs {
            guard let window = pickerWindow(ref) else { continue }  // §20.2: an unmatched thumbnail is left out
            batchWindows[ref] = window
            if pickerViews.indices.contains(ref) { batchViews[ref] = pickerViews[ref] }
            if let port = service.accessibility.window(for: window) { batchPorts[ref] = port }
        }
        batchFirst = refs.first
        batchRemaining = refs
        dropPicker()  // §20.2: closes Mission Control
        service.mover.settleAll()  // the head's frame is read below
        retargetBatchHead(configuration)
        pruneBatch(session: serial)
    }

    /// The head (first remaining window) is the session's target: `0`, the plate, the locks and the wildcard follow it.
    private func retargetBatchHead(_ configuration: ZonepadConfiguration) {
        guard let ref = batchRemaining.first, ref != batchTargetRef else { return }
        batchTargetRef = ref
        retarget(batchPorts[ref], configuration: configuration)
    }

    /// §17.8 예외: windows of the batch that are no longer on screen (closed, minimized) or were never reachable
    /// leave the deck quietly; the machine is told on the input thread and redraws the zone screen.
    private func pruneBatch(session serial: Int) {
        guard !batchRemaining.isEmpty else { return }
        let live = Set(service.accessibility.visibleWindows().map(\.id))
        let dead = Set(batchRemaining.filter { ref in
            guard let w = batchWindows[ref], batchPorts[ref] != nil else { return true }
            return !live.contains(w.id)
        })
        guard !dead.isEmpty else { return }
        performOnInputThread { [weak self] in self?.dropFromBatch(dead, session: serial) }
    }

    /// Input thread: drops closed batch windows from the machine's batch of session `serial`.
    /// Input thread: the head `ref` the service refused at `address` goes back on top of session `serial`'s batch.
    private func returnBatchHead(_ ref: WindowRef, address: ZoneAddress, session serial: Int) {
        guard serial == sessionSerial else { return }
        let effects = machine.returnBatchHead(ref, from: address)
        guard !effects.isEmpty else { return }
        let config = machine.configuration
        let at = clock()
        schedule { [weak self] in self?.run(effects, configuration: config, session: serial, at: at) }
    }

    private func dropFromBatch(_ refs: Set<WindowRef>, session serial: Int) {
        guard serial == sessionSerial else { return }
        let effects = machine.dropFromBatch(refs)
        guard !effects.isEmpty else { return }
        let config = machine.configuration
        let at = clock()
        schedule { [weak self] in self?.run(effects, configuration: config, session: serial, at: at) }
    }

    /// Places the head at `address`: immediately (the head's card flies to the zone instead of a ghost), except the
    /// last window, which ends the session and moves like a single placement. A native full-screen head leaves full
    /// screen and is placed later (§16.15); the deck does not wait. A head whose window went away is skipped quietly.
    /// Returns the head when the service refused it (§16.22 `refuse`): it goes back to the deck.
    private func placeBatchHead(_ address: ZoneAddress, configuration: ZonepadConfiguration) -> WindowRef? {
        guard let ref = batchRemaining.first else { return nil }
        let last = batchRemaining.count == 1
        let visualFrom = plateTarget == nil ? nil : plate?.plateFrame
        hidePlate(configuration)
        // review fix 1 (minor): the machine already dropped the head; beep so the user notices it left the batch
        // (`.noWindow` / `.failed` below beep inside the service; a fresh lock beeps here)
        guard let window = batchPorts[ref], window.frame != nil else { feedback.beep(); return nil }
        // §16.23: the same rule as a single placement; a window this batch placed is never swapped (not in `pins`)
        let occupied = occupiedPlan(address, configuration: configuration, fresh: true)
        if occupied.plan.action == .refuse { feedback.beep(); return nil }
        let ordered = service.orderedDisplays()
        let planned = try? PlacementPlanner.target(for: address, displays: ordered,
                                                   currentIndex: service.currentMonitorIndex(of: window),
                                                   configuration: configuration).frame
        let headCard = display(for: address.monitor).flatMap {
            DeckLayout.layout(count: batchRemaining.count, visible: configuration.multi.visibleCards, in: $0.visibleFrame).cards.first
        }
        if last { service.plateReservedBySession = false }  // the session ends: the last move may travel (§5.10)
        let outcome = occupied.swapWith != nil
            ? service.swap(address, window: window, visualFrom: last ? visualFrom : nil)
            : service.place(address, window: window, visualFrom: last ? visualFrom : nil)
        switch outcome {
        case .placed(let r), .movedOnly(let r): batchPlacedFrames.append((r, ref))
        case .exitingFullScreen, .exitingTargetFullScreen: if let planned { batchPlacedFrames.append((planned, ref)) }
        case .refusedTargetFullScreen: return ref  // the service beeped and bounced it
        case .noWindow, .failed: return nil
        }
        let screen = Self.screenKey(address.monitor, address.preset)
        if let icon = batchViews[ref]?.icon {
            for zone in address.zones { batchIcons[screen, default: [:]][zone] = icon }
        }
        if let zone = planned, let base = batchViews[ref] {
            departing = (PickerCardView(id: base.id, frame: zone, from: headCard ?? zone, label: nil, title: base.title,
                                        icon: base.icon, preview: base.preview, alpha: 0, solid: true), screen)
        }
        refreshRecentPresets()
        refreshFavorites(configuration)
        return nil
    }

    /// The right-edge deck for the zone screen of `preset` on `display` (§17.8); nil outside a batch.
    private func batchDeck(display: DisplayInfo, choice: MonitorChoice, preset: PresetKey, covered: ZoneLocks,
                           configuration: ZonepadConfiguration) -> ZoneDeck? {
        guard !batchRemaining.isEmpty else { return nil }
        let layout = DeckLayout.layout(count: batchRemaining.count, visible: configuration.multi.visibleCards,
                                       in: display.visibleFrame)
        let cards = zip(batchRemaining, layout.cards).enumerated().map { i, entry in
            let (ref, frame) = entry
            let base = batchViews[ref]
            // a card that appears slides in from the right edge
            let from = Rect(x: display.visibleFrame.maxX + DeckLayout.rightInset, y: frame.y, width: frame.width, height: frame.height)
            return PickerCardView(id: base?.id ?? -(ref + 1), frame: frame, from: from, label: nil, title: base?.title ?? "",
                                  icon: base?.icon, preview: base?.preview, highlighted: i == 0, alpha: 1, solid: true)
        }
        let screen = Self.screenKey(choice, preset)
        // §17.8: this screen's own placements plus zones that batch windows placed on another split cover
        let icons = covered.coveredIcons.merging((batchIcons[screen] ?? [:]).filter { batchFilled.contains($0.key) }) { $1 }
        return ZoneDeck(cards: cards, more: layout.more, badge: layout.badge,
                        departing: departing?.screen == screen ? departing?.card : nil,
                        filled: batchFilled.union(covered.covered), filledIcons: icons)
    }

    static func screenKey(_ choice: MonitorChoice, _ preset: PresetKey) -> String {
        switch choice {
        case .current: "0|\(preset.rawValue)"
        case .index(let i): "\(i)|\(preset.rawValue)"
        }
    }

    private func dropBatch() {
        batchWindows = [:]
        batchPorts = [:]
        batchViews = [:]
        batchFirst = nil
        batchRemaining = []
        batchFilled = []
        batchTargetRef = nil
        batchIcons = [:]
        batchPlacedFrames = []
        departing = nil
        context.update { $0.batchCovered = [] }
    }

    private func apply(_ configuration: ZonepadConfiguration) {
        service.configuration = configuration
        refreshFavorites(configuration)
        configurationApplied?(configuration)
    }

    // MARK: - preview plate (§5.4, §5.10)

    /// Spring only when the window move animates: `none` or Reduce Motion → set at once, hidden at once.
    private func platesSpring(_ configuration: ZonepadConfiguration) -> Bool {
        configuration.animationMode != .none && !motion.reduceMotion
    }

    /// The plate sits exactly where placement would put the window: the planner's target for the shown
    /// (rectangular) zones, or for a window that cannot be resized the target origin with its own size.
    /// Not shown while the overlay is held back by `overlay_delay_ms`.
    private func updatePlate(_ choice: MonitorChoice, _ preset: PresetKey, zones: Set<Int>,
                             configuration: ZonepadConfiguration) {
        guard let plate else { return }
        guard overlay.isPresented, !zones.isEmpty, let g = geometry(), !g.fullScreen else {
            hidePlate(configuration); return
        }
        let ordered = service.orderedDisplays()
        let current = MonitorOrdering.index(containing: (g.frame.midX, g.frame.midY), in: ordered)
        guard let t = try? PlacementPlanner.target(
            for: ZoneAddress(monitor: choice, preset: preset, zones: zones), displays: ordered,
            currentIndex: current, configuration: configuration).frame
        else { hidePlate(configuration); return }
        let frame = g.resizable ? t : Rect(x: t.x, y: t.y, width: g.frame.width, height: g.frame.height)
        if frame == plateTarget, plate.plateFrame != nil { return }  // same shape (e.g. a pending key); still on screen
        plateTarget = frame
        let settling = platesSpring(configuration) ? Double(configuration.animationDurationMs) / 1000 : 0
        plate.showPlate(frame, appearFrom: g.frame, settling: settling)
    }

    func hidePlate(_ configuration: ZonepadConfiguration) {
        guard plateTarget != nil else { return }
        plateTarget = nil
        plate?.hidePlate(fade: platesSpring(configuration) ? 0.1 : 0)
    }

    private func geometry() -> (frame: Rect, resizable: Bool, fullScreen: Bool)? {
        if let cached = targetGeometry { return cached }
        let g = target.flatMap { w in w.frame.map { (frame: $0, resizable: w.isResizable, fullScreen: w.isFullScreen) } }
        targetGeometry = .some(g)
        return g
    }

    func show(_ s: OverlayScene) {
        scene = s
        overlay.show(s)
        guard inSession, !sessionShown else { return }
        // §16.2: the session's first frame goes to the screen now, is timed, and only then is the target read
        sessionShown = true
        overlay.flush()
        if !untimedSession {  // a Mission Control picker session would skew the prefix → overlay figure (doctor)
            lastPrefixLatencyMs = max(0, clock() - batchEventTime)
            lastPrefixDelayMs = overlay.isPresented ? 0 : batchConfiguration.overlayDelayMs
        }
        if pendingCapture {
            pendingCapture = false
            captureTarget(batchConfiguration)
        }
    }

    private func hide() {
        scene = nil
        overlay.hide()
    }

    func display(for choice: MonitorChoice) -> DisplayInfo? {
        let ordered = service.orderedDisplays()
        let index: Int?
        switch choice {
        case .index(let i): index = i
        case .current: index = target.flatMap { service.currentMonitorIndex(of: $0) }
        }
        guard let i = index, i >= 1, i <= ordered.count else { return nil }
        return ordered[i - 1]
    }

    private func zonesScene(_ choice: MonitorChoice, _ preset: PresetKey, lit: Set<Int>, pending: Set<Int>,
                            configuration: ZonepadConfiguration, caption: String? = nil) -> OverlayScene? {
        guard let display = display(for: choice), let grid = configuration.presets[preset] else { return nil }
        let frames = zoneFrames(grid, on: display, configuration: configuration)
        let locks = zoneLocks(display: display, preset: preset, frames: frames, configuration: configuration, fresh: false)
        // §16.6: the machine rejects locked zone keys (`block`) or takes them after the free ones (§16.23 swap /
        // overlap); §17.8: and rejects zones the batch's earlier windows cover
        let policy = service.pins.occupiedPolicy(configuration)
        context.update {
            $0.locked = policy == .block ? locks.locked : []
            $0.occupied = policy == .block ? [] : locks.locked
            $0.batchCovered = locks.covered
        }
        return .zones(display: display, grid: grid, frames: frames, lit: lit, pending: pending, rejected: [],
                      locked: locks.locked, caption: caption,
                      deck: batchDeck(display: display, choice: choice, preset: preset, covered: locks,
                                      configuration: configuration),
                      pinMark: locks.locked.isEmpty ? .lock : PinMark(policy))  // no pinned zone: the mark is unused
    }

    private func zoneFrames(_ grid: PresetGrid, on display: DisplayInfo, configuration: ZonepadConfiguration) -> [Int: Rect] {
        var frames: [Int: Rect] = [:]
        for zone in grid.zones {
            guard let cells = grid.cells(of: zone) else { continue }
            frames[zone] = LayoutEngine.frame(for: cells, in: grid, usable: display.visibleFrame, gap: configuration.gap)
        }
        return frames
    }

    /// What pins do to one zone screen: `locked` (§16.6) by pins of other windows; `covered` (§17.8) by the pins
    /// of windows this batch placed, with the icon of the window covering each such zone.
    struct ZoneLocks {
        var locked: Set<Int> = []
        var covered: Set<Int> = []
        var coveredIcons: [Int: CGImage] = [:]
        /// §16.23: the pins behind `locked` (other windows' pins, the batch's own left out), for swap / overlap.
        var pins: [PinStore.Pin] = []
    }

    /// §16.6: zones of `preset` on `display` that a pinned window covers, the target's own pin excluded; nothing when
    /// pinning is off. Cached per display and preset for the current target unless `fresh`.
    /// §17.8 (review fix round 1): a window this batch placed does not lock zones, it fills them — on its own screen
    /// through the machine's `filled`, on any other split through `covered` — drawn as filled always, refused by the
    /// machine unless `allow_same_zone` (the machine ignores `batchCovered` then, as it ignores `filled`).
    private func zoneLocks(display: DisplayInfo, preset: PresetKey, frames: [Int: Rect],
                           configuration: ZonepadConfiguration, fresh: Bool) -> ZoneLocks {
        guard service.pins.isEnabled(configuration) else { return ZoneLocks() }
        let key = "\(display.id)|\(preset.rawValue)"
        if !fresh, let cached = lockCache[key] { return cached }
        var pins = service.pins(excludingPid: target?.pid, excludingFrame: geometry()?.frame)
        var placed: [(frame: Rect, ref: WindowRef)] = []
        if !batchPlacedFrames.isEmpty {
            pins.removeAll { p in
                guard let hit = batchPlacedFrames.first(where: { PinStore.near($0.frame, p.frame) }) else { return false }
                placed.append((p.frame, hit.ref))
                return true
            }
        }
        var locks = ZoneLocks(locked: ZoneLocking.locked(zoneFrames: frames, pinned: pins.map(\.frame)), pins: pins)
        for entry in placed {
            let zones = ZoneLocking.locked(zoneFrames: frames, pinned: [entry.frame])
            locks.covered.formUnion(zones)
            if let icon = batchViews[entry.ref]?.icon {
                for zone in zones where locks.coveredIcons[zone] == nil { locks.coveredIcons[zone] = icon }
            }
        }
        lockCache[key] = locks
        return locks
    }

    /// §16.23 ZP-69: what placing at `address` does to the pinned windows its zones hit, after `on_occupied`
    /// (`block` = §16.6: refused when it includes a locked zone); `swapWith` = the pin a swap moves. Pinning off or an
    /// address that does not resolve = `.place` here (placement reports the latter).
    private func occupiedPlan(_ address: ZoneAddress, configuration: ZonepadConfiguration,
                              fresh: Bool) -> (plan: OccupiedPlacement.Plan, swapWith: PinStore.Pin?) {
        let none = OccupiedPlacement.Plan(action: .place, occupants: [])
        guard service.pins.isEnabled(configuration), let display = display(for: address.monitor),
              let grid = configuration.presets[address.preset] else { return (none, nil) }
        let frames = zoneFrames(grid, on: display, configuration: configuration)
        let locks = zoneLocks(display: display, preset: address.preset, frames: frames, configuration: configuration, fresh: fresh)
        // §16.23: the target's frame as read for this session decides the previous-frame fallback (the service plans
        // the swap again on a fresh read)
        let plan = OccupiedPlacement.plan(policy: service.pins.occupiedPolicy(configuration), zones: address.zones,
                                          zoneFrames: frames, pinned: locks.pins.map(\.frame), previous: geometry()?.frame)
        guard case .swap(let frame) = plan.action else { return (plan, nil) }
        return (plan, locks.pins.first { $0.frame == frame })
    }
}
