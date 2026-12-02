import CoreGraphics
import Foundation
import ZonepadCore

public enum MonotonicClock {
    public static func now() -> Millis { Int(DispatchTime.now().uptimeNanoseconds / 1_000_000) }
}

/// Session-level keyboard tap on the main run loop. The handler decides swallow synchronously and
/// must not block (placement work is dispatched asynchronously by `SessionController`).
public final class EventTapController {
    private let handler: (InputEvent) -> Bool
    /// Called after the system disabled the tap (timeout / user input) and it was re-enabled.
    public var onDisabled: (() -> Void)?
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    public init(handler: @escaping (InputEvent) -> Bool) { self.handler = handler }

    public var isRunning: Bool { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

    /// false when the tap cannot be created (no Accessibility permission).
    @discardableResult
    public func start() -> Bool {
        if tap != nil { return isRunning }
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
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        tap = port
        source = src
        return true
    }

    public func stop() {
        guard let port = tap else { return }
        CGEvent.tapEnable(tap: port, enable: false)
        if let src = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes) }
        CFMachPortInvalidate(port)
        tap = nil
        source = nil
    }

    deinit { stop() }

    private func process(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let port = tap { CGEvent.tapEnable(tap: port, enable: true) }
            onDisabled?()
            return Unmanaged.passUnretained(event)
        default:
            guard let input = Self.inputEvent(
                type: type, keyCode: event.getIntegerValueField(.keyboardEventKeycode), flags: event.flags,
                autorepeat: event.getIntegerValueField(.keyboardEventAutorepeat), at: MonotonicClock.now())
            else { return Unmanaged.passUnretained(event) }
            return handler(input) ? nil : Unmanaged.passUnretained(event)
        }
    }

    /// keyDown/keyUp → `InputEvent` by keycode; modifiers from the device-independent bits only.
    /// Other types (flagsChanged, …) are passed through untouched.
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
        default:
            return nil
        }
    }
}
