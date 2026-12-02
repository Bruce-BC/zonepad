/// Keyboard state machine for the 4-step flow (spec §5.2) and the anchor-key merge gesture (§5.4).
/// Pure value type: time comes in with every event, side effects go out as `InputEffect`s.
public typealias Millis = Int

/// §17.8 ZP-55: a window of the multi picker, by its label index in `[focus_control] labels` (the effect side keeps
/// the listed window behind each index for the session).
public typealias WindowRef = Int

public struct KeyStroke: Equatable, Sendable {
    public var key: PhysicalKey
    public var modifiers: Modifiers
    public var isRepeat: Bool
    public init(key: PhysicalKey, modifiers: Modifiers, isRepeat: Bool = false) {
        self.key = key; self.modifiers = modifiers; self.isRepeat = isRepeat
    }
}

public enum InputEvent: Equatable, Sendable {
    case keyDown(KeyStroke, at: Millis)
    case keyUp(PhysicalKey, at: Millis)
    case tick(at: Millis)
    /// Modifier state after a flagsChanged event; never swallowed (§16.3: releasing the prefix modifier commits).
    case modifiers(Modifiers, at: Millis)

    /// The event's timestamp.
    public var at: Millis {
        switch self {
        case .keyDown(_, let t), .keyUp(_, let t), .tick(let t), .modifiers(_, let t): t
        }
    }
}

/// What the effect side knows at the moment of an event (spec §16). The machine reads it per event and
/// keeps none of it: favourites, locked zones and the current monitor may change between events.
public struct InputContext: Equatable, Sendable {
    public var monitorCount: Int
    /// Favourite placements in cycle order (already filtered to addresses that resolve now).
    public var favorites: [ZoneAddress]
    /// Zones of the shown preset that overlap a pinned window (§16.6).
    public var locked: Set<Int>
    /// 1-based index of the monitor holding the target window, if known.
    public var currentMonitor: Int?
    /// §16.9: preset of the latest placement on each monitor, by 1-based monitor index.
    public var recentPresets: [Int: PresetKey]
    /// §16.9: preset of the latest placement on any monitor.
    public var lastPreset: PresetKey?
    /// §16.12: 1-based index of the monitor the first tab on the monitor numbers jumps to; nil = no empty monitor.
    public var wildcardMonitor: Int?
    /// §16.12: orientation of each monitor, by 1-based index.
    public var orientations: [Int: Orientation]
    /// §16.13: frames of the monitors in order (index 0 = monitor 1), for arrow moves of the monitor cursor.
    public var monitorFrames: [Rect]
    /// §17.3: number of windows the shown picker labelled; nil = not known yet (a label key is then accepted and the
    /// effect side checks it).
    public var pickerWindowCount: Int?
    /// §17.8 (review fix round 1): zones of the shown zone screen that windows placed earlier in the running batch
    /// cover (their pins); they count as filled — refused, skipped, not free — unless `allow_same_zone`.
    public var batchCovered: Set<Int>
    /// §20.2 ZP-57 stage A: labels of the multi picker that cannot be picked (a Mission Control thumbnail no listed
    /// window matched); the key beeps. [] = every label up to `pickerWindowCount` can be picked.
    public var pickerUnselectable: Set<Int>
    /// §16.22 ZP-59: monitors (1-based) whose visible Space is another window's full-screen app, as the effect side
    /// last read them for the batch head; with `target_fullscreen = "refuse"` a batch head aimed there is refused
    /// and stays the head (the placement itself is judged again by the service).
    public var fullScreenMonitors: Set<Int> = []
    public init(monitorCount: Int, favorites: [ZoneAddress] = [], locked: Set<Int> = [], currentMonitor: Int? = nil,
                recentPresets: [Int: PresetKey] = [:], lastPreset: PresetKey? = nil, wildcardMonitor: Int? = nil,
                orientations: [Int: Orientation] = [:], monitorFrames: [Rect] = [], pickerWindowCount: Int? = nil,
                batchCovered: Set<Int> = [], pickerUnselectable: Set<Int> = []) {
        self.monitorCount = monitorCount; self.favorites = favorites; self.locked = locked; self.currentMonitor = currentMonitor
        self.recentPresets = recentPresets; self.lastPreset = lastPreset
        self.wildcardMonitor = wildcardMonitor; self.orientations = orientations; self.monitorFrames = monitorFrames
        self.pickerWindowCount = pickerWindowCount
        self.batchCovered = batchCovered
        self.pickerUnselectable = pickerUnselectable
    }

    /// §16.9 (changed 2026-12-02, user bug): the preset tab picks on any preset screen (also the tile marked
    /// `⇥ tab`) is the latest split placed on ANY monitor — independent of `choice`; nil when there is none or it is
    /// not in `presets`. `recentPresets` stays for display/diagnostics only.
    public func recentPreset(for choice: MonitorChoice, presets: [PresetKey: PresetGrid]) -> PresetKey? {
        guard let preset = lastPreset, presets[preset] != nil else { return nil }
        return preset
    }

    /// What the preset tab picks (and the tile marked `⇥ tab`), §16.12 / §16.16: the latest split on any monitor;
    /// with the wildcard on and nothing placed yet, the orientation default of the chosen monitor (landscape `2`,
    /// portrait `s`) when its orientation is known and that preset is configured.
    public func recentPreset(for choice: MonitorChoice, configuration: ZonepadConfiguration) -> PresetKey? {
        guard configuration.wildcardEnabled, lastPreset == nil else {
            return recentPreset(for: choice, presets: configuration.presets)
        }
        let index: Int? = switch choice {
        case .index(let i): i
        case .current: currentMonitor
        }
        guard let orientation = index.flatMap({ orientations[$0] }) else { return nil }
        let fallback: PresetKey = orientation == .portrait ? .s : .two
        return configuration.presets[fallback] == nil ? nil : fallback
    }
}

