import AppKit
import ZonepadCore

/// What the menu bar shows (§7.1): normal · no permission · Secure Input · config error (line N).
public struct AppStatus: Equatable {
    public enum Kind: Equatable { case normal, noPermission, secureInput, configError }
    public var trusted: Bool
    public var secureInput: Bool
    public var configError: ConfigError?
    public init(trusted: Bool, secureInput: Bool, configError: ConfigError?) {
        self.trusted = trusted; self.secureInput = secureInput; self.configError = configError
    }

    /// Most severe first: without permission nothing works; Secure Input blocks keys for now;
    /// a config error keeps the previous configuration running.
    public var kind: Kind {
        if !trusted { return .noPermission }
        if secureInput { return .secureInput }
        if configError != nil { return .configError }
        return .normal
    }

    public static func configErrorText(_ e: ConfigError) -> String {
        e.line.map { "config error (line \($0))" } ?? "config error"
    }

    public var lines: [String] {
        var l: [String] = []
        if !trusted { l.append("No Accessibility permission") }
        if secureInput { l.append("Secure Input on — keys blocked") }
        if let e = configError { l.append(Self.configErrorText(e)) }
        return l.isEmpty ? ["zonepad: running"] : l
    }
}

public final class MenuBarController: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private let onReload: () -> Void
    private let onOpenConfig: () -> Void
    private let onQuit: () -> Void
    /// Whether placed-zone pins are on now (§16.6): config value unless the menu / CLI overrode it.
    private let pinsEnabled: () -> Bool
    private let onTogglePins: () -> Void
    private var status: AppStatus?

    /// Menu item for placed-zone pins (§16.6); checked = `PinStore.isEnabled`.
    public static let pinMenuTitle = "배치 구역 고정"

    public static func pinMenuChecked(pins: PinStore, configuration: ZonepadConfiguration) -> Bool {
        pins.isEnabled(configuration)
    }

    /// Flips the current state into `enabledOverride` (kept until the app restarts, like `zonepad pin on|off`).
    public static func togglePins(_ pins: PinStore, configuration: ZonepadConfiguration) {
        pins.enabledOverride = !pins.isEnabled(configuration)
    }

    public init(onReload: @escaping () -> Void, onOpenConfig: @escaping () -> Void, onQuit: @escaping () -> Void,
                pinsEnabled: @escaping () -> Bool = { false }, onTogglePins: @escaping () -> Void = {}) {
        self.onReload = onReload; self.onOpenConfig = onOpenConfig; self.onQuit = onQuit
        self.pinsEnabled = pinsEnabled; self.onTogglePins = onTogglePins
        super.init()
        menu.delegate = self
        item.menu = menu
    }

    public func update(_ next: AppStatus) {
        guard next != status else { return }
        status = next
        let symbol: String
        switch next.kind {
        case .normal: symbol = "rectangle.split.2x2"
        case .noPermission: symbol = "exclamationmark.triangle"
        case .secureInput: symbol = "lock"
        case .configError: symbol = "exclamationmark.circle"
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "zonepad")
        image?.isTemplate = true
        item.button?.image = image
        item.button?.toolTip = next.lines.joined(separator: "\n")
    }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for line in status?.lines ?? [] {
            let i = NSMenuItem(title: line, action: nil, keyEquivalent: "")
            i.isEnabled = false
            menu.addItem(i)
        }
        if status?.trusted == false {
            menu.addItem(action("Open Accessibility Settings…", #selector(openAccessibility)))
        }
        menu.addItem(.separator())
        menu.addItem(action("Reload Config", #selector(reload)))
        menu.addItem(action("Open Config", #selector(openConfig)))
        let login = action("Start at Login", #selector(toggleLogin))
        login.state = LoginItem.isEnabled ? .on : .off
        menu.addItem(login)
        let pins = action(Self.pinMenuTitle, #selector(togglePins))
        pins.state = pinsEnabled() ? .on : .off
        menu.addItem(pins)
        menu.addItem(.separator())
        menu.addItem(action("Quit zonepad", #selector(quit)))
    }

    private func action(_ title: String, _ selector: Selector) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: selector, keyEquivalent: "")
        i.target = self
        return i
    }

    @objc private func reload() { onReload() }
    @objc private func openConfig() { onOpenConfig() }
    @objc private func quit() { onQuit() }
    @objc private func togglePins() { onTogglePins() }

    @objc private func toggleLogin() {
        if let message = LoginItem.setEnabled(!LoginItem.isEnabled) {
            let alert = NSAlert()
            alert.messageText = "Start at Login could not be changed"
            alert.informativeText = message
            NSApp.activate()  // an accessory app's alert would otherwise open behind the frontmost app
            alert.runModal()
        }
    }

    @objc private func openAccessibility() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}
