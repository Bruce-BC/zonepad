import ApplicationServices
import Foundation
import ZonepadCore

/// §23.2: one left-button event from the listen-only mouse tap (AX coordinates, y down).
public enum MouseInput: Equatable, Sendable {
    case down(Point, at: Millis)
    case dragged(Point, at: Millis)
    /// `shift`: held at release (§23.2 — this one drop is free).
    case up(Point, shift: Bool, at: Millis)
}

/// The window a press landed on, as it was at the press.
public final class DragWindow {
    public let window: WindowPort
    public let startFrame: Rect
    public init(window: WindowPort, startFrame: Rect) { self.window = window; self.startFrame = startFrame }
}

/// §23.2 ZP-81 / §23.3: what `DragWatcher` reports.
public enum DragEvent {
    /// The user started moving or resizing `window` with the mouse.
    case began(DragWindow)
    case moved(DragWindow, cursor: Point)
    case ended(DragWindow, cursor: Point, shift: Bool)
}

/// §23.2: tells a mouse drag of a window apart from any other click. A press on a window `windowAt` returns (the
/// consumer only returns windows it manages) becomes a drag once that window's frame differs from its frame at the
/// press — read on drag events at most every `frameReadIntervalMs`, or at once when AX says the window moved
/// (`windowChanged`). Main thread; the app hops each tap event here.
public final class DragWatcher {
    public static let frameReadIntervalMs: Millis = 40
    /// A frame closer than this to the press frame on every edge has not moved (AX rounding).
    static let moveTolerance = 1.0

    /// The window under the point at a press; nil = not one to watch (the press is ignored until the release).
    public var windowAt: (Point) -> DragWindow?
    public var emit: (DragEvent) -> Void
    /// Runs after every release (after `.ended` when a drag ran): changes made while the button was down are checked
    /// now, as the user's (§23.3).
    public var onRelease: (() -> Void)?

    private enum State {
        case idle
        /// A press on no watched window: nothing until the release.
        case ignored
        case pressed(DragWindow, lastRead: Millis, cursor: Point)
        case dragging(DragWindow)
    }
    private var state: State = .idle

    public init(windowAt: @escaping (Point) -> DragWindow?, emit: @escaping (DragEvent) -> Void) {
        self.windowAt = windowAt; self.emit = emit
    }

    /// The window being dragged now (nil while no drag runs).
    public var dragging: DragWindow? {
        if case .dragging(let w) = state { return w }
        return nil
    }

    /// The left button is down since a press this watcher saw (on any window or none).
    public var isMouseDown: Bool {
        if case .idle = state { return false }
        return true
    }

    /// The window pressed or dragged now; nil = no press on a watched window.
    public var pressedWindow: DragWindow? {
        switch state {
        case .pressed(let w, _, _), .dragging(let w): return w
        case .idle, .ignored: return nil
        }
    }

    public func handle(_ input: MouseInput) {
        switch input {
        case .down(let p, let t):
            if case .dragging(let w) = state { emit(.ended(w, cursor: p, shift: false)) }  // a lost up
            state = windowAt(p).map { .pressed($0, lastRead: t, cursor: p) } ?? .ignored
        case .dragged(let p, let t):
            switch state {
            case .pressed(let w, let last, _):
                guard t - last >= Self.frameReadIntervalMs else { state = .pressed(w, lastRead: last, cursor: p); return }
                if moved(w) { begin(w, cursor: p) } else { state = .pressed(w, lastRead: t, cursor: p) }
            case .dragging(let w):
                emit(.moved(w, cursor: p))
            case .idle, .ignored:
                break
            }
        case .up(let p, let shift, _):
            switch state {
            case .pressed(let w, _, _):
                // a quick flick can end before the first frame read: read once more at the release
                if moved(w) { emit(.began(w)); emit(.ended(w, cursor: p, shift: shift)) }
            case .dragging(let w):
                emit(.ended(w, cursor: p, shift: shift))
            case .idle, .ignored:
                break
            }
            state = .idle
            onRelease?()
        }
    }

    /// AX moved / resized for `window` (the locked-window watcher): a press on it becomes a drag at once.
    public func windowChanged(_ window: WindowPort) {
        guard case .pressed(let w, _, let p) = state, w.window.isSameWindow(as: window), moved(w) else { return }
        begin(w, cursor: p)
    }

    /// Forgets a press (the mouse tap stopped: its release may never come).
    public func reset() { state = .idle }

    private func begin(_ w: DragWindow, cursor: Point) {
        state = .dragging(w)
        emit(.began(w))
        emit(.moved(w, cursor: cursor))
    }