public enum InputStage: Equatable, Sendable {
    case idle
    case armed
    case observing
    case choosingPreset(MonitorChoice)
    case choosingZones(MonitorChoice, PresetKey)
    /// Favourite `index` of the context's list is previewed (§16.3).
    case cyclingFavorites(index: Int)
    /// Window hint labels are shown (§16.4).
    case hinting
    /// §17 ZP-40: the focus-control window picker is shown (the session's first stage, before the monitor numbers).
    case choosingWindow
    /// §17.8 ZP-55: the multi picker is shown; `selected` in selection order (= placement order).
    case choosingWindows(selected: [WindowRef])
}

public enum RejectReason: Equatable, Sendable {
    case monitorOutOfRange(Int)
    case presetUnavailable
    case zoneNotInPreset(Int)
    case notRectangle(Set<Int>)
    case unexpectedKey
    case noFavorites
    case zoneLocked(Int)
    case noFreeZone
    /// §16.9: tab on the preset screen with no recent preset for that monitor.
    case noRecentPreset
    /// §16.13: an arrow on the monitor numbers with no monitor in that direction.
    case noMonitorInDirection
    /// §16.13: an arrow on the preset or zone screen at the edge of the layout.
    case cursorAtEdge
    /// §17.8: return in the multi picker with no window picked.
    case nothingSelected
    /// §17.8: a zone already filled in this batch (`[multi] allow_same_zone = false`).
    case zoneFilled(Int)
    /// §20.1: `[keys] order` / `split_editor` (or `o` / `=`): the §16.18 / §16.17 editors are not built yet (Task 8).
    case editorNotBuilt
    /// §16.22 ZP-59: `target_fullscreen = "refuse"` and monitor `n` shows a full-screen app (a batch head stays).
    case targetFullScreen(Int)
}

public enum EndReason: Equatable, Sendable { case placed, cancelled, timedOut, focusedMonitor, focusedWindow }

public enum InputEffect: Equatable, Sendable {
    case beginSession
    case showObservation
    case showPresets(MonitorChoice)
    case showZones(MonitorChoice, PresetKey)
    /// Back to armed: the session continues but nothing is shown. Not emitted since §16.10 (back from the
    /// monitor numbers ends the session); kept so existing effect handlers still compile.
    case hideOverlay
    case preview(MonitorChoice, PresetKey, zones: Set<Int>, pending: Set<Int>)
    case reject(RejectReason)
    case place(ZoneAddress)
    case focusMonitor(MonitorChoice)
    case focus(Direction)
    case endSession(EndReason)
    case previewFavorite(index: Int, ZoneAddress)
    case showHints
    case focusHint(index: Int)
    /// §16.13 / §16.14: the monitor cursor is on monitor `n` (1-based) of the monitor numbers.
    case monitorCursor(Int)
    /// §16.13: the preset cursor is on `preset` of the preset screen for `monitor`.
    case presetCursor(MonitorChoice, PresetKey)
    /// §17 ZP-40: show the window picker (the effect side lists the windows and keeps that list for the pick).
    case showWindowPicker
    /// §17 ZP-40: raise + focus the picker's window with label `index` of `[focus_control] labels`; it becomes the
    /// session's target (the effect side beeps and cancels when that label has no window).
    case pickWindow(index: Int)
    /// §17.8: show the multi picker (the effect side lists the windows like `.showWindowPicker`; nothing picked yet).
    case showMultiPicker
    /// §17.8: the multi picker's selection changed (order badges in this order).
    case multiSelection([WindowRef])
    /// §17.8: these windows form the batch, in placement order; the first is the head (and the one focused at the end).
    case beginBatch([WindowRef])
    /// §17.8: the batch still to place (head first) and the zones of the shown zone screen this batch filled.
    case batchState(remaining: [WindowRef], filled: Set<Int>)
    /// §17.8: place the batch's head (the first of the last `.beginBatch` / `.batchState`) at the address.
    case placeBatchHead(ZoneAddress)
    /// §17.8: the batch is done: focus its first selected window.
    case focusBatchFirst
}

public struct InputResult: Equatable, Sendable {
    public var swallow: Bool
    public var effects: [InputEffect]
    public init(swallow: Bool, effects: [InputEffect]) { self.swallow = swallow; self.effects = effects }
}

public struct InputMachine: Sendable {
    public private(set) var configuration: ZonepadConfiguration
    public private(set) var stage: InputStage = .idle
    /// Time at which a modal stage times out; nil when idle or while a zone key is held.
    public private(set) var deadline: Millis?

    /// Configuration received during a session, applied right after it ends.
    private var pendingConfiguration: ZonepadConfiguration?

    /// Keys whose keyDown was swallowed and whose keyUp has not arrived yet.
    private var swallowedDown: Set<PhysicalKey> = []
    private var gesture = ZoneGesture()
    /// Set when a favourites cycle starts (grave with the prefix modifiers held): releasing them commits (cmd+tab style).
    private var commitOnRelease = false
    /// Zone stage: zone the tab / arrow cursor is on (§16.5, §16.13); nil until moved or after a zone digit.
    private var zoneCursor: Int?
    /// Monitor numbers: monitor the tab / arrow cursor is on (§16.13, §16.14); nil until moved in this stage.
    private var monitorCursor: Int?
    /// Set when the monitor cursor last moved with the prefix modifiers held: releasing them confirms it (§16.14).
    private var cursorCommitOnRelease = false
    /// Preset screen: preset the arrow cursor is on (§16.13); nil until the first arrow.
    private var presetCursor: PresetKey?
    /// §17.8: windows of the running batch still to place, head first; [] = no batch (single placement).
    public private(set) var batch: [WindowRef] = []
    /// §17.8: zones this batch filled, per zone screen (monitor choice + preset).
    private var filledByScreen: [ZoneScreen: Set<Int>] = [:]
    /// §17.8: windows of the running batch placed so far.
    private var batchPlaced = 0

