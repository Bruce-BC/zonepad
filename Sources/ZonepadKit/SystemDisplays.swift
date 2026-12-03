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
                        visibleFrame: Coordinates.axRect(fromCocoa: $0.visibleFrame, primaryHeight: h),
                        name: $0.localizedName)  // §16.18: `zonepad list monitors`
        }
    }

    /// §23.3: the displays as the window server has them now (`CGGetActiveDisplayList` · `CGDisplayBounds`), not
    /// AppKit's `NSScreen` list, which changes only when `didChangeScreenParameters` arrives — macOS may move windows
    /// before that. The usable area keeps each display's insets (menu bar, Dock) from the `NSScreen` list.
    public static func liveDisplays() -> [DisplayInfo] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }
        let cg = unmirrored(Array(ids.prefix(Int(count))), mirrorOf: CGDisplayMirrorsDisplay).map { id -> (String, Rect) in
            let b = CGDisplayBounds(id)  // CG global: top-left origin, y down (= AX)
            return (identifier(displayID: id), Rect(x: b.minX, y: b.minY, width: b.width, height: b.height))
        }
        return live(cg: cg, cached: SystemDisplays().displays())
    }

    /// The displays without the mirrors: a display that mirrors another (`mirrorOf` ≠ `kCGNullDirectDisplay`) shows
    /// the same picture and is not in AppKit's list; the display it mirrors stays.
    static func unmirrored(_ ids: [CGDirectDisplayID], mirrorOf: (CGDirectDisplayID) -> CGDirectDisplayID) -> [CGDirectDisplayID] {
        ids.filter { mirrorOf($0) == kCGNullDirectDisplay }
    }

    /// The CG displays (`id`, bounds) with the usable area of the cached display of the same id, moved and resized
    /// with it (its insets kept); a display not cached yet = its whole frame.
    static func live(cg: [(id: String, bounds: Rect)], cached: [DisplayInfo]) -> [DisplayInfo] {
        cg.map { d in
            guard let c = cached.first(where: { $0.id == d.id }) else {
                return DisplayInfo(id: d.id, frame: d.bounds, visibleFrame: d.bounds)
            }
            let left = c.visibleFrame.minX - c.frame.minX, top = c.visibleFrame.minY - c.frame.minY
            let right = c.frame.maxX - c.visibleFrame.maxX, bottom = c.frame.maxY - c.visibleFrame.maxY
            let visible = Rect(x: d.bounds.minX + left, y: d.bounds.minY + top,
                               width: d.bounds.width - left - right, height: d.bounds.height - top - bottom)
            return DisplayInfo(id: d.id, frame: d.bounds, visibleFrame: visible, name: c.name)
        }
    }

    /// Display UUID string (stable across reconnects); falls back to the display number.
    public static func identifier(of screen: NSScreen) -> String {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return screen.localizedName
        }
        return identifier(displayID: CGDirectDisplayID(number.uint32Value))
    }

    static func identifier(displayID id: CGDirectDisplayID) -> String {
        if let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue(),
           let text = CFUUIDCreateString(nil, uuid) as String? {
            return text
        }
        return "display-\(id)"
    }
}
