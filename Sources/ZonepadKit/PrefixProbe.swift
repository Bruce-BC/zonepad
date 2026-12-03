import Foundation
import ZonepadCore

/// spec §25.5 step 4: 「prefix 눌러 보기」 in Settings → Advanced. Once armed, the event tap hands the next key press
/// here (before the session sees it): it is swallowed with its auto-repeat and key-up, and reported as pressed —
/// nothing within `timeout` = something ahead of zonepad took it. The tap thread calls `intercept`; `arm` and the
/// results are on main (`deliver`).
public final class PrefixProbe: @unchecked Sendable {
    public enum Result: Equatable, Sendable {
        /// The chord zonepad's tap received.
        case received(KeyChord)
        case nothing
    }

    public static let timeout = 5.0

    /// Main thread by default; tests run it in place.
    public var deliver: (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }
    public var after: (Double, @escaping () -> Void) -> Void = { DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1) }

    private let lock = NSLock()
    private var pending: ((Result) -> Void)?
    private var generation = 0
    /// The caught key: its repeats and its key-up are swallowed too.
    private var caught: PhysicalKey?

    public init() {}

    public var isArmed: Bool { lock.lock(); defer { lock.unlock() }; return pending != nil }

    /// Waits for the next key press; a probe already waiting is dropped (reports nothing).
    public func arm(_ done: @escaping (Result) -> Void) {
        lock.lock()
        generation += 1
        let mine = generation
        pending = done
        lock.unlock()
        after(Self.timeout) { [weak self] in self?.finish(.nothing, generation: mine) }
    }

    public func cancel() {
        lock.lock(); pending = nil; generation += 1; lock.unlock()
    }

    /// Tap thread: true = swallow `event`. Modifier changes always pass.
    public func intercept(_ event: InputEvent) -> Bool {
        lock.lock()
        switch event {
        case .keyDown(let stroke, _):
            if let done = pending, !stroke.isRepeat {
                pending = nil
                generation += 1
                caught = stroke.key
                lock.unlock()
                let chord = KeyChord(modifiers: stroke.modifiers, key: stroke.key)
                deliver { done(.received(chord)) }
                return true
            }
            let swallow = stroke.isRepeat && caught == stroke.key
            lock.unlock()
            return swallow
        case .keyUp(let key, _):
            let swallow = caught == key
            if swallow { caught = nil }
            lock.unlock()
            return swallow
        default:
            lock.unlock()
            return false
        }
    }

    private func finish(_ result: Result, generation g: Int) {
        lock.lock()
        guard g == generation, let done = pending else { lock.unlock(); return }
        pending = nil
        generation += 1
        lock.unlock()
        done(result)
    }
}