    /// §17.8: zones of the shown zone screen this batch filled; [] outside a zone screen or a batch.
    public var filled: Set<Int> {
        guard case .choosingZones(let monitor, let preset) = stage else { return [] }
        return filledByScreen[ZoneScreen(monitor: monitor, preset: preset)] ?? []
    }

    public init(configuration: ZonepadConfiguration) { self.configuration = configuration }

    /// Applies immediately when idle; during a session the change waits until the session ends,
    /// so a gesture always finishes with the presets and timings it started with.
    public mutating func updateConfiguration(_ new: ZonepadConfiguration) {
        if stage == .idle {
            configuration = new
            pendingConfiguration = nil
        } else {
            pendingConfiguration = new
        }
    }

    /// Back to idle without placing (event tap disabled, permission lost), on `configuration`. Keys whose
    /// keyDown was swallowed stay recorded, so their keyUps are still swallowed instead of reaching an app
    /// that never saw the keyDown.
    public mutating func reset(configuration new: ZonepadConfiguration) {
        stage = .idle
        gesture = ZoneGesture()
        clearBatch()
        commitOnRelease = false
        clearCursors()
        deadline = nil
        pendingConfiguration = nil
        configuration = new
    }

    /// Ends a running session as cancelled (the effect side found nothing to act on); [] when idle.
    public mutating func cancel() -> [InputEffect] {
        stage == .idle ? [] : end(.cancelled)
    }

    public mutating func handle(_ event: InputEvent, monitorCount: Int) -> InputResult {
        handle(event, context: InputContext(monitorCount: monitorCount))
    }

    public mutating func handle(_ event: InputEvent, context: InputContext) -> InputResult {
        switch event {
        case .modifiers(let mods, let t):
            guard !mods.isSuperset(of: configuration.prefix.modifiers) else { return InputResult(swallow: false, effects: []) }
            if case .cyclingFavorites(let index) = stage, commitOnRelease {
                return InputResult(swallow: false, effects: commitFavorite(index, at: t, context: context))
            }
            // §16.14: releasing the prefix modifiers confirms a monitor cursor moved while they were held
            if stage == .observing, cursorCommitOnRelease, let n = monitorCursor {
                return InputResult(swallow: false, effects: chooseMonitor(.index(n), at: t))
            }
            return InputResult(swallow: false, effects: [])
        case .tick(let t):
            if stage != .idle, let d = deadline, t >= d {
                return InputResult(swallow: false, effects: end(.timedOut))
            }
            return InputResult(swallow: false, effects: [])
        case .keyUp(let key, let t):
            let swallow = swallowedDown.remove(key) != nil
            guard case .choosingZones(let monitor, let preset) = stage, swallow else {
                return InputResult(swallow: swallow, effects: [])
            }
            return InputResult(swallow: true, effects: zoneKeyUp(key, at: t, monitor: monitor, preset: preset, context: context))
        case .keyDown(let stroke, let t):
            if stage == .idle { return idleKeyDown(stroke, at: t) }
            swallowedDown.insert(stroke.key)
            if stroke.isRepeat { return InputResult(swallow: true, effects: []) }
            let effects = modalKeyDown(stroke, at: t, context: context)
            // §17.8: while a batch runs every key restarts the timeout (a held zone key keeps it off)
            if !batch.isEmpty, stage != .idle, deadline != nil { deadline = t + configuration.modalTimeoutMs }
            return InputResult(swallow: true, effects: effects)
        }
    }

    // MARK: - idle

    /// Whether `s` is a chord the idle stage acts on (picker, prefix or a focus chord) — what the §18.8 license
    /// gate lets through to the app instead of starting a session.
    public func isIdleChord(_ s: KeyStroke) -> Bool {
        let chord = KeyChord(modifiers: s.modifiers, key: s.key)
        return chord == configuration.focusControlPrefix || chord == configuration.prefix
            || Direction.allCases.contains { configuration.focus[$0] == chord }
    }

    private mutating func idleKeyDown(_ s: KeyStroke, at t: Millis) -> InputResult {
        if s.isRepeat {
            // a held chord that started (or ended) a session keeps being swallowed, but never re-triggers
            return InputResult(swallow: swallowedDown.contains(s.key), effects: [])
        }
        let chord = KeyChord(modifiers: s.modifiers, key: s.key)
        // §17.3: idle only — inside a session grave is the favourites cycle (§16.3), whatever modifiers are down
        if chord == configuration.focusControlPrefix {
            swallowedDown.insert(s.key)
            enter(.choosingWindow, at: t)
            return InputResult(swallow: true, effects: [.beginSession, .showWindowPicker])
        }
        if chord == configuration.prefix {
            swallowedDown.insert(s.key)
            if configuration.showOnPrefix {
                enter(.observing, at: t)
                return InputResult(swallow: true, effects: [.beginSession, .showObservation])
            }
            enter(.armed, at: t)
            return InputResult(swallow: true, effects: [.beginSession])
        }
        if let dir = Direction.allCases.first(where: { configuration.focus[$0] == chord }) {
            swallowedDown.insert(s.key)
            return InputResult(swallow: true, effects: [.focus(dir)])
        }
        // a new press of a key still recorded as swallowed means its keyUp was lost (tap disabled): forget it
        swallowedDown.remove(s.key)
        return InputResult(swallow: false, effects: [])
    }

