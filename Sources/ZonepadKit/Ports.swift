import Foundation
@_exported import ZonepadCore

public enum ZonepadKitVersion { public static let value = "0.1.0" }

/// A single on-screen window controlled through Accessibility (AX coordinates, y down).
public protocol WindowPort: AnyObject {
    var frame: Rect? { get }
    var isFullScreen: Bool { get }
    var isResizable: Bool { get }
    var pid: Int32 { get }
    func setFrame(_: Rect)
    func setOrigin(x: Double, y: Double)
    func focus()
}

public protocol AccessibilityPort: AnyObject {
    func isTrusted() -> Bool
    func isSecureInputActive() -> Bool
    func focusedWindow() -> WindowPort?
    func frontWindow(ofApp name: String) -> WindowPort?
    func window(for: WindowSnapshot) -> WindowPort?
    /// Visible windows, front-to-back.
    func visibleWindows() -> [WindowSnapshot]
    func moveCursor(toX: Double, y: Double)
}

public protocol DisplayPort: AnyObject {
    func displays() -> [DisplayInfo]
}

public protocol FeedbackPort: AnyObject {
    func beep()
}

public protocol WindowMover: AnyObject {
    func move(_ window: WindowPort, to target: Rect, from: Rect?)
}

/// Applies the size rule at once: resizable → one `setFrame`; non-resizable → origin only.
public final class ImmediateMover: WindowMover {
    public init() {}
    public func move(_ window: WindowPort, to target: Rect, from: Rect?) {
        if window.isResizable {
            window.setFrame(target)
        } else {
            window.setOrigin(x: target.x, y: target.y)
        }
    }
}