    private func moved(_ w: DragWindow) -> Bool {
        guard let f = w.window.frame else { return false }
        let s = w.startFrame, t = Self.moveTolerance
        return abs(f.minX - s.minX) > t || abs(f.minY - s.minY) > t || abs(f.maxX - s.maxX) > t || abs(f.maxY - s.maxY) > t
    }
}

// MARK: - AX observer (§23.3: app-driven frame changes of locked windows)

/// Watches windows for AX moved / resized / destroyed notifications. The token `watch` returns keeps the watch
/// alive; dropping it ends it. Main thread.
public protocol WindowWatchPort: AnyObject {
    func watch(_ window: WindowPort, onChange: @escaping () -> Void, onDestroyed: @escaping () -> Void) -> AnyObject?
}

/// `WindowWatchPort` over `AXObserver` (one observer per app, on the main run loop). No permission beyond
/// Accessibility.
public final class AXWindowWatcher: WindowWatchPort {
    private final class Entry {
        let element: AXUIElement
        /// The number in `registry` (the observer's refcon).
        let id: Int
        init(element: AXUIElement, id: Int) { self.element = element; self.id = id }
    }

    /// Ends its watch when released.
    private final class Token {
        weak var owner: AXWindowWatcher?
        let entry: Entry
        let pid: Int32
        init(owner: AXWindowWatcher, entry: Entry, pid: Int32) { self.owner = owner; self.entry = entry; self.pid = pid }
        deinit { owner?.end(entry, pid: pid) }
    }

    private var observers: [Int32: AXObserver] = [:]
    private var entries: [Int32: [Entry]] = [:]
    private static let notifications = [kAXMovedNotification, kAXResizedNotification, kAXUIElementDestroyedNotification]

    /// The callbacks of live watches by number. The observer's refcon is that number, never a pointer to an object:
    /// a notification already queued when its watch ends finds nothing here instead of a freed object. Main thread.
    final class Registry {
        private var next = 0
        private var live: [Int: (change: () -> Void, destroyed: () -> Void)] = [:]
        func add(change: @escaping () -> Void, destroyed: @escaping () -> Void) -> Int {
            next += 1
            live[next] = (change, destroyed)
            return next
        }
        func remove(_ id: Int) { live[id] = nil }
        var count: Int { live.count }
        /// One AX notification for watch `id`; false = that watch has ended (ignored).
        @discardableResult
        func deliver(_ id: Int, destroyed: Bool) -> Bool {
            guard let e = live[id] else { return false }
            if destroyed { e.destroyed() } else { e.change() }
            return true
        }
        static func refcon(_ id: Int) -> UnsafeMutableRawPointer? { UnsafeMutableRawPointer(bitPattern: id) }
        static func id(_ refcon: UnsafeMutableRawPointer?) -> Int? { refcon.map { Int(bitPattern: $0) } }
    }
    nonisolated(unsafe) static let registry = Registry()

    public init() {}

    public func watch(_ window: WindowPort, onChange: @escaping () -> Void, onDestroyed: @escaping () -> Void) -> AnyObject? {
        guard let ax = (window as? LandingWindow)?.base as? AXWindow ?? window as? AXWindow else { return nil }
        let pid = ax.pid
        guard let observer = observer(for: pid) else { return nil }
        let entry = Entry(element: ax.element, id: Self.registry.add(change: onChange, destroyed: onDestroyed))
        let refcon = Registry.refcon(entry.id)
        for n in Self.notifications { AXObserverAddNotification(observer, ax.element, n as CFString, refcon) }
        entries[pid, default: []].append(entry)
        return Token(owner: self, entry: entry, pid: pid)
    }

    private func observer(for pid: Int32) -> AXObserver? {
        if let o = observers[pid] { return o }
        var created: AXObserver?
        let callback: AXObserverCallback = { _, _, notification, refcon in
            guard let id = Registry.id(refcon) else { return }
            AXWindowWatcher.registry.deliver(id, destroyed: (notification as String) == kAXUIElementDestroyedNotification)
        }
        guard AXObserverCreate(pid, callback, &created) == .success, let o = created else { return nil }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .defaultMode)
        observers[pid] = o
        return o
    }

    private func end(_ entry: Entry, pid: Int32) {
        Self.registry.remove(entry.id)
        guard let observer = observers[pid] else { return }
        for n in Self.notifications { AXObserverRemoveNotification(observer, entry.element, n as CFString) }
        entries[pid]?.removeAll { $0 === entry }
        if entries[pid]?.isEmpty ?? true {
            entries[pid] = nil
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
            observers[pid] = nil
        }
    }
}
