import AppKit
import SwiftUI
import ZonepadCore

/// spec §24.1 ZP-85: the settings window — menu 「설정…」 (`cmd+,`), CLI `zonepad settings`. An `NSWindow` hosting the
/// SwiftUI views; every key goes to `SettingsModel.handle` first (§24.3), so the window works without a mouse and
/// without macOS 「Keyboard navigation」. Main thread only.
public final class SettingsWindowController: NSObject, NSWindowDelegate {
    public let model: SettingsModel
    private var window: SettingsWindow?

    /// DIRECTIVES §2 (no mouse): who gets the keyboard back when the window closes — the app other than zonepad
    /// used last while the window was open (the frontmost one when it opened, then each app activated since). An
    /// app that quit meanwhile, or none: zonepad hides, which hands the keyboard to the app macOS puts in front.
    /// Apps are process ids.
    struct KeyboardReturn {
        var frontmost: () -> pid_t?
        var isZonepad: (pid_t) -> Bool
        var isRunning: (pid_t) -> Bool
        var activate: (pid_t) -> Void
        var hideApp: () -> Void
        /// Calls the handler with each app activated from now on; returns how to stop.
        var observe: (@escaping (pid_t) -> Void) -> (() -> Void) = { _ in {} }

        static let system = KeyboardReturn(
            frontmost: { NSWorkspace.shared.frontmostApplication?.processIdentifier },
            isZonepad: { $0 == ProcessInfo.processInfo.processIdentifier },
            isRunning: { NSRunningApplication(processIdentifier: $0).map { !$0.isTerminated } ?? false },
            activate: { pid in
                guard let app = NSRunningApplication(processIdentifier: pid) else { return }
                NSApp.yieldActivation(to: app)  // macOS 14 cooperative activation: zonepad is active as it closes
                app.activate()
            },
            hideApp: { NSApp.hide(nil) },
            observe: { handler in
                let center = NSWorkspace.shared.notificationCenter
                let token = center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
                    if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication { handler(app.processIdentifier) }
                }
                return { center.removeObserver(token) }
            })
    }
    var keyboardReturn = KeyboardReturn.system
    /// While the window is open: the app to give the keyboard back to, and how to stop following activations.
    private var lastOther: pid_t?
    private var stopObserving: (() -> Void)?
    private var isOpen = false

    public static let size = NSSize(width: 720, height: 640)

    public init(model: SettingsModel) {
        self.model = model
        super.init()
        model.onClose = { [weak self] in self?.window?.performClose(nil) }
    }

    public var isVisible: Bool { window?.isVisible ?? false }

    /// Opens (or brings forward) the window, on `tab` if given, and takes the keyboard.
    public func show(tab: SettingsTab? = nil) {
        willShow()
        let w = window ?? makeWindow()
        if let tab { model.select(tab: tab) }
        NSApp.activate()  // an accessory app's window would otherwise stay behind the frontmost app
        w.makeKeyAndOrderFront(nil)
    }

    /// Before the window comes forward: the files are read again and, as it opens, the frontmost app is remembered
    /// and activations are followed until it closes.
    func willShow() {
        model.refresh()
        guard !isOpen else { return }
        isOpen = true
        lastOther = keyboardReturn.frontmost().flatMap { keyboardReturn.isZonepad($0) ? nil : $0 }
        stopObserving = keyboardReturn.observe { [weak self] in self?.appActivated($0) }
    }

    /// An app came to the front while the window is open: the last one other than zonepad gets the keyboard back.
    func appActivated(_ pid: pid_t) {
        guard isOpen, !keyboardReturn.isZonepad(pid) else { return }
        lastOther = pid
    }

    /// The files changed (the store reloaded): the open window shows the new values.
    public func refresh() {
        window?.title = SettingsText.windowTitle  // §24.5: the language may have changed
        guard isVisible else { return }
        model.refresh()
    }

    private func makeWindow() -> SettingsWindow {
        let w = SettingsWindow(contentRect: NSRect(origin: .zero, size: Self.size),
                               styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.title = SettingsText.windowTitle
        w.model = model
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.contentView = NSHostingView(rootView: SettingsRootView(model: model))
        w.setContentSize(Self.size)
        w.contentMinSize = NSSize(width: 700, height: 560)
        w.center()
        w.setFrameAutosaveName("ZonepadSettings")
        window = w
        return w
    }

    public func windowWillClose(_ notification: Notification) {
        model.endInteraction()
        model.forgetUndo()  // §24.2: cmd+z while the window is open
        // esc, cmd+w, the close button: the keyboard goes back to the app it came from (DIRECTIVES §2)
        guard isOpen else { return }
        isOpen = false
        stopObserving?(); stopObserving = nil
        if let pid = lastOther, keyboardReturn.isRunning(pid) { keyboardReturn.activate(pid) } else { keyboardReturn.hideApp() }
        lastOther = nil
    }

    /// The window lost the keyboard (cmd+tab, a click elsewhere): a chord recording stops, or zonepad's chords
    /// would keep passing through to every app.
    public func windowDidResignKey(_ notification: Notification) {
        model.cancelRecording()
    }

    /// Offscreen picture of the window's content (tests and the review PNGs): `appearance` light or dark.
    static func render(model: SettingsModel, appearance: NSAppearance.Name, size: NSSize = size) -> NSBitmapImageRep? {
        let host = NSHostingView(rootView: SettingsRootView(model: model))
        host.frame = NSRect(origin: .zero, size: size)
        let w = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: size), styleMask: [.borderless],
                         backing: .buffered, defer: false)
        w.appearance = NSAppearance(named: appearance)
        w.contentView = host
        w.orderBack(nil)
        defer { w.orderOut(nil) }
        for _ in 0..<3 {
            host.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        }
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep
    }
}

/// Routes key downs to the model before AppKit and SwiftUI see them. While a text field is typed into, only return,
/// esc and tab go to the model (typing stays the field's).
final class SettingsWindow: NSWindow {
    weak var model: SettingsModel?

    override var canBecomeKey: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, let model, Self.route(event, to: model) { return }
        super.sendEvent(event)
    }

    private static let editActions: [PhysicalKey: Selector] = [
        .v: #selector(NSText.paste(_:)), .c: #selector(NSText.copy(_:)), .x: #selector(NSText.cut(_:)),
        .a: #selector(NSText.selectAll(_:)), .z: Selector(("undo:")),
    ]

    static func route(_ event: NSEvent, to model: SettingsModel) -> Bool {
        let isRepeat = event.isARepeat
        var key = PhysicalKey(code: event.keyCode)
        if event.keyCode == 76 { key = .returnKey }  // keypad enter
        let mods = Modifiers(cocoaFlags: event.modifierFlags.rawValue)
        if case .editingText = model.interaction, ![.returnKey, .escape, .tab].contains(key) {
            // the accessory app has no Edit menu: the text field's cmd+v / c / x / a / z are sent here
            if mods == .command, let action = editActions[key] { return NSApp.sendAction(action, to: nil, from: nil) }
            return false
        }
        return model.handle(key, mods, isRepeat: isRepeat)
    }
}
