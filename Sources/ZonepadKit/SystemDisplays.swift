import AppKit
import CoreGraphics
import ZonepadCore

/// Cocoa (origin bottom-left of the primary display, y up) ↔ AX/CG global (origin top-left, y down).
public enum Coordinates {
    public static func axRect(fromCocoa r: CGRect, primaryHeight: Double) -> Rect {
        Rect(x: Double(r.minX), y: primaryHeight - Double(r.maxY), width: Double(r.width), height: Double(r.height))
    }

    public static func cocoaRect(fromAX r: Rect, primaryHeight: Double) -> CGRect {
        CGRect(x: r.x, y: primaryHeight - r.maxY, width: r.width, height: r.height)
    }

    /// Height of the primary display (the one holding the menu bar, `NSScreen.screens[0]`).
    public static var primaryHeight: Double { Double(NSScreen.screens.first?.frame.height ?? 0) }
}

/// Displays are read at every call, so reconfiguration is picked up at the next action (ZP-03).
public final class SystemDisplays: DisplayPort {
    public init() {}

    public func displays() -> [DisplayInfo] {
        let screens = NSScreen.screens
        guard let primary = screens.first else { return [] }
        let h = Double(primary.frame.height)
        return screens.map {
            DisplayInfo(id: Self.identifier(of: $0),
                        frame: Coordinates.axRect(fromCocoa: $0.frame, primaryHeight: h),
                        visibleFrame: Coordinates.axRect(fromCocoa: $0.visibleFrame, primaryHeight: h))
        }
    }

    /// Display UUID string (stable across reconnects); falls back to the display number.
    public static func identifier(of screen: NSScreen) -> String {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return screen.localizedName
        }
        let id = CGDirectDisplayID(number.uint32Value)
        if let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue(),
           let text = CFUUIDCreateString(nil, uuid) as String? {
            return text
        }
        return "display-\(id)"
    }
}
