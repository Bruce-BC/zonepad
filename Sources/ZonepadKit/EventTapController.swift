import ApplicationServices
import CoreGraphics
import Darwin
import Foundation
import ZonepadCore

/// Milliseconds on the mach-absolute-time base (the base of `CGEvent.timestamp`).
public enum MonotonicClock {
    private static let timebase: (numer: UInt32, denom: UInt32) = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return (info.numer, info.denom)
    }()

    public static func now() -> Millis { millis(fromMachTime: mach_absolute_time()) }

    public static func millis(fromMachTime t: UInt64) -> Millis {
        millis(fromMachTime: t, numer: timebase.numer, denom: timebase.denom)
    }

    /// Unit of `CGEvent.timestamp`: documented as nanoseconds since startup, reported as mach ticks on Apple silicon.
    public enum TimestampUnit: Equatable, Sendable { case machTicks, nanoseconds }

    /// Picks the base the event timestamp is closer to (both "now" values sampled at conversion time).
    public static func timestampUnit(eventTimestamp t: UInt64, machNow: UInt64, nanosNow: UInt64) -> TimestampUnit {
        let toMach = t > machNow ? t - machNow : machNow - t
        let toNanos = t > nanosNow ? t - nanosNow : nanosNow - t
        return toMach <= toNanos ? .machTicks : .nanoseconds
    }

    /// Event timestamp → ms on the `now()` base (CLOCK_UPTIME_RAW is mach time in nanoseconds).
    public static func millis(eventTimestamp t: UInt64, unit: TimestampUnit) -> Millis {
        switch unit {
        case .machTicks: return millis(fromMachTime: t)
        case .nanoseconds: return Int(t / 1_000_000)
        }
    }

    /// Furthest an event may convert from "now" and still be trusted.
    static let plausibleSkewMs: Millis = 10_000

    /// Event timestamp → ms on the `now()` base, plus the unit to cache afterwards. A zero timestamp, or one
    /// that converts to more than 10 s from now (a bad unit decision or a synthetic event), gives `now` and
    /// leaves the cache as it was, so one odd event never fixes the unit for the rest of the run.
    public static func eventMillis(timestamp t: UInt64, cached: TimestampUnit?, machNow: UInt64,
                                   nanosNow: UInt64) -> (millis: Millis, unit: TimestampUnit?) {
        let now = millis(fromMachTime: machNow)
        guard t != 0 else { return (now, cached) }
        let unit = cached ?? timestampUnit(eventTimestamp: t, machNow: machNow, nanosNow: nanosNow)
        let ms = millis(eventTimestamp: t, unit: unit)
        guard abs(ms - now) <= plausibleSkewMs else { return (now, cached) }
        return (ms, unit)
    }

    /// ticks × numer / denom = nanoseconds.
    public static func millis(fromMachTime t: UInt64, numer: UInt32, denom: UInt32) -> Millis {
        guard denom != 0 else { return Int(t / 1_000_000) }
        let nanos: Double = Double(t) * Double(numer) / Double(denom)  // §25.9: two steps type-check fast
        return Int(nanos / 1_000_000)
    }
}

/// Session-level keyboard tap serviced on its own thread's run loop, so main-thread work
/// (AX calls to a hung app, overlay drawing, CLI requests) never delays system-wide keystrokes.
/// The handler runs on the tap thread and must not block; `perform` posts work to that thread.
/// `start`, `stop` and `isRunning` are thread-safe.
public final class EventTapController {
    private let handler: (InputEvent) -> Bool
    /// Called on the tap thread after the system disabled the tap (timeout / user input), once the tap was
    /// re-enabled — or stopped, when Accessibility permission is gone.
    public var onDisabled: (() -> Void)?
    /// Read on the tap thread when the system disables the tap.
    public var isTrusted: () -> Bool = { AXIsProcessTrusted() }
    /// §21.2: the app log (ZE201 when the system disabled the tap by a timeout and it was re-enabled).
    public var log: AppLog?
    private let lock = NSLock()
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var thread: TapThread?
    /// Decided on the first event and cached (tap thread only).
    private var timestampUnit: MonotonicClock.TimestampUnit?
    /// §23.2 / §23.4: the listen-only left-button tap, only while a monitor is magnet or locked (`setMouseListening`).
    /// Its events go to `mouseHandler` on the tap thread; it never swallows or changes one.
    public var mouseHandler: ((MouseInput) -> Void)?
    private var mouseTap: CFMachPort?
    private var mouseSource: CFRunLoopSource?

