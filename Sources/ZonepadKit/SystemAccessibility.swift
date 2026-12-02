import AppKit
import ApplicationServices
import Carbon.HIToolbox
import ZonepadCore

/// One AX window. Frames are AX global coordinates (top-left origin, y down). No private API.
final class AXWindow: WindowPort {
    let element: AXUIElement
    init(_ element: AXUIElement) { self.element = element }

    var pid: Int32 {
        var p: pid_t = 0
        AXUIElementGetPid(element, &p)
        return p
    }

    var frame: Rect? {
        guard let pos = AXSupport.point(element, kAXPositionAttribute),
              let size = AXSupport.size(element, kAXSizeAttribute) else { return nil }
        return Rect(x: Double(pos.x), y: Double(pos.y), width: Double(size.width), height: Double(size.height))
    }

    var isFullScreen: Bool { AXSupport.bool(element, "AXFullScreen") ?? false }

    var isResizable: Bool {
        var settable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(element, kAXSizeAttribute as CFString, &settable) == .success && settable.boolValue
    }

    /// size → position → size: the first size lets a big window fit the target monitor, the last fixes clamping.
    func setFrame(_ r: Rect) {
        AXSupport.setSize(element, CGSize(width: r.width, height: r.height))
        AXSupport.setPoint(element, CGPoint(x: r.x, y: r.y))
        AXSupport.setSize(element, CGSize(width: r.width, height: r.height))
    }

    func setOrigin(x: Double, y: Double) { AXSupport.setPoint(element, CGPoint(x: x, y: y)) }

    func exitFullScreen() {
        AXUIElementSetAttributeValue(element, "AXFullScreen" as CFString, kCFBooleanFalse)
    }

    func focus() {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(app, kAXFocusedWindowAttribute as CFString, element)
        // public AX: bring the owning app forward — a background app's NSRunningApplication.activate() request
        // may be declined by macOS 14+ cooperative activation
        AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(element, kAXRaiseAction as CFString)
        NSRunningApplication(processIdentifier: pid)?.activate()  // secondary
    }
}

enum AXSupport {
    static func copy(_ e: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, attribute as CFString, &value) == .success else { return nil }
        return value
    }

    static func element(_ e: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let v = copy(e, attribute), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    static func elements(_ e: AXUIElement, _ attribute: String) -> [AXUIElement] {
        (copy(e, attribute) as? [AnyObject])?.compactMap {
            CFGetTypeID($0) == AXUIElementGetTypeID() ? ($0 as! AXUIElement) : nil
        } ?? []
    }

    static func bool(_ e: AXUIElement, _ attribute: String) -> Bool? { (copy(e, attribute) as? NSNumber)?.boolValue }

    static func point(_ e: AXUIElement, _ attribute: String) -> CGPoint? {
        guard let v = copy(e, attribute), CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero
        return AXValueGetValue(v as! AXValue, .cgPoint, &p) ? p : nil
    }

    static func size(_ e: AXUIElement, _ attribute: String) -> CGSize? {
        guard let v = copy(e, attribute), CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var s = CGSize.zero
        return AXValueGetValue(v as! AXValue, .cgSize, &s) ? s : nil
    }

    static func setPoint(_ e: AXUIElement, _ p: CGPoint) {
        var p = p
        if let v = AXValueCreate(.cgPoint, &p) { AXUIElementSetAttributeValue(e, kAXPositionAttribute as CFString, v) }
    }

    static func setSize(_ e: AXUIElement, _ s: CGSize) {
        var s = s
        if let v = AXValueCreate(.cgSize, &s) { AXUIElementSetAttributeValue(e, kAXSizeAttribute as CFString, v) }
    }
}

public final class SystemAccessibility: AccessibilityPort {
    private let systemWide = AXUIElementCreateSystemWide()

    public init() {
        // a hung app must not stall zonepad: AX messages give up after 0.5 s (system-wide = global default)
        AXUIElementSetMessagingTimeout(systemWide, 0.5)
    }

    public func isTrusted() -> Bool { AXIsProcessTrusted() }

    public func isSecureInputActive() -> Bool { IsSecureEventInputEnabled() }

    public func focusedWindow() -> WindowPort? {
        if let app = AXSupport.element(systemWide, kAXFocusedApplicationAttribute),
           let w = AXSupport.element(app, kAXFocusedWindowAttribute) {
            return AXWindow(w)
        }
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        return AXSupport.element(AXUIElementCreateApplication(pid), kAXFocusedWindowAttribute).map(AXWindow.init)
    }

    /// Matches the localized app name (case-insensitive) or the bundle identifier.
    public func frontWindow(ofApp name: String) -> WindowPort? {
        let lower = name.lowercased()
        guard let app = NSWorkspace.shared.runningApplications.first(where: {
            $0.localizedName?.lowercased() == lower || $0.bundleIdentifier?.lowercased() == lower
        }) else { return nil }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        if let w = AXSupport.element(element, kAXFocusedWindowAttribute) ?? AXSupport.elements(element, kAXWindowsAttribute).first {
            return AXWindow(w)
        }
        return nil
    }

    /// AX window of the same pid whose frame matches the snapshot within 1 px (§14: pid + frame).
    public func window(for snapshot: WindowSnapshot) -> WindowPort? {
        let app = AXUIElementCreateApplication(snapshot.pid)
        for e in AXSupport.elements(app, kAXWindowsAttribute) {
            let w = AXWindow(e)
            guard let f = w.frame else { continue }
            if abs(f.x - snapshot.frame.x) <= 1, abs(f.y - snapshot.frame.y) <= 1,
               abs(f.width - snapshot.frame.width) <= 1, abs(f.height - snapshot.frame.height) <= 1 {
                return w
            }
        }
        return nil
    }

    /// On-screen layer-0 windows, front to back. Titles are not read (no Screen Recording permission).
    public func visibleWindows() -> [WindowSnapshot] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [] }
        let own = ProcessInfo.processInfo.processIdentifier
        return list.compactMap { info in
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  let id = info[kCGWindowNumber as String] as? Int,
                  let pid = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, pid != own,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  bounds.width > 1, bounds.height > 1
            else { return nil }
            if let alpha = info[kCGWindowAlpha as String] as? Double, alpha <= 0 { return nil }
            let app = info[kCGWindowOwnerName as String] as? String ?? ""
            return WindowSnapshot(id: id, pid: pid, app: app, title: "",
                                  frame: Rect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: bounds.height))
        }
    }

    public func moveCursor(toX x: Double, y: Double) {
        CGWarpMouseCursorPosition(CGPoint(x: x, y: y))
        CGAssociateMouseAndMouseCursorPosition(1)
    }
}

public final class SystemFeedback: FeedbackPort {
    public init() {}
    public func beep() { NSSound.beep() }
}
