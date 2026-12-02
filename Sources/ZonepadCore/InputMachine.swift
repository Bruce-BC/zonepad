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
}

public enum InputStage: Equatable, Sendable {
    case idle
    case armed
    case observing
    case choosingPreset(MonitorChoice)
    case choosingZones(MonitorChoice, PresetKey)
}

public enum RejectReason: Equatable, Sendable {
    case monitorOutOfRange(Int)
    case presetUnavailable
    case zoneNotInPreset(Int)
    case notRectangle(Set<Int>)
    case unexpectedKey
}

public enum EndReason: Equatable, Sendable { case placed, cancelled, timedOut, focusedMonitor }

public enum InputEffect: Equatable, Sendable {
    case beginSession
    case showObservation
    case showPresets(MonitorChoice)
    case showZones(MonitorChoice, PresetKey)
    /// Back to armed: the session continues but nothing is shown.
    case hideOverlay
    case preview(MonitorChoice, PresetKey, zones: Set<Int>, pending: Set<Int>)
    case reject(RejectReason)
    case place(ZoneAddress)
    case focusMonitor(MonitorChoice)
    case focus(Direction)
    case endSession(EndReason)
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
        deadline = nil
        pendingConfiguration = nil
        configuration = new
    }

    /// Ends a running session as cancelled (the effect side found nothing to act on); [] when idle.
    public mutating func cancel() -> [InputEffect] {
        stage == .idle ? [] : end(.cancelled)
    }

    public mutating func handle(_ event: InputEvent, monitorCount: Int) -> InputResult {
        switch event {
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
            return InputResult(swallow: true, effects: modalKeyDown(stroke.key, at: t, monitorCount: monitorCount))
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

    // MARK: - modal stages (keys matched by keycode, modifiers ignored)

    private mutating func modalKeyDown(_ key: PhysicalKey, at t: Millis, monitorCount: Int) -> [InputEffect] {
        if key == .escape { return end(.cancelled) }
        if key == .delete { return back(at: t) }
        switch stage {
        case .idle:
            return []
        case .armed, .observing:
            if key == configuration.prefix.key {
                if stage == .observing { return [] }
                enter(.observing, at: t)
                return [.showObservation]
            }
            guard let n = monitorNumber(for: key) else { return [.reject(.unexpectedKey)] }
            let choice: MonitorChoice
            if n == 0 {
                choice = .current
            } else if n <= monitorCount {
                choice = .index(n)
            } else {
                return [.reject(.monitorOutOfRange(n))]
            }
            enter(.choosingPreset(choice), at: t)
            return [.showPresets(choice)]
        case .choosingPreset(let monitor):
            if key == .returnKey {
                return [.focusMonitor(monitor)] + end(.focusedMonitor)
            }
            guard let preset = PresetKey(physicalKey: key) else { return [.reject(.unexpectedKey)] }
            guard configuration.presets[preset] != nil else { return [.reject(.presetUnavailable)] }
            enter(.choosingZones(monitor, preset), at: t)
            return [.showZones(monitor, preset)]
        case .choosingZones(let monitor, let preset):
            guard let zone = zoneNumber(for: key) else { return [.reject(.unexpectedKey)] }
            guard let grid = configuration.presets[preset], grid.zones.contains(zone) else {
                return [.reject(.zoneNotInPreset(zone))]
            }
            return zoneKeyDown(zone, grid: grid, monitor: monitor, preset: preset)
        }
    }

    private mutating func back(at t: Millis) -> [InputEffect] {
        switch stage {
        case .idle, .armed:
            return end(.cancelled)
        case .observing, .choosingPreset:
            enter(.armed, at: t)
            return [.hideOverlay]
        case .choosingZones(let monitor, _):
            enter(.choosingPreset(monitor), at: t)
            return [.showPresets(monitor)]
        }
    }

    private mutating func enter(_ next: InputStage, at t: Millis) {
        stage = next
        gesture = ZoneGesture()
        deadline = t + configuration.modalTimeoutMs
    }

    private mutating func end(_ reason: EndReason) -> [InputEffect] {
        stage = .idle
        gesture = ZoneGesture()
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