    // MARK: - modal stages (keys matched by keycode, modifiers ignored except shift on tab)

    private mutating func modalKeyDown(_ stroke: KeyStroke, at t: Millis, context: InputContext) -> [InputEffect] {
        let key = stroke.key
        let backwards = stroke.modifiers.contains(.shift)
        let keys = configuration.keys
        // §20.1: `[keys] confirm` (space) confirms wherever return does; the `[keys]` clash check keeps it off other keys
        let confirm = keys.isConfirm(key)
        // §16.10: esc and delete both step back one stage
        if key == .escape || key == .delete { return back(at: t) }
        switch stage {
        case .idle:
            return []
        case .hinting:
            guard let i = configuration.focusControlLabels.firstIndex(of: key) else { return [.reject(.unexpectedKey)] }
            return [.focusHint(index: i)] + end(.focusedWindow)
        case .choosingWindow:
            // §17.3: a label key picks its window, then the monitor numbers for it; other keys beep
            guard let i = configuration.focusControlLabels.firstIndex(of: key),
                  context.pickerWindowCount.map({ i < $0 }) ?? true else { return [.reject(.unexpectedKey)] }
            enter(.observing, at: t)
            return [.pickWindow(index: i), .showObservation]
        case .choosingWindows(let selected):
            return multiPickerKey(key, selected: selected, at: t, context: context)
        case .armed:
            if key == configuration.prefix.key {
                enter(.observing, at: t)
                return [.showObservation]
            }
            return monitorKey(key, at: t, context: context)
        case .observing:
            // §16.14: grave starts the favourites cycle; tab and the arrows move the monitor cursor
            if key == .grave {
                // §17.8: a favourite would place one window outside the deck's order: not while a batch runs
                guard batch.isEmpty else { return [.reject(.unexpectedKey)] }
                return startCycle(stroke, backwards: backwards, at: t, context: context)
            }
            if key == .tab { return monitorCursorTab(stroke, backwards: backwards, at: t, context: context) }
            if let dir = SpatialCursor.direction(of: key) { return monitorCursorArrow(stroke, dir, at: t, context: context) }
            if confirm, let n = monitorCursor { return chooseMonitor(.index(n), at: t) }
            if key == configuration.prefix.key { return [] }
            if configuration.multi.enabled, key == keys.multi {
                // §17.8: the multi picker; a batch still running is replaced by the new selection
                clearBatch()
                enter(.choosingWindows(selected: []), at: t)
                return [.showMultiPicker]
            }
            if let dir = observationDirection(for: key) {
                enter(.observing, at: t)  // the session stays; the next placement targets the new focus
                return [.focus(dir)]
            }
            if key == .f {
                enter(.hinting, at: t)
                return [.showHints]
            }
            if keys.isOrder(key) { return [.reject(.editorNotBuilt)] }  // §16.18 order editor: Task 8
            return monitorKey(key, at: t, context: context)
        case .cyclingFavorites(let index):
            if key == .tab {
                let favs = context.favorites
                guard !favs.isEmpty else { return noFavoritesLeft(at: t) }
                let n = favs.count, i = min(index, n - 1)
                let next = backwards ? (i - 1 + n) % n : (i + 1) % n
                enter(.cyclingFavorites(index: next), at: t)
                return [.previewFavorite(index: next, favs[next])]
            }
            if confirm { return commitFavorite(index, at: t, context: context) }
            return monitorKey(key, at: t, context: context)  // a digit drops the cycle for the 4-step flow
        case .choosingPreset(let monitor):
            if key == .tab { return recentPresetTab(monitor, backwards: backwards, at: t, context: context) }
            if let dir = SpatialCursor.direction(of: key) { return presetCursorArrow(dir, monitor: monitor, at: t, context: context) }
            if confirm {
                // §16.13: a shown cursor picks its preset; never moved → the v1 focus-the-monitor behaviour
                if let preset = presetCursor { return enterZones(monitor, preset, at: t) }
                return [.focusMonitor(monitor)] + end(.focusedMonitor)
            }
            if keys.isSplitEditor(key) { return [.reject(.editorNotBuilt)] }  // §16.17 split editor: Task 8
            guard let preset = PresetKey(physicalKey: key) else { return [.reject(.unexpectedKey)] }
            guard configuration.presets[preset] != nil else { return [.reject(.presetUnavailable)] }
            return enterZones(monitor, preset, at: t)
        case .choosingZones(let monitor, let preset):
            // §17.8: the skip key drops the deck's head (it stays where it is)
            if !batch.isEmpty, key == configuration.multi.skipKey {
                guard gesture.held.isEmpty else { return [.reject(.unexpectedKey)] }
                batch.removeFirst()
                if batch.isEmpty { return finishBatch() }
                enter(.choosingZones(monitor, preset), at: t)
                return [.batchState(remaining: batch, filled: filled), .showZones(monitor, preset)]
            }
            if key == .tab { return moveZoneCursor(backwards: backwards, at: t, monitor: monitor, preset: preset, context: context) }
            if let dir = SpatialCursor.direction(of: key) {
                return zoneCursorArrow(dir, at: t, monitor: monitor, preset: preset, context: context)
            }
            if confirm {
                guard gesture.held.isEmpty, let zone = zoneCursor else { return [.reject(.unexpectedKey)] }
                guard !context.locked.contains(zone) else { return [.reject(.zoneLocked(zone))] }
                return place(ZoneAddress(monitor: monitor, preset: preset, zones: [zone]), at: t, context: context)
            }
            // §16.20: only the characters the grid wrote are zone keys (physical keys; `4` is no key in 123/qwe)
            guard let grid = configuration.presets[preset], let zone = grid.zone(forKey: key) else {
                guard let slot = ZoneSlots.slot(for: key) else { return [.reject(.unexpectedKey)] }
                let inGrid = configuration.presets[preset]?.zones.contains(slot) ?? false
                return [.reject(inGrid ? .unexpectedKey : .zoneNotInPreset(slot))]
            }
            // a locked zone never joins the gesture; its keyUp is swallowed and ignored
            guard !context.locked.contains(zone) else { return [.reject(.zoneLocked(zone))] }
            guard !blockedByBatch(context).contains(zone) else { return [.reject(.zoneFilled(zone))] }  // §17.8, same way
            zoneCursor = nil
            return zoneKeyDown(zone, grid: grid, monitor: monitor, preset: preset)
        }
    }