    public init(handler: @escaping (InputEvent) -> Bool) { self.handler = handler }

    public var isRunning: Bool {
        lock.lock(); defer { lock.unlock() }
        return tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false
    }

    /// Runs `block` on the tap thread (starting the thread if needed).
    public func perform(_ block: @escaping () -> Void) {
        let loop = runLoop()
        CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue, block)
        CFRunLoopWakeUp(loop)
    }

    private func runLoop() -> CFRunLoop {
        lock.lock(); defer { lock.unlock() }
        if let t = thread { return t.loop }
        let t = TapThread()
        t.start()
        t.ready.wait()
        thread = t
        return t.loop
    }

    /// false when the tap cannot be created (no Accessibility permission).
    @discardableResult
    public func start() -> Bool {
        let loop = runLoop()
        lock.lock(); defer { lock.unlock() }
        if let port = tap { return CGEvent.tapIsEnabled(tap: port) }
        let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
            | (1 << CGEventType.flagsChanged.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let controller = Unmanaged<EventTapController>.fromOpaque(refcon).takeUnretainedValue()
            return controller.process(type: type, event: event)
        }
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: CGEventMask(mask), callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { return false }
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(loop, src, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        tap = port
        source = src
        return true
    }

    /// Releases the keyboard at once from any thread (no wait for main or the tap thread).
    public func stop() {
        lock.lock()
        let port = tap, src = source, loop = thread?.loop
        tap = nil; source = nil
        lock.unlock()
        guard let port else { return }
        CGEvent.tapEnable(tap: port, enable: false)
        if let src, let loop { CFRunLoopRemoveSource(loop, src, .commonModes) }
        CFMachPortInvalidate(port)
    }

    deinit { stop(); setMouseListening(false) }

    /// Whether the mouse tap is up.
    public var isMouseListening: Bool {
        lock.lock(); defer { lock.unlock() }
        return mouseTap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false
    }

    /// §23.4: turns the listen-only mouse tap on (a monitor is magnet or locked) or off (every monitor is normal: the
    /// keyboard tap alone, as before). Any thread. false = it could not be created (no Accessibility permission).
    @discardableResult
    public func setMouseListening(_ on: Bool) -> Bool {
        lock.lock()
        let port = mouseTap, src = mouseSource
        if !on { mouseTap = nil; mouseSource = nil }
        lock.unlock()
        guard on else {
            if let port {
                CGEvent.tapEnable(tap: port, enable: false)
                if let src, let loop = existingLoop() { CFRunLoopRemoveSource(loop, src, .commonModes) }
                CFMachPortInvalidate(port)
            }
            return true
        }
        if let port { return CGEvent.tapIsEnabled(tap: port) }
        let loop = runLoop()
        let mask = (1 << CGEventType.leftMouseDown.rawValue) | (1 << CGEventType.leftMouseUp.rawValue)
            | (1 << CGEventType.leftMouseDragged.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let controller = Unmanaged<EventTapController>.fromOpaque(refcon).takeUnretainedValue()
            controller.processMouse(type: type, event: event)
            return Unmanaged.passUnretained(event)
        }
        guard let created = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
            eventsOfInterest: CGEventMask(mask), callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { return false }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, created, 0)
        CFRunLoopAddSource(loop, source, .commonModes)
        CGEvent.tapEnable(tap: created, enable: true)
        lock.lock(); mouseTap = created; mouseSource = source; lock.unlock()
        return true
    }

    private func existingLoop() -> CFRunLoop? {
        lock.lock(); defer { lock.unlock() }
        return thread?.loop
    }

    private func processMouse(type: CGEventType, event: CGEvent) {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            lock.lock(); let port = mouseTap; lock.unlock()
            if let port, isTrusted() { CGEvent.tapEnable(tap: port, enable: true) }
        default:
            let p = event.location
            guard let input = Self.mouseInput(type: type, x: Double(p.x), y: Double(p.y), flags: event.flags,
                                              at: eventTime(event.timestamp)) else { return }
            mouseHandler?(input)
        }
    }

    /// A left-button event → `MouseInput` (AX coordinates: the event location is already top-left based); other
    /// types give nil.
    public static func mouseInput(type: CGEventType, x: Double, y: Double, flags: CGEventFlags, at time: Millis) -> MouseInput? {
        let p = Point(x: x, y: y)
        switch type {
        case .leftMouseDown: return .down(p, at: time)
        case .leftMouseDragged: return .dragged(p, at: time)
        case .leftMouseUp: return .up(p, shift: flags.contains(.maskShift), at: time)
        default: return nil
        }
    }

    private func process(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if isTrusted() {
                lock.lock(); let port = tap; lock.unlock()
                if let port { CGEvent.tapEnable(tap: port, enable: true) }
                if type == .tapDisabledByTimeout { log?.warn(.ze201, [("reenabled", port == nil ? "no" : "yes")]) }
            } else {
                stop()  // permission revoked: release the keyboard instead of re-enabling a tap that cannot work
            }
            onDisabled?()
            return Unmanaged.passUnretained(event)
        default:
            let swallow = Self.route(
                type: type, keyCode: event.getIntegerValueField(.keyboardEventKeycode), flags: event.flags,
                autorepeat: event.getIntegerValueField(.keyboardEventAutorepeat), at: eventTime(event.timestamp),
                handler: handler)
            return swallow ? nil : Unmanaged.passUnretained(event)
        }
    }

    /// Converts one tap event and hands it to `handler` (tap thread); true = swallow it. A flagsChanged reaches
    /// the handler as `.modifiers` (e.g. alt released confirms a tab-moved monitor cursor, §16.14) but is never
    /// swallowed, so other apps always see modifier state changes. Unconvertible events pass through untouched.
    public static func route(type: CGEventType, keyCode: Int64, flags: CGEventFlags, autorepeat: Int64, at time: Millis,
                             handler: (InputEvent) -> Bool) -> Bool {
        guard let input = inputEvent(type: type, keyCode: keyCode, flags: flags, autorepeat: autorepeat, at: time)
        else { return false }
        let swallow = handler(input)
        return type == .flagsChanged ? false : swallow
    }

    private func eventTime(_ t: UInt64) -> Millis {
        let r = MonotonicClock.eventMillis(timestamp: t, cached: timestampUnit, machNow: mach_absolute_time(),
                                           nanosNow: clock_gettime_nsec_np(CLOCK_UPTIME_RAW))
        timestampUnit = r.unit
        return r.millis
    }

    /// keyDown/keyUp → `InputEvent` by keycode, flagsChanged → `.modifiers` (the modifiers now held);
    /// modifiers from the device-independent bits only. Other types give nil (passed through untouched).
    public static func inputEvent(type: CGEventType, keyCode: Int64, flags: CGEventFlags, autorepeat: Int64,
                                  at time: Millis) -> InputEvent? {
        guard keyCode >= 0, keyCode <= Int64(UInt16.max) else { return nil }
        let key = PhysicalKey(code: UInt16(keyCode))
        switch type {
        case .keyDown:
            let stroke = KeyStroke(key: key, modifiers: Modifiers(cocoaFlags: UInt(flags.rawValue)), isRepeat: autorepeat != 0)
            return .keyDown(stroke, at: time)
        case .keyUp:
            return .keyUp(key, at: time)
        case .flagsChanged:
            return .modifiers(Modifiers(cocoaFlags: UInt(flags.rawValue)), at: time)
        default:
            return nil
        }
    }
}

/// Long-lived thread whose run loop services the tap, the deadline timer and the permission check.
private final class TapThread: Thread {
    let ready = DispatchSemaphore(value: 0)
    private(set) var loop: CFRunLoop!

    override init() {
        super.init()
        name = "zonepad.eventtap"
        qualityOfService = .userInteractive
    }

    override func main() {
        loop = CFRunLoopGetCurrent()
        RunLoop.current.add(NSMachPort(), forMode: .default)  // keeps the run loop alive without sources
        ready.signal()
        while true { CFRunLoopRun() }
    }
}
