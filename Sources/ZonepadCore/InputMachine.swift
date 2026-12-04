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

    /// §16.25 ZP-104: keypad Enter (76) read as return (36) — its keyDown and its keyUp alike, so a swallowed keyDown's
    /// keyUp is still found. The app still receives the original event when it is not swallowed.
    var keypadEnterAsReturn: InputEvent {
        switch self {
        case .keyDown(let s, let t) where s.key == .keypadEnter:
            return .keyDown(KeyStroke(key: .returnKey, modifiers: s.modifiers, isRepeat: s.isRepeat), at: t)
        case .keyUp(.keypadEnter, let t): return .keyUp(.returnKey, at: t)
        default: return self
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
    /// §16.18: display UUIDs in the current order (index 0 = monitor 1), for the order editor; [] = not known (the
    /// editor is refused).
    public var monitorIDs: [String] = []
    /// §16.23 ZP-69: zones of the shown preset a pinned window holds under `on_occupied = swap | overlap` — they can be
    /// placed into (keys, arrows) and come after the free zones in the tab cycle. Under `block` they are `locked`.
    public var occupied: Set<Int> = []
    /// §21.3 (Task 9 fix round 3): a notice (ZE901) waits for an answer — `[keys] notice` on the monitor numbers
    /// selects it; false = that key beeps.
    public var noticePending = false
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
    /// §16.17 ZP-46: the preset card asks which slot to edit (`[keys] split_editor` on the preset screen, or the menu).
    case choosingSplitSlot(MonitorChoice)
    /// §16.17: the split editor for `PresetKey`, previewed on `MonitorChoice`.
    case editingSplit(MonitorChoice, PresetKey)
    /// §16.18 ZP-47: the monitor order editor.
    case orderingMonitors
    /// §21.3 (Task 9 fix rounds 3–4): `[keys] notice` selected the pending notice; return / confirm = its primary
    /// choice, `x` = close, esc / delete = back to the monitor numbers (the notice stays pending).
    case answeringNotice
    /// §30 ZP-108: two monitor keys pressed together — the swap of monitors (a, b) waits for both keys to go up.
    case hotswapping(Int, Int)

    /// The editor stages wait `InputMachine.editorTimeoutMs`, not the modal timeout.
    var isEditor: Bool {
        switch self {
        case .choosingSplitSlot, .editingSplit, .orderingMonitors: true
        default: false
        }
    }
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
    /// §20.1: the editors before Task 8 built them; not emitted any more (kept so existing handlers compile).
    case editorNotBuilt
    /// §16.17 / §16.18: `config.toml` sets this preset key or `[monitors] order` (not "custom"), which wins over the editor.
    case fixedByConfigFile
    /// §16.17: the split editor's grid is not valid (a zone that is no rectangle, an empty cell).
    case invalidSplit
    /// §16.22 ZP-59: `target_fullscreen = "refuse"` and monitor `n` shows a full-screen app (a batch head stays).
    case targetFullScreen(Int)
}

/// `edited`: an editor opened from the menu or the CLI saved (§16.17 / §16.18).
public enum EndReason: Equatable, Sendable {
    case placed, cancelled, timedOut, focusedWindow, edited, answeredNotice, unlocked
    /// §30 ZP-108: two monitors swapped their windows.
    case hotswapped
}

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
    /// §17.8 (2026-12-03): the batch's head (the first of the last `.beginBatch` / `.batchState`) gets its place at the
    /// address — nothing moves yet; every window with a place moves together at `.commitBatch`.
    case assignBatchHead(ZoneAddress)
    /// §17.8 (2026-12-03): the batch is over (the last place set, the finish key, the skip key emptied the deck):
    /// every window with a place moves to it at once, all moves starting together.
    case commitBatch
    /// §17.8: the batch is done: focus its first selected window.
    case focusBatchFirst
    /// §16.17: the preset card asking which slot to edit, on `MonitorChoice`.
    case showSplitSlots(MonitorChoice)
    /// §16.17: the split editor (its state as shown) for the slot, previewed on the monitor.
    case showSplitEditor(MonitorChoice, PresetKey, SplitEditor)
    /// §16.17: write this split to `layouts.toml` (the machine already uses it).
    case saveSplit(PresetKey, PresetGrid)
    /// §16.17: drop this slot from `layouts.toml` (custom slots empty, the nine go back to their defaults).
    case clearSplit(PresetKey)
    /// §16.18: the order editor (its state as shown).
    case showMonitorOrder(MonitorOrderEditor)
    /// §16.18: write this display order (UUIDs) to `layouts.toml` (the machine already uses it).
    case saveMonitorOrder([String])
    /// §16.18: drop the editor's order from `layouts.toml` (back to the base order).
    case resetMonitorOrder
    /// §21.3: the pending notice's choice (true = primary, false = close), from `[keys] notice` then return / esc.
    case answerNotice(Bool)
    /// §23.1 ZP-80: `[keys] mode_cycle` (idle): every monitor to the next window mode, with a short HUD.
    case cycleWindowMode
    /// §23.3 ZP-82: `[keys] unlock` on the monitor numbers: the session's window leaves the locked mode.
    case unlockTarget
    /// §30 ZP-108: the monitor numbers with ⇄ on monitors a and b (1-based) while the chord is held.
    case showHotswap(Int, Int)
    /// §30 ZP-108: swap the windows of monitors a and b (1-based).
    case hotswap(Int, Int)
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
    private var modalDeadline: Millis?
    /// When the next `.tick` is due: the modal timeout, or sooner a §30.10 wake (a held-back preset screen, a
    /// hotswap chord whose keys are let go one after the other); nil = no tick needed.
    public var deadline: Millis? {
        let wakes = [modalDeadline, pendingReveal?.at, hotswapRelease.map { $0.at + hotswapReleaseMs }].compactMap { $0 }
        return wakes.min()
    }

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
    /// §17.8: windows of the running batch that got a place so far (they move together at the end).
    private var batchAssigned = 0
    /// §16.17 / §16.18: the open editor's state; nil outside its stage.
    private var splitEditor: SplitEditor?
    private var orderEditor: MonitorOrderEditor?
    /// The open editor came from the menu or the CLI (no session screen behind it): leaving it ends the session.
    private var editorFromIdle = false
    /// §30: the monitor key that just chose a monitor (its keyDown time, the monitor it names; nil = `0` with no
    /// current monitor) — a second monitor key within `[hotswap] chord_ms` while it is held makes the hotswap chord.
    private var monitorChord: (key: PhysicalKey, monitor: Int?, at: Millis)?
    /// §30: the two physical keys of the hotswap chord and the monitor each names; the swap runs when neither is down.
    private var hotswapKeys: [PhysicalKey: Int] = [:]
    /// §30.10 ③: the preset screen a monitor key chose, held back while that key is down within `chord_ms` (no flash
    /// of presets before a chord); shown at `at`, when `key` goes up, or with the next key. `id` tells a new one apart.
    private var pendingReveal: (choice: MonitorChoice, key: PhysicalKey, at: Millis, id: Int)?
    private var revealSerial = 0
    /// §30.10 ④: one chord key went up at `at` while the other (`held`, naming `monitor`) is still down.
    private var hotswapRelease: (at: Millis, held: PhysicalKey, monitor: Int)?
    /// §30.10 ④ [제안]: both chord keys going up within this many ms of each other run the swap; later = cancel.
    private var hotswapReleaseMs: Millis { Millis(configuration.hotswap.releaseMs) }  // §32 `release_ms`

    /// §16.17 / §16.18: an editor stage waits this long for the next key (the 3 s modal timeout is too short to draw).
    public static let editorTimeoutMs = 60_000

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
        monitorChord = nil
        hotswapKeys = [:]
        pendingReveal = nil
        hotswapRelease = nil
        clearBatch()
        clearEditors()
        commitOnRelease = false
        clearCursors()
        modalDeadline = nil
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
        switch event.keypadEnterAsReturn {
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
            if let wake = hotswapWake(at: t) { return InputResult(swallow: false, effects: wake) }
            if stage != .idle, let d = modalDeadline, t >= d {
                return InputResult(swallow: false, effects: end(.timedOut))
            }
            return InputResult(swallow: false, effects: [])
        case .keyUp(let key, let t):
            let swallow = swallowedDown.remove(key) != nil
            if case .hotswapping(let a, let b) = stage, swallow, let monitor = hotswapKeys[key] {
                return InputResult(swallow: true, effects: hotswapKeyUp(key, monitor: monitor, a, b, at: t))
            }
            if let r = pendingReveal, r.key == key {  // §30.10 ③: the monitor key went up — its preset screen shows now
                pendingReveal = nil
                return InputResult(swallow: swallow, effects: [.showPresets(r.choice)])
            }
            guard case .choosingZones(let monitor, let preset) = stage, swallow else {
                return InputResult(swallow: swallow, effects: [])
            }
            return InputResult(swallow: true, effects: zoneKeyUp(key, at: t, monitor: monitor, preset: preset, context: context))
        case .keyDown(let stroke, let t):
            if stage == .idle { return idleKeyDown(stroke, at: t) }
            swallowedDown.insert(stroke.key)
            if stroke.isRepeat { return InputResult(swallow: true, effects: []) }
            let held = pendingReveal?.id
            var effects = modalKeyDown(stroke, at: t, context: context)
            // §30.10 ③: any other key shows the held-back preset screen first (a chord or a stage change dropped it)
            if let r = pendingReveal, r.id == held {
                pendingReveal = nil
                effects.insert(.showPresets(r.choice), at: 0)
            }
            // §17.8: while a batch runs every key restarts the timeout (a held zone key keeps it off)
            if !batch.isEmpty, stage != .idle, modalDeadline != nil { modalDeadline = t + configuration.modalTimeoutMs }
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
            || chord == configuration.keys.modeCycle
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
        if let cycle = configuration.keys.modeCycle, chord == cycle {  // §23.1: no session, just the HUD
            swallowedDown.insert(s.key)
            return InputResult(swallow: true, effects: [.cycleWindowMode])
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
        // §16.17 / §16.18: the editors read esc and delete themselves (delete = clear cell / undo there)
        switch stage {
        case .editingSplit(let monitor, let preset): return splitEditorKey(stroke, monitor: monitor, preset: preset, at: t)
        case .orderingMonitors: return orderEditorKey(key, at: t)
        default: break
        }
        // §16.10: esc and delete both step back one stage
        if key == .escape || key == .delete { return back(at: t) }
        switch stage {
        case .idle, .editingSplit, .orderingMonitors:
            return []
        case .choosingSplitSlot(let monitor):
            guard let preset = PresetKey(physicalKey: key) else { return [.reject(.unexpectedKey)] }
            return editSplit(monitor, preset, at: t)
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
            if keys.isOrder(key) { return openOrderEditor(at: t, context: context) }  // §16.18
            if let n = keys.notice, key == n, context.noticePending {  // §21.3: the notice never took the keyboard itself
                enter(.answeringNotice, at: t)
                return [.hideOverlay]
            }
            if let u = keys.unlock, key == u {  // §23.3: the effect side beeps when the window was not locked
                return [.unlockTarget] + end(.unlocked)
            }
            return monitorKey(key, at: t, context: context)
        case .hotswapping:
            return [.reject(.unexpectedKey)]  // §30.6: another key while the chord is held beeps
        case .answeringNotice:
            if confirm { return [.answerNotice(true)] + end(.answeredNotice) }
            if key == KeyMap.noticeCloseKey { return [.answerNotice(false)] + end(.answeredNotice) }  // 「닫기」
            return [.reject(.unexpectedKey)]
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
            if let chord = hotswapChord(key, at: t, context: context) { return chord }
            // §16.25 ZP-104: tab, return, `[keys] confirm` and keypad Enter are one branch (never the end of the session)
            if key == .tab || confirm {
                return presetAdvance(monitor, backwards: key == .tab && backwards, at: t, context: context)
            }
            // §17.8 (2026-12-03): the finish key here too (the zone screen sends a full deck back to this screen)
            if !batch.isEmpty, key == configuration.multi.finishKey { return finishEarly() }
            if let dir = SpatialCursor.direction(of: key) { return presetCursorArrow(dir, monitor: monitor, at: t, context: context) }
            if keys.isSplitEditor(key) {  // §16.17: which slot first
                guard batch.isEmpty else { return [.reject(.unexpectedKey)] }
                enter(.choosingSplitSlot(monitor), at: t)
                return [.showSplitSlots(monitor)]
            }
            guard let preset = PresetKey(physicalKey: key) else { return [.reject(.unexpectedKey)] }
            guard configuration.presets[preset] != nil else { return [.reject(.presetUnavailable)] }
            return enterZones(monitor, preset, at: t)
        case .choosingZones(let monitor, let preset):
            // §17.8: the skip key drops the deck's head (it stays where it is)
            // §17.8 (2026-12-03): the finish key moves the windows placed so far and ends (the rest stay where they are)
            if !batch.isEmpty, key == configuration.multi.finishKey {
                guard gesture.held.isEmpty else { return [.reject(.unexpectedKey)] }
                return finishEarly()
            }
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
        let effects = chooseMonitor(choice, at: t)
        monitorChord = (key, monitorIndex(n, context: context), t)  // §30: the first key of a possible hotswap chord
        // §30.10 ③: while a chord can still come, the preset screen waits (no flash of presets before `⇄`)
        // (`0` with no current monitor names none: no chord, the screen decides at once)
        guard configuration.hotswap.enabled, batch.isEmpty, context.monitorCount > 1,
              monitorIndex(n, context: context) != nil else { return effects }
        revealSerial += 1
        pendingReveal = (choice, key, t + configuration.hotswap.chordMs, revealSerial)
        return []
    }

    private mutating func chooseMonitor(_ choice: MonitorChoice, at t: Millis) -> [InputEffect] {
        enter(.choosingPreset(choice), at: t)
        return [.showPresets(choice)]
    }

    /// The monitor a monitor-number key names (`0` = the target's monitor); nil = `0` without a current monitor.
    private func monitorIndex(_ n: Int, context: InputContext) -> Int? {
        n == 0 ? context.currentMonitor : n
    }

    /// §30 ZP-108: on the preset screen a monitor key chose, a second monitor key within `chord_ms` while the first is
    /// still held is the hotswap chord (nil = not a chord: the key is a preset key, as before). A chord that names no
    /// pair of two existing monitors beeps and goes back to the monitor numbers.
    private mutating func hotswapChord(_ key: PhysicalKey, at t: Millis, context: InputContext) -> [InputEffect]? {
        guard let first = monitorChord, configuration.hotswap.enabled, batch.isEmpty, key != first.key,
              swallowedDown.contains(first.key), t - first.at <= configuration.hotswap.chordMs,
              let n = monitorNumber(for: key) else { return nil }
        monitorChord = nil
        let count = context.monitorCount
        if n > count { enter(.observing, at: t); return [.reject(.monitorOutOfRange(n)), .showObservation] }
        guard let a = first.monitor, let b = monitorIndex(n, context: context), a != b,
              (1...max(1, count)).contains(a), (1...max(1, count)).contains(b) else {
            enter(.observing, at: t)
            return [.reject(.unexpectedKey), .showObservation]
        }
        enter(.hotswapping(a, b), at: t)
        hotswapKeys = [first.key: a, key: b]
        return [.showHotswap(a, b)]
    }

    /// §30.10 ④: a chord key went up. The other still down → remember when; both up within `hotswapReleaseMs` of each
    /// other → the swap; the first one up longer before → no swap, the monitor of the key let go last chooses presets.
    private mutating func hotswapKeyUp(_ key: PhysicalKey, monitor: Int, _ a: Int, _ b: Int, at t: Millis) -> [InputEffect] {
        if hotswapKeys.keys.contains(where: { swallowedDown.contains($0) }) {
            if hotswapRelease == nil, let held = hotswapKeys.first(where: { $0.key != key }) {
                hotswapRelease = (t, held.key, held.value)
            }
            return []
        }
        if let r = hotswapRelease, t - r.at > hotswapReleaseMs { return chooseMonitor(.index(monitor), at: t) }
        return [.hotswap(a, b)] + end(.hotswapped)
    }

    /// §30.10 ③ ④: what a tick at `t` brings before the timeout — the held-back preset screen, or the hotswap chord
    /// turning into the still-held key's preset screen once its partner went up too long ago. nil = nothing due.
    private mutating func hotswapWake(at t: Millis) -> [InputEffect]? {
        if let r = hotswapRelease, case .hotswapping = stage, t >= r.at + hotswapReleaseMs {
            return chooseMonitor(.index(r.monitor), at: t)
        }
        if let r = pendingReveal, t >= r.at {
            pendingReveal = nil
            return [.showPresets(r.choice)]
        }
        return nil
    }

    /// §20.3: in-session direction focus is `[keys] session_focus` (`h j k l`) with the `a s w d` aliases; the arrows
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
        modalDeadline = t + configuration.modalTimeoutMs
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
        modalDeadline = t + configuration.modalTimeoutMs
        return [.presetCursor(monitor, next)]
    }

    /// The zone cursor (shared with tab) moves to the nearest free zone in that direction by cell centres; the first
    /// arrow shows it on the first free zone, like tab.
    private mutating func zoneCursorArrow(_ direction: Direction, at t: Millis, monitor: MonitorChoice, preset: PresetKey,
                                          context: InputContext) -> [InputEffect] {
        guard gesture.held.isEmpty, let grid = configuration.presets[preset] else { return [.reject(.unexpectedKey)] }
        let blocked = context.locked.union(blockedByBatch(context))
        let free = grid.readingOrder.filter { !blocked.contains($0) }
        // §16.23: the first arrow prefers a free zone; later arrows reach pinned (swap / overlap) zones directly
        guard let first = free.first(where: { !context.occupied.contains($0) }) ?? free.first else {
            return [.reject(.noFreeZone)]
        }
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
        modalDeadline = t + configuration.modalTimeoutMs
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

    /// §16.25 ZP-104 (tab · return · confirm · keypad Enter): the arrow cursor's preset when shown, else (§16.9) the
    /// most recent preset; none → refused, the session goes on. shift+tab has no meaning here.
    private mutating func presetAdvance(_ monitor: MonitorChoice, backwards: Bool, at t: Millis,
                                        context: InputContext) -> [InputEffect] {
        guard !backwards else { return [.reject(.unexpectedKey)] }
        if let preset = presetCursor { return enterZones(monitor, preset, at: t) }
        guard let preset = context.recentPreset(for: monitor, configuration: configuration) else {
            return [.reject(.noRecentPreset)]
        }
        return enterZones(monitor, preset, at: t)
    }

    private mutating func moveZoneCursor(backwards: Bool, at t: Millis, monitor: MonitorChoice, preset: PresetKey,
                                         context: InputContext) -> [InputEffect] {
        guard gesture.held.isEmpty, let grid = configuration.presets[preset] else { return [.reject(.unexpectedKey)] }
        let blocked = context.locked.union(blockedByBatch(context))
        let open = grid.readingOrder.filter { !blocked.contains($0) }  // §16.20: reading order
        // §16.23: free zones first, then the zones a pinned window holds (swap / overlap), each in reading order
        let free = open.filter { !context.occupied.contains($0) } + open.filter { context.occupied.contains($0) }
        guard let first = free.first, let last = free.last else { return [.reject(.noFreeZone)] }
        let next: Int
        if let c = zoneCursor, let i = free.firstIndex(of: c) {
            next = backwards ? free[(i - 1 + free.count) % free.count] : free[(i + 1) % free.count]
        } else if let c = zoneCursor {
            // the cursor's place in reading order (a locked cursor zone still has one)
            let order = grid.readingOrder
            let pos = order.firstIndex(of: c) ?? -1
            let rank = { (z: Int) in order.firstIndex(of: z) ?? -1 }
            next = backwards ? (free.last(where: { rank($0) < pos }) ?? last) : (free.first(where: { rank($0) > pos }) ?? first)
        } else {
            next = backwards ? last : first
        }
        zoneCursor = next
        modalDeadline = t + configuration.modalTimeoutMs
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
        case .choosingSplitSlot(let monitor), .editingSplit(let monitor, _):
            return leaveSplitEditor(monitor, at: t)
        case .orderingMonitors:
            return leaveOrderEditor(.cancelled, at: t)
        case .answeringNotice, .hotswapping:  // DIRECTIVES §4 (fix round 4): back to the numbers, the notice stays pending
            enter(.observing, at: t)
            return [.showObservation]
        }
    }

    private mutating func enter(_ next: InputStage, at t: Millis) {
        stage = next
        gesture = ZoneGesture()
        monitorChord = nil
        hotswapKeys = [:]
        pendingReveal = nil
        hotswapRelease = nil
        clearCursors()  // §16.13: every stage change (esc back included) starts without a cursor
        // §16.10: no timeout while a cycle waits for the prefix modifiers' release (they are held: releasing commits)
        if case .cyclingFavorites = next, commitOnRelease {
            modalDeadline = nil
        } else if next.isEditor {
            modalDeadline = t + max(configuration.modalTimeoutMs, Self.editorTimeoutMs)
        } else {
            modalDeadline = t + configuration.modalTimeoutMs
        }
    }

    private mutating func end(_ reason: EndReason) -> [InputEffect] {
        stage = .idle
        gesture = ZoneGesture()
        monitorChord = nil
        hotswapKeys = [:]
        pendingReveal = nil
        hotswapRelease = nil
        clearBatch()
        clearEditors()
        commitOnRelease = false
        clearCursors()
        modalDeadline = nil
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

    // MARK: - editors (§16.17 ZP-46, §16.18 ZP-47)

    /// Opens the split editor from the menu (`preset` nil = the slot card first) or `zonepad preset edit <key>`,
    /// previewed on `monitor`. Only while idle ([] otherwise); a key `config.toml` sets is refused without a session.
    public mutating func openSplitEditor(_ preset: PresetKey?, monitor: MonitorChoice, at t: Millis) -> [InputEffect] {
        guard stage == .idle else { return [] }
        if let preset, configuration.presetsInConfigFile.contains(preset) { return [.reject(.fixedByConfigFile)] }
        guard let preset else {
            enter(.choosingSplitSlot(monitor), at: t)
            editorFromIdle = true
            return [.beginSession, .showSplitSlots(monitor)]
        }
        let effects = editSplit(monitor, preset, at: t)
        editorFromIdle = true
        return [.beginSession] + effects
    }

    /// Opens the order editor from the menu; only while idle ([] otherwise).
    public mutating func openMonitorOrder(at t: Millis, context: InputContext) -> [InputEffect] {
        guard stage == .idle else { return [] }
        let effects = openOrderEditor(at: t, context: context)
        guard stage == .orderingMonitors else { return effects }  // refused: no session
        editorFromIdle = true
        return [.beginSession] + effects
    }

    private mutating func clearEditors() {
        splitEditor = nil
        orderEditor = nil
        editorFromIdle = false
    }

    /// A configuration change made in the session (an editor saved): the session uses it at once, and a configuration
    /// waiting for the session's end gets it too.
    private mutating func applyEdit(_ change: (inout ZonepadConfiguration) -> Void) {
        change(&configuration)
        if pendingConfiguration != nil { change(&pendingConfiguration!) }
    }

    private mutating func editSplit(_ monitor: MonitorChoice, _ preset: PresetKey, at t: Millis) -> [InputEffect] {
        guard !configuration.presetsInConfigFile.contains(preset) else { return [.reject(.fixedByConfigFile)] }
        let editor = SplitEditor(existing: configuration.presets[preset], name: "custom-\(preset.rawValue)",
                                 confirm: configuration.keys.confirm)
        let fromIdle = editorFromIdle
        enter(.editingSplit(monitor, preset), at: t)
        splitEditor = editor
        editorFromIdle = fromIdle
        return [.showSplitEditor(monitor, preset, editor)]
    }

    private mutating func splitEditorKey(_ stroke: KeyStroke, monitor: MonitorChoice, preset: PresetKey,
                                         at t: Millis) -> [InputEffect] {
        guard var editor = splitEditor else { return end(.cancelled) }
        modalDeadline = t + max(configuration.modalTimeoutMs, Self.editorTimeoutMs)
        let effect = editor.handle(stroke.key, modifiers: stroke.modifiers)
        splitEditor = editor
        switch effect {
        case .changed:
            return [.showSplitEditor(monitor, preset, editor)]
        case .rejected(let why):
            switch why {
            case .atLimit: return [.reject(.cursorAtEdge)]
            case .invalidGrid: return [.reject(.invalidSplit)]
            case .unexpectedKey: return [.reject(.unexpectedKey)]
            }
        case .save(let grid):
            applyEdit { $0.presets[preset] = grid }
            splitEditor = nil
            editorFromIdle = false
            return [.saveSplit(preset, grid)] + enterZones(monitor, preset, at: t)  // §16.17: place in it right away
        case .clear:
            applyEdit { $0.presets[preset] = DefaultPresets.all[preset] }
            return [.clearSplit(preset)] + leaveSplitEditor(monitor, at: t, saved: true)
        case .exit:
            return leaveSplitEditor(monitor, at: t)  // unsaved edits are dropped
        }
    }

    /// Back from the split editor (or its slot card) to the preset screen; opened from the menu / CLI, the end.
    private mutating func leaveSplitEditor(_ monitor: MonitorChoice, at t: Millis, saved: Bool = false) -> [InputEffect] {
        if editorFromIdle { return end(saved ? .edited : .cancelled) }
        splitEditor = nil
        enter(.choosingPreset(monitor), at: t)
        return [.showPresets(monitor)]
    }

    private mutating func openOrderEditor(at t: Millis, context: InputContext) -> [InputEffect] {
        guard batch.isEmpty, !context.monitorIDs.isEmpty else { return [.reject(.unexpectedKey)] }
        guard !configuration.monitorOrderInConfigFile else { return [.reject(.fixedByConfigFile)] }
        let editor = MonitorOrderEditor(ids: context.monitorIDs)
        enter(.orderingMonitors, at: t)
        orderEditor = editor
        return [.showMonitorOrder(editor)]
    }

    /// Digits press monitors (all pressed = saved), `z` / delete undo, `c` reset, confirm saves the presses so far,
    /// esc leaves without saving.
    private mutating func orderEditorKey(_ key: PhysicalKey, at t: Millis) -> [InputEffect] {
        guard var editor = orderEditor else { return end(.cancelled) }
        modalDeadline = t + max(configuration.modalTimeoutMs, Self.editorTimeoutMs)
        if key == .escape { return leaveOrderEditor(.cancelled, at: t) }
        if configuration.keys.isConfirm(key) {
            guard !editor.pressed.isEmpty else { return [.reject(.nothingSelected)] }
            return saveOrder(editor.finish(), at: t)
        }
        if key == .z || key == .delete {
            guard editor.undo() else { return [.reject(.unexpectedKey)] }
            orderEditor = editor
            return [.showMonitorOrder(editor)]
        }
        if key == .c {
            applyEdit { $0.monitorOrder = $0.monitorBaseOrder }
            return [.resetMonitorOrder] + leaveOrderEditor(.edited, at: t)
        }
        guard let n = monitorNumber(for: key), n >= 1 else { return [.reject(.unexpectedKey)] }
        guard n <= editor.ids.count else { return [.reject(.monitorOutOfRange(n))] }
        guard editor.press(n) else { return [.reject(.unexpectedKey)] }
        if editor.isComplete { return saveOrder(editor.finish(), at: t) }
        orderEditor = editor
        return [.showMonitorOrder(editor)]
    }

    private mutating func saveOrder(_ ids: [String], at t: Millis) -> [InputEffect] {
        applyEdit { $0.monitorOrder = .uuids(ids) }
        return [.saveMonitorOrder(ids)] + leaveOrderEditor(.edited, at: t)
    }

    /// Back to the monitor numbers (now in the new order); opened from the menu, the end.
    private mutating func leaveOrderEditor(_ reason: EndReason, at t: Millis) -> [InputEffect] {
        if editorFromIdle { return end(reason) }
        orderEditor = nil
        enter(.observing, at: t)
        return [.showObservation]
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
        modalDeadline = t + configuration.modalTimeoutMs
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
                modalDeadline = t + configuration.modalTimeoutMs
                return [.reject(.targetFullScreen(n)), .showZones(address.monitor, address.preset)]
            }
        }
        let screen = ZoneScreen(monitor: address.monitor, preset: address.preset)
        let done = filledByScreen[screen] ?? []
        // zones filled on this screen and zones the batch's earlier windows cover (from the effect side)
        if !configuration.multi.allowSameZone, let hit = address.zones.intersection(done.union(context.batchCovered)).min() {
            gesture = ZoneGesture()
            zoneCursor = nil
            modalDeadline = t + configuration.modalTimeoutMs
            return [.reject(.zoneFilled(hit)), .showZones(address.monitor, address.preset)]
        }
        batch.removeFirst()
        batchAssigned += 1
        let now = done.union(address.zones)
        filledByScreen[screen] = now
        if batch.isEmpty { return [.assignBatchHead(address)] + finishBatch() }
        let effects: [InputEffect] = [.assignBatchHead(address), .batchState(remaining: batch, filled: now)]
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

    /// The batch ran out: the windows with a place move together and its first window gets the focus; nothing
    /// placed = just the end.
    private mutating func finishBatch() -> [InputEffect] {
        batchAssigned > 0 ? [.commitBatch, .focusBatchFirst] + end(.placed) : end(.cancelled)
    }

    /// §17.8 (2026-12-03): the finish key — the windows placed so far move together and the session ends; the deck's
    /// rest stays where it is. Nothing placed yet: a beep (esc or the timeout end a batch without moving anything).
    private mutating func finishEarly() -> [InputEffect] {
        guard batchAssigned > 0 else { return [.reject(.nothingSelected)] }
        return finishBatch()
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
        batchAssigned = 0
    }

    // MARK: - zone gesture (§5.4)

    private mutating func zoneKeyDown(_ zone: Int, grid: PresetGrid, monitor: MonitorChoice, preset: PresetKey) -> [InputEffect] {
        guard !gesture.held.contains(zone) else { return [] }
        gesture.held.insert(zone)
        gesture.pressOrder.append(zone)
        modalDeadline = nil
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
        gesture.pressOrder.removeAll { $0 == zone }
        if gesture.decision == nil {
            if zone == anchor, let next = gesture.pressOrder.first {
                // §16.26 ZP-105: keys still down — the earliest of them is the anchor now; the released one leaves the
                // selection (it still counts within the grace). The preview changes with the next key event only.
                gesture.anchor = next
                gesture.releasedAt[zone] = t
                return []
            } else if zone == anchor {
                // the anchor went up alone: the decision — it plus the keys released within the grace (earlier anchors too)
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
        modalDeadline = t + configuration.modalTimeoutMs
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
    /// First zone key pressed; always part of the selection while held. §16.26 ZP-105: released while other zone keys
    /// are down, it passes to the earliest of them.
    var anchor: Int?
    /// Valid zone keys currently down (including the anchor).
    var held: Set<Int> = []
    /// `held` in the order they were pressed (the next anchor is the first).
    var pressOrder: [Int] = []
    /// Keys released while the gesture went on (earlier anchors included), for the release grace window.
    var releasedAt: [Int: Millis] = [:]
    /// Selection fixed when the anchor went up alone (placed at once).
    var decision: Set<Int>?
    var preview: Preview?
}