    /// Digit → preset stage of that monitor (0 = current); anything else is unexpected.
    private mutating func monitorKey(_ key: PhysicalKey, at t: Millis, context: InputContext) -> [InputEffect] {
        guard let n = monitorNumber(for: key) else { return [.reject(.unexpectedKey)] }
        let choice: MonitorChoice
        if n == 0 {
            // §17.8: in a batch `0` is fixed to the head's monitor number, so the zone screen stays on that monitor
            // when the next head lives elsewhere
            if !batch.isEmpty, let c = context.currentMonitor, (1...max(1, context.monitorCount)).contains(c) {
                choice = .index(c)
            } else {
                choice = .current
            }
        } else if n <= context.monitorCount {
            choice = .index(n)
        } else {
            return [.reject(.monitorOutOfRange(n))]
        }
        return chooseMonitor(choice, at: t)
    }

    private mutating func chooseMonitor(_ choice: MonitorChoice, at t: Millis) -> [InputEffect] {
        enter(.choosingPreset(choice), at: t)
        return [.showPresets(choice)]
    }

    /// §20.1: in-session direction focus is `[keys] session_focus` (`a s w d`) with the `h j k l` alias; the arrows
    /// move the monitor cursor (§16.13).
    private func observationDirection(for key: PhysicalKey) -> Direction? {
        configuration.keys.sessionDirection(for: key)
    }

    // MARK: - monitor cursor (§16.13, §16.14)

    /// tab = next monitor, shift+tab = previous, wrapping. The first tab of the stage starts from the current monitor
    /// and, with the wildcard on, jumps to the empty monitor when there is one (§16.12).
    private mutating func monitorCursorTab(_ stroke: KeyStroke, backwards: Bool, at t: Millis,
                                           context: InputContext) -> [InputEffect] {
        let n = context.monitorCount
        guard n > 0 else { return [.reject(.unexpectedKey)] }
        let next: Int
        if monitorCursor == nil, !backwards, configuration.wildcardEnabled,
           let w = context.wildcardMonitor, (1...n).contains(w) {
            next = w
        } else if let base = monitorCursor ?? context.currentMonitor.flatMap({ (1...n).contains($0) ? $0 : nil }) {
            next = backwards ? (base - 2 + n) % n + 1 : base % n + 1
        } else {
            next = backwards ? n : 1
        }
        return moveMonitorCursor(to: next, stroke, at: t)
    }

    /// Arrow = the nearest monitor whose centre lies within ±45° of that direction; no wrap. Without a cursor or a
    /// known current monitor the first arrow only shows the cursor on monitor 1.
    private mutating func monitorCursorArrow(_ stroke: KeyStroke, _ direction: Direction, at t: Millis,
                                             context: InputContext) -> [InputEffect] {
        let n = min(context.monitorCount, context.monitorFrames.count)
        guard n > 0 else { return [.reject(.noMonitorInDirection)] }
        guard let base = monitorCursor ?? context.currentMonitor, (1...n).contains(base) else {
            return moveMonitorCursor(to: 1, stroke, at: t)
        }
        let frames = context.monitorFrames
        let from = frames[base - 1]
        let candidates = (1...n).filter { $0 != base }.map { (id: $0, x: frames[$0 - 1].midX, y: frames[$0 - 1].midY) }
        guard let next = SpatialCursor.nearest(from: (from.midX, from.midY), direction: direction, candidates: candidates) else {
            return [.reject(.noMonitorInDirection)]
        }
        return moveMonitorCursor(to: next, stroke, at: t)
    }

    private mutating func moveMonitorCursor(to n: Int, _ stroke: KeyStroke, at t: Millis) -> [InputEffect] {
        monitorCursor = n
        let prefixMods = configuration.prefix.modifiers
        cursorCommitOnRelease = !prefixMods.isEmpty && stroke.modifiers.isSuperset(of: prefixMods)
        deadline = t + configuration.modalTimeoutMs
        return [.monitorCursor(n)]
    }

    // MARK: - preset and zone arrows (§16.13)

    /// The first arrow shows the cursor on the tab preset (or the first configured key from `1`); later arrows step
    /// on the 3×3 layout over configured presets, stopping at the edge.
    private mutating func presetCursorArrow(_ direction: Direction, monitor: MonitorChoice, at t: Millis,
                                            context: InputContext) -> [InputEffect] {
        let available = Set(configuration.presets.keys)
        let next: PresetKey
        if let c = presetCursor {
            guard let p = SpatialCursor.preset(from: c, direction: direction, available: available) else {
                return [.reject(.cursorAtEdge)]
            }
            next = p
        } else if let recent = context.recentPreset(for: monitor, configuration: configuration) {
            next = recent
        } else if let first = SpatialCursor.presetLayout.joined().first(where: available.contains) {
            next = first
        } else {
            return [.reject(.presetUnavailable)]
        }
        presetCursor = next
        deadline = t + configuration.modalTimeoutMs
        return [.presetCursor(monitor, next)]
    }

