/// Keyboard state machine for the 4-step flow (spec §5.2) and the anchor-key merge gesture (§5.4).
/// Pure value type: time comes in with every event, side effects go out as `InputEffect`s.
public typealias Millis = Int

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
    public init(monitorCount: Int, favorites: [ZoneAddress] = [], locked: Set<Int> = [], currentMonitor: Int? = nil,
                recentPresets: [Int: PresetKey] = [:], lastPreset: PresetKey? = nil) {
        self.monitorCount = monitorCount; self.favorites = favorites; self.locked = locked; self.currentMonitor = currentMonitor
        self.recentPresets = recentPresets; self.lastPreset = lastPreset
    }

    /// §16.9: the preset tab picks on the preset screen of `choice` (also the tile marked `(tab)`): that monitor's
    /// latest preset (`0` = the target window's monitor), else the latest on any monitor; nil when there is none
    /// or it is not in `presets`.
    public func recentPreset(for choice: MonitorChoice, presets: [PresetKey: PresetGrid]) -> PresetKey? {
        let index: Int?
        switch choice {
        case .index(let n): index = n
        case .current: index = currentMonitor
        }
        guard let preset = index.flatMap({ recentPresets[$0] }) ?? lastPreset, presets[preset] != nil else { return nil }
        return preset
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
    /// Set when a favourites cycle starts: releasing the prefix modifiers then commits (cmd+tab style).
    private var commitOnRelease = false
    /// Zone stage: zone the tab cursor is on (§16.5); nil until tab is pressed or after a zone digit.
    private var zoneCursor: Int?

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
        commitOnRelease = false
        zoneCursor = nil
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
            guard case .cyclingFavorites(let index) = stage, commitOnRelease,
                  !mods.isSuperset(of: configuration.prefix.modifiers) else {
                return InputResult(swallow: false, effects: [])
            }
            return InputResult(swallow: false, effects: commitFavorite(index, at: t, context: context))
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
            return InputResult(swallow: true, effects: zoneKeyUp(key, at: t, monitor: monitor, preset: preset))
        case .keyDown(let stroke, let t):
            if stage == .idle { return idleKeyDown(stroke, at: t) }
            swallowedDown.insert(stroke.key)
            if stroke.isRepeat { return InputResult(swallow: true, effects: []) }
            return InputResult(swallow: true, effects: modalKeyDown(stroke, at: t, context: context))
        }
    }

    // MARK: - idle

    private mutating func idleKeyDown(_ s: KeyStroke, at t: Millis) -> InputResult {
        if s.isRepeat {
            // a held chord that started (or ended) a session keeps being swallowed, but never re-triggers
            return InputResult(swallow: swallowedDown.contains(s.key), effects: [])
        }
        let chord = KeyChord(modifiers: s.modifiers, key: s.key)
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
        // §16.10: esc and delete both step back one stage
        if key == .escape || key == .delete { return back(at: t) }
        switch stage {
        case .idle:
            return []
        case .hinting:
            guard let i = HintLabels.index(of: key) else { return [.reject(.unexpectedKey)] }
            return [.focusHint(index: i)] + end(.focusedWindow)
        case .armed:
            if key == configuration.prefix.key {
                enter(.observing, at: t)
                return [.showObservation]
            }
            return monitorKey(key, at: t, context: context)
        case .observing:
            if key == .tab { return startCycle(stroke, backwards: backwards, at: t, context: context) }
            if key == configuration.prefix.key { return [] }
            if let dir = observationDirection(for: key) {
                enter(.observing, at: t)  // the session stays; the next placement targets the new focus
                return [.focus(dir)]
            }
            if key == .f {
                enter(.hinting, at: t)
                return [.showHints]
            }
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
            if key == .returnKey { return commitFavorite(index, at: t, context: context) }
            return monitorKey(key, at: t, context: context)  // a digit drops the cycle for the 4-step flow
        case .choosingPreset(let monitor):
            if key == .tab { return recentPresetTab(monitor, backwards: backwards, at: t, context: context) }
            if key == .returnKey {
                return [.focusMonitor(monitor)] + end(.focusedMonitor)
            }
            guard let preset = PresetKey(physicalKey: key) else { return [.reject(.unexpectedKey)] }
            guard configuration.presets[preset] != nil else { return [.reject(.presetUnavailable)] }
            enter(.choosingZones(monitor, preset), at: t)
            return [.showZones(monitor, preset)]
        case .choosingZones(let monitor, let preset):
            if key == .tab { return moveZoneCursor(backwards: backwards, at: t, monitor: monitor, preset: preset, context: context) }
            if key == .returnKey {
                guard gesture.held.isEmpty, let zone = zoneCursor else { return [.reject(.unexpectedKey)] }
                guard !context.locked.contains(zone) else { return [.reject(.zoneLocked(zone))] }
                return [.place(ZoneAddress(monitor: monitor, preset: preset, zones: [zone]))] + end(.placed)
            }
            guard let zone = zoneNumber(for: key) else { return [.reject(.unexpectedKey)] }
            guard let grid = configuration.presets[preset], grid.zones.contains(zone) else {
                return [.reject(.zoneNotInPreset(zone))]
            }
            // a locked zone never joins the gesture; its keyUp is swallowed and ignored
            guard !context.locked.contains(zone) else { return [.reject(.zoneLocked(zone))] }
            zoneCursor = nil
            return zoneKeyDown(zone, grid: grid, monitor: monitor, preset: preset)
        }
    }

    /// Digit → preset stage of that monitor (0 = current); anything else is unexpected.
    private mutating func monitorKey(_ key: PhysicalKey, at t: Millis, context: InputContext) -> [InputEffect] {
        guard let n = monitorNumber(for: key) else { return [.reject(.unexpectedKey)] }
        let choice: MonitorChoice
        if n == 0 {
            choice = .current
        } else if n <= context.monitorCount {
            choice = .index(n)
        } else {
            return [.reject(.monitorOutOfRange(n))]
        }
        enter(.choosingPreset(choice), at: t)
        return [.showPresets(choice)]
    }

    private func observationDirection(for key: PhysicalKey) -> Direction? {
        switch key {
        case .h, .left: .west
        case .j, .down: .south
        case .k, .up: .north
        case .l, .right: .east
        default: nil
        }
    }

    // MARK: - favourites cycle (§16.3)

    private mutating func startCycle(_ stroke: KeyStroke, backwards: Bool, at t: Millis, context: InputContext) -> [InputEffect] {
        let favs = context.favorites
        guard !favs.isEmpty else { return [.reject(.noFavorites)] }
        let prefixMods = configuration.prefix.modifiers
        // only a tab pressed while the prefix modifiers are still down commits on their release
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
        guard let preset = context.recentPreset(for: monitor, presets: configuration.presets) else {
            return [.reject(.noRecentPreset)]
        }
        enter(.choosingZones(monitor, preset), at: t)
        return [.showZones(monitor, preset)]
    }

    private mutating func moveZoneCursor(backwards: Bool, at t: Millis, monitor: MonitorChoice, preset: PresetKey,
                                         context: InputContext) -> [InputEffect] {
        guard gesture.held.isEmpty, let grid = configuration.presets[preset] else { return [.reject(.unexpectedKey)] }
        let free = grid.zones.filter { !context.locked.contains($0) }  // ascending
        guard let first = free.first, let last = free.last else { return [.reject(.noFreeZone)] }
        let next: Int
        if let c = zoneCursor {
            next = backwards ? (free.last(where: { $0 < c }) ?? last) : (free.first(where: { $0 > c }) ?? first)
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
        case .idle, .armed, .observing:
            return end(.cancelled)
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
        zoneCursor = nil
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
        commitOnRelease = false
        zoneCursor = nil
        deadline = nil
        if let next = pendingConfiguration {
            configuration = next
            pendingConfiguration = nil
        }
        return [.endSession(reason)]
    }

    // MARK: - zone gesture (§5.4)

    private mutating func zoneKeyDown(_ zone: Int, grid: PresetGrid, monitor: MonitorChoice, preset: PresetKey) -> [InputEffect] {
        guard !gesture.held.contains(zone) else { return [] }
        gesture.held.insert(zone)
        deadline = nil
        guard gesture.decision == nil else { return [] }  // anchor already released: extra keys are ignored
        if gesture.anchor == nil {
            gesture.anchor = zone
            gesture.validHistory = [[zone]]
        }
        gesture.releasedAt[zone] = nil
        return refreshPreview(grid: grid, monitor: monitor, preset: preset)
    }

    private mutating func zoneKeyUp(_ key: PhysicalKey, at t: Millis, monitor: MonitorChoice, preset: PresetKey) -> [InputEffect] {
        guard let zone = zoneNumber(for: key), gesture.held.contains(zone), let anchor = gesture.anchor,
              let grid = configuration.presets[preset] else { return [] }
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
        if grid.rectangle(for: decision) != nil {
            return [.place(ZoneAddress(monitor: monitor, preset: preset, zones: decision))] + end(.placed)
        }
        gesture = ZoneGesture()
        deadline = t + configuration.modalTimeoutMs
        return [.reject(.notRectangle(decision)), .showZones(monitor, preset)]
    }

    /// Emits one `.preview` when the shown shape or the pending set changes.
    private mutating func refreshPreview(grid: PresetGrid, monitor: MonitorChoice, preset: PresetKey) -> [InputEffect] {
        let selection = gesture.held  // anchor is held while the preview is live
        let shown: Set<Int>
        if grid.rectangle(for: selection) != nil {
            if gesture.validHistory.last != selection { gesture.validHistory.append(selection) }
            shown = selection
        } else {
            // keep the most recent valid shape still covered by the fingers; the anchor alone always qualifies
            shown = gesture.validHistory.last(where: { $0.isSubset(of: selection) }) ?? Set(gesture.anchor.map { [$0] } ?? [])
        }
        let next = Preview(zones: shown, pending: selection.subtracting(shown))
        guard next != gesture.preview else { return [] }
        gesture.preview = next
        return [.preview(monitor, preset, zones: next.zones, pending: next.pending)]
    }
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
    /// Rectangular selections seen during this gesture, oldest first; `last` is the last valid shape.
    var validHistory: [Set<Int>] = []
    /// Selection fixed at the anchor's keyUp; placement waits until every key is up.
    var decision: Set<Int>?
    var preview: Preview?
}
