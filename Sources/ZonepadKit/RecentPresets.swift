import Foundation
import ZonepadCore

/// Preset of the latest placement on each display, by display id (spec §16.9 ZP-38): what tab picks on the
/// preset screen. In memory only (emptied on restart), no counting. Written on main by `PlacementService`,
/// read wherever a session context is built, hence the lock.
public final class RecentPresets: @unchecked Sendable {
    private let lock = NSLock()
    private var byDisplay: [String: PresetKey] = [:]
    private var last: PresetKey?

    public init() {}

    public func record(preset: PresetKey, displayID: String) {
        lock.lock(); defer { lock.unlock() }
        byDisplay[displayID] = preset
        last = preset
    }

    /// §23.2: the base split of a magnet monitor — the latest preset placed on that display (nil = none yet).
    public func preset(forDisplay id: String) -> PresetKey? {
        lock.lock(); defer { lock.unlock() }
        return byDisplay[id]
    }

    /// Everything recorded, to put back later (`restore`): a debug run (`zonepad debug qc-windows`, §25.4) places
    /// test windows without changing the user's recent split (`tab`) or a magnet monitor's base split (§23.2).
    public struct State: Equatable, Sendable {
        fileprivate var byDisplay: [String: PresetKey]
        fileprivate var last: PresetKey?
    }

    public func state() -> State {
        lock.lock(); defer { lock.unlock() }
        return State(byDisplay: byDisplay, last: last)
    }

    public func restore(_ state: State) {
        lock.lock(); defer { lock.unlock() }
        byDisplay = state.byDisplay; last = state.last
    }

    /// Records keyed by 1-based index in `orderedDisplayIDs` (displays not listed drop out), plus the latest
    /// preset on any display.
    public func snapshot(orderedDisplayIDs: [String]) -> (byIndex: [Int: PresetKey], last: PresetKey?) {
        lock.lock(); defer { lock.unlock() }
        var byIndex: [Int: PresetKey] = [:]
        for (i, id) in orderedDisplayIDs.enumerated() {
            if let p = byDisplay[id] { byIndex[i + 1] = p }
        }
        return (byIndex, last)
    }
}