    /// The zone cursor (shared with tab) moves to the nearest free zone in that direction by cell centres; the first
    /// arrow shows it on the first free zone, like tab.
    private mutating func zoneCursorArrow(_ direction: Direction, at t: Millis, monitor: MonitorChoice, preset: PresetKey,
                                          context: InputContext) -> [InputEffect] {
        guard gesture.held.isEmpty, let grid = configuration.presets[preset] else { return [.reject(.unexpectedKey)] }
        let blocked = context.locked.union(blockedByBatch(context))
        let free = grid.readingOrder.filter { !blocked.contains($0) }
        guard let first = free.first else { return [.reject(.noFreeZone)] }
        func centre(_ z: Int) -> (x: Double, y: Double)? {
            grid.cells(of: z).map { (Double($0.col) + Double($0.width) / 2, Double($0.row) + Double($0.height) / 2) }
        }
        let next: Int
        if let c = zoneCursor, let from = centre(c) {
            let candidates = free.filter { $0 != c }.compactMap { z in centre(z).map { (id: z, x: $0.x, y: $0.y) } }
            guard let z = SpatialCursor.nearest(from: from, direction: direction, candidates: candidates) else {
                return [.reject(.cursorAtEdge)]
            }
            next = z
        } else {
            next = first
        }
        zoneCursor = next
        deadline = t + configuration.modalTimeoutMs
        return [.preview(monitor, preset, zones: [next], pending: [])]
    }

    // MARK: - favourites cycle (§16.3)

    private mutating func startCycle(_ stroke: KeyStroke, backwards: Bool, at t: Millis, context: InputContext) -> [InputEffect] {
        let favs = context.favorites
        guard !favs.isEmpty else { return [.reject(.noFavorites)] }
        let prefixMods = configuration.prefix.modifiers
        // only a grave pressed while the prefix modifiers are still down commits on their release
        commitOnRelease = !prefixMods.isEmpty && stroke.modifiers.isSuperset(of: prefixMods)
        let i = backwards ? favs.count - 1 : 0
        enter(.cyclingFavorites(index: i), at: t)
        return [.previewFavorite(index: i, favs[i])]
    }

    private mutating func commitFavorite(_ index: Int, at t: Millis, context: InputContext) -> [InputEffect] {
        let favs = context.favorites
        guard !favs.isEmpty else { return noFavoritesLeft(at: t) }
        return [.place(favs[min(index, favs.count - 1)])] + end(.placed)
    }

    /// The list emptied during a cycle (monitor unplugged, zones locked): back to the monitor numbers.
    private mutating func noFavoritesLeft(at t: Millis) -> [InputEffect] {
        enter(.observing, at: t)
        return [.reject(.noFavorites), .showObservation]
    }

    // MARK: - tab in the preset and zone stages (§16.5)

    /// §16.9: tab picks the monitor's most recent preset; shift+tab has no meaning here.
    private mutating func recentPresetTab(_ monitor: MonitorChoice, backwards: Bool, at t: Millis,
                                          context: InputContext) -> [InputEffect] {
        guard !backwards else { return [.reject(.unexpectedKey)] }
        guard let preset = context.recentPreset(for: monitor, configuration: configuration) else {
            return [.reject(.noRecentPreset)]
        }
        return enterZones(monitor, preset, at: t)
    }

    private mutating func moveZoneCursor(backwards: Bool, at t: Millis, monitor: MonitorChoice, preset: PresetKey,
                                         context: InputContext) -> [InputEffect] {
        guard gesture.held.isEmpty, let grid = configuration.presets[preset] else { return [.reject(.unexpectedKey)] }
        let blocked = context.locked.union(blockedByBatch(context))
        let free = grid.readingOrder.filter { !blocked.contains($0) }  // §16.20: reading order
        guard let first = free.first, let last = free.last else { return [.reject(.noFreeZone)] }
        let next: Int
        if let c = zoneCursor {
            // the cursor's place in reading order (a locked cursor zone still has one)
            let order = grid.readingOrder
            let pos = order.firstIndex(of: c) ?? -1
            let rank = { (z: Int) in order.firstIndex(of: z) ?? -1 }
            next = backwards ? (free.last(where: { rank($0) < pos }) ?? last) : (free.first(where: { rank($0) > pos }) ?? first)
        } else {
            next = backwards ? last : first
        }
        zoneCursor = next
        deadline = t + configuration.modalTimeoutMs
        return [.preview(monitor, preset, zones: [next], pending: [])]
    }

    /// §16.10: one stage back; the monitor numbers (and the silent armed stage) are the first stage, so the
    /// session ends there instead of hiding while it keeps swallowing keys.
    private mutating func back(at t: Millis) -> [InputEffect] {
        switch stage {
        case .idle, .armed, .observing, .choosingWindow, .choosingWindows:
            return end(.cancelled)  // §17.8: esc in the multi picker ends the session, the selection is dropped
        case .choosingPreset, .cyclingFavorites, .hinting:
            enter(.observing, at: t)
            return [.showObservation]
        case .choosingZones(let monitor, _):
            enter(.choosingPreset(monitor), at: t)
            return [.showPresets(monitor)]
        }
    }

    private mutating func enter(_ next: InputStage, at t: Millis) {
        stage = next
        gesture = ZoneGesture()
        clearCursors()  // §16.13: every stage change (esc back included) starts without a cursor
        // §16.10: no timeout while a cycle waits for the prefix modifiers' release (they are held: releasing commits)
        if case .cyclingFavorites = next, commitOnRelease {
            deadline = nil
        } else {
            deadline = t + configuration.modalTimeoutMs
        }
    }

    private mutating func end(_ reason: EndReason) -> [InputEffect] {
        stage = .idle
        gesture = ZoneGesture()
        clearBatch()
        commitOnRelease = false
        clearCursors()
        deadline = nil
        if let next = pendingConfiguration {
            configuration = next
            pendingConfiguration = nil
        }
        return [.endSession(reason)]
    }

    private mutating func clearCursors() {
        zoneCursor = nil
        monitorCursor = nil
        cursorCommitOnRelease = false
        presetCursor = nil
    }

    // MARK: - multi-mapping (§17.8 ZP-55)

    /// The multi picker: a label key picks its window or, picked already, drops it (later picks move up); return
    /// with one window = the single flow (§17.3), with more = a batch; other keys beep.
    private mutating func multiPickerKey(_ key: PhysicalKey, selected: [WindowRef], at t: Millis,
                                         context: InputContext) -> [InputEffect] {
        if configuration.keys.isConfirm(key) {
            guard let first = selected.first else { return [.reject(.nothingSelected)] }
            enter(.observing, at: t)
            if selected.count == 1 { return [.pickWindow(index: first), .showObservation] }
            batch = selected
            return [.beginBatch(selected), .showObservation]
        }
        guard let i = configuration.focusControlLabels.firstIndex(of: key),
              context.pickerWindowCount.map({ i < $0 }) ?? true,
              !context.pickerUnselectable.contains(i) else { return [.reject(.unexpectedKey)] }
        var next = selected
        if let j = next.firstIndex(of: i) { next.remove(at: j) } else { next.append(i) }
        stage = .choosingWindows(selected: next)
        deadline = t + configuration.modalTimeoutMs
        return [.multiSelection(next)]
    }

    /// The zone screen of `preset` on `monitor`; in a batch with the deck state first, and refused (staying on the
    /// preset screen) when this batch already filled every zone of that screen.
    private mutating func enterZones(_ monitor: MonitorChoice, _ preset: PresetKey, at t: Millis) -> [InputEffect] {
        guard !batch.isEmpty else {
            enter(.choosingZones(monitor, preset), at: t)
            return [.showZones(monitor, preset)]
        }
        let done = filledByScreen[ZoneScreen(monitor: monitor, preset: preset)] ?? []
        if let grid = configuration.presets[preset], freeZones(grid, locked: [], filled: done).isEmpty {
            return [.reject(.noFreeZone)]
        }
        enter(.choosingZones(monitor, preset), at: t)
        return [.batchState(remaining: batch, filled: done), .showZones(monitor, preset)]
    }

    /// A decided placement: outside a batch place and end; in a batch place the head, record its zones and stay on
    /// the zone screen for the next head — back to the preset screen when no zone is left, the end after the last.
    private mutating func place(_ address: ZoneAddress, at t: Millis, context: InputContext) -> [InputEffect] {
        guard !batch.isEmpty else { return [.place(address)] + end(.placed) }
        // §16.22 해석 B: a monitor showing a full-screen app refuses the head, which stays the head of the deck
        if configuration.targetFullScreen == .refuse {
            let n: Int? = switch address.monitor {
            case .index(let i): i
            case .current: context.currentMonitor
            }
            if let n, context.fullScreenMonitors.contains(n) {
                gesture = ZoneGesture()
                zoneCursor = nil
                deadline = t + configuration.modalTimeoutMs
                return [.reject(.targetFullScreen(n)), .showZones(address.monitor, address.preset)]
            }
        }
        let screen = ZoneScreen(monitor: address.monitor, preset: address.preset)
        let done = filledByScreen[screen] ?? []
        // zones filled on this screen and zones the batch's earlier windows cover (from the effect side)
        if !configuration.multi.allowSameZone, let hit = address.zones.intersection(done.union(context.batchCovered)).min() {
            gesture = ZoneGesture()
            zoneCursor = nil
            deadline = t + configuration.modalTimeoutMs
            return [.reject(.zoneFilled(hit)), .showZones(address.monitor, address.preset)]
        }
        batch.removeFirst()
        batchPlaced += 1
        let now = done.union(address.zones)
        filledByScreen[screen] = now
        if batch.isEmpty { return [.placeBatchHead(address)] + finishBatch() }
        let effects: [InputEffect] = [.placeBatchHead(address), .batchState(remaining: batch, filled: now)]
        if let grid = configuration.presets[address.preset],
           freeZones(grid, locked: context.locked, filled: now.union(context.batchCovered)).isEmpty {
            enter(.choosingPreset(address.monitor), at: t)
            return effects + [.reject(.noFreeZone), .showPresets(address.monitor)]
        }
        enter(.choosingZones(address.monitor, address.preset), at: t)
        return effects + [.showZones(address.monitor, address.preset)]
    }

    /// The effect side found these batch windows closed or minimized: they leave the deck quietly. The zone screen
    /// is shown again (when no zone key is held) so the deck redraws; an emptied batch ends the session.
    public mutating func dropFromBatch(_ refs: Set<WindowRef>) -> [InputEffect] {
        guard !batch.isEmpty else { return [] }
        let next = batch.filter { !refs.contains($0) }
        guard next != batch else { return [] }
        batch = next
        if batch.isEmpty { return finishBatch() }
        var effects: [InputEffect] = [.batchState(remaining: batch, filled: filled)]
        if case .choosingZones(let monitor, let preset) = stage, gesture.held.isEmpty, gesture.decision == nil {
            zoneCursor = nil
            effects.append(.showZones(monitor, preset))
        }
        return effects
    }

    /// §16.22 해석 B: the effect side refused the head placed at `address` (its monitor turned full screen after the
    /// context was read): it is the head again and its zones are free again; the zone screen is shown again when no
    /// zone key is held. Nothing once the batch is over (the last window ended the session).
    public mutating func returnBatchHead(_ ref: WindowRef, from address: ZoneAddress) -> [InputEffect] {
        guard !batch.isEmpty, stage != .idle, !batch.contains(ref) else { return [] }
        batch.insert(ref, at: 0)
        batchPlaced -= 1
        // without `allow_same_zone` no other window of the batch filled these zones on this screen
        filledByScreen[ZoneScreen(monitor: address.monitor, preset: address.preset)]?.subtract(address.zones)
        var effects: [InputEffect] = [.batchState(remaining: batch, filled: filled)]
        if case .choosingZones(let monitor, let preset) = stage, gesture.held.isEmpty, gesture.decision == nil {
            zoneCursor = nil
            effects.append(.showZones(monitor, preset))
        }
        return effects
    }

    /// The batch ran out: focus its first window when something was placed, else just end.
    private mutating func finishBatch() -> [InputEffect] {
        batchPlaced > 0 ? [.focusBatchFirst] + end(.placed) : end(.cancelled)
    }

    /// Zones of the shown screen a batch window may not take — filled on this screen earlier in this batch, or
    /// covered by a window the batch placed on another screen (`context.batchCovered`) — unless allowed.
    private func blockedByBatch(_ context: InputContext) -> Set<Int> {
        batch.isEmpty || configuration.multi.allowSameZone ? [] : filled.union(context.batchCovered)
    }

    private func freeZones(_ grid: PresetGrid, locked: Set<Int>, filled: Set<Int>) -> [Int] {
        let blocked = configuration.multi.allowSameZone ? locked : locked.union(filled)
        return grid.zones.filter { !blocked.contains($0) }
    }

    private mutating func clearBatch() {
        batch = []
        filledByScreen = [:]
        batchPlaced = 0
    }

    // MARK: - zone gesture (§5.4)

    private mutating func zoneKeyDown(_ zone: Int, grid: PresetGrid, monitor: MonitorChoice, preset: PresetKey) -> [InputEffect] {
        guard !gesture.held.contains(zone) else { return [] }
        gesture.held.insert(zone)
        deadline = nil
        guard gesture.decision == nil else { return [] }  // anchor already released: extra keys are ignored
        if gesture.anchor == nil {
            gesture.anchor = zone
        }
        gesture.releasedAt[zone] = nil
        return refreshPreview(grid: grid, monitor: monitor, preset: preset)
    }

    private mutating func zoneKeyUp(_ key: PhysicalKey, at t: Millis, monitor: MonitorChoice, preset: PresetKey,
                                    context: InputContext) -> [InputEffect] {
        // the preset key's own keyUp (it chose this preset) is never held, so it is no zone release (§16.20)
        guard let grid = configuration.presets[preset], let zone = grid.zone(forKey: key), gesture.held.contains(zone),
              let anchor = gesture.anchor else { return [] }
        gesture.held.remove(zone)
        if gesture.decision == nil {
            if zone == anchor {
                let grace = configuration.mergeReleaseGraceMs
                let nearlySimultaneous = gesture.releasedAt.filter { t - $0.value <= grace }.keys
                gesture.decision = gesture.held.union([anchor]).union(nearlySimultaneous)
            } else {
                gesture.releasedAt[zone] = t  // the anchor is still down, so the preview stays live
                return refreshPreview(grid: grid, monitor: monitor, preset: preset)
            }
        }
        guard gesture.held.isEmpty, let decision = gesture.decision else { return [] }
        if let placed = grid.enclosingZones(for: decision) {
            return place(ZoneAddress(monitor: monitor, preset: preset, zones: placed), at: t, context: context)
        }
        gesture = ZoneGesture()
        deadline = t + configuration.modalTimeoutMs
        return [.reject(.notRectangle(decision)), .showZones(monitor, preset)]
    }

    /// Emits one `.preview` when the shown shape or the pending set changes.
    private mutating func refreshPreview(grid: PresetGrid, monitor: MonitorChoice, preset: PresetKey) -> [InputEffect] {
        let selection = gesture.held  // anchor is held while the preview is live
        // §16.11: the shown shape is always the enclosing rectangle; nothing stays pending
        let shown = grid.enclosingZones(for: selection) ?? selection
        let next = Preview(zones: shown, pending: [])
        guard next != gesture.preview else { return [] }
        gesture.preview = next
        return [.preview(monitor, preset, zones: next.zones, pending: next.pending)]
    }
}

/// §17.8: one zone screen of a batch (zones filled are remembered per screen).
private struct ZoneScreen: Hashable, Sendable {
    var monitor: MonitorChoice
    var preset: PresetKey
}

private struct Preview: Equatable, Sendable {
    var zones: Set<Int>
    var pending: Set<Int>
}

private struct ZoneGesture: Sendable {
    /// First zone key pressed; always part of the selection while held.
    var anchor: Int?
    /// Valid zone keys currently down (including the anchor).
    var held: Set<Int> = []
    /// Non-anchor keys released while the anchor was still down, for the release grace window.
    var releasedAt: [Int: Millis] = [:]
    /// Selection fixed at the anchor's keyUp; placement waits until every key is up.
    var decision: Set<Int>?
    var preview: Preview?
}
