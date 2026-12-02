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

/// §18 license items of the menu; nil on the controller (the license-free build) = none shown.
public struct LicenseMenu {
    /// `체험 N일 남음` / `라이선스: 평생` / `구독 (만료 …)` / `구독 유예 N일 남음` / `체험 종료`.
    public var statusLine: () -> String?
    public var hasLicense: () -> Bool
    public var onEnterKey: () -> Void
    public var onDeactivate: () -> Void
    /// Opens the customer portal; nil = no portal configured (item disabled).
    public var onManageDevices: (() -> Void)?
    public init(statusLine: @escaping () -> String?, hasLicense: @escaping () -> Bool, onEnterKey: @escaping () -> Void,
                onDeactivate: @escaping () -> Void, onManageDevices: (() -> Void)?) {
        self.statusLine = statusLine; self.hasLicense = hasLicense; self.onEnterKey = onEnterKey
        self.onDeactivate = onDeactivate; self.onManageDevices = onManageDevices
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
    /// §18: license status line and actions; nil = no license items.
    public var license: LicenseMenu?
    /// §16.17 「분할 편집…」 / §16.18 「모니터 순서…」: open the editors (keyboard from there on); nil = items not shown.
    public var onEditSplit: (() -> Void)?
    public var onMonitorOrder: (() -> Void)?

    public static let splitEditorMenuTitle = "분할 편집…"
    public static let monitorOrderMenuTitle = "모니터 순서…"

    public static let licenseMenuTitle = "라이선스…"
    public static let deactivateMenuTitle = "이 Mac 해제"
    public static let manageDevicesMenuTitle = "기기 관리…"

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
        if let line = license?.statusLine() {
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
        if onEditSplit != nil { menu.addItem(action(Self.splitEditorMenuTitle, #selector(editSplit))) }
        if onMonitorOrder != nil { menu.addItem(action(Self.monitorOrderMenuTitle, #selector(monitorOrder))) }
        if let license {
            menu.addItem(.separator())
            menu.addItem(action(Self.licenseMenuTitle, #selector(enterLicenseKey)))
            let free = action(Self.deactivateMenuTitle, #selector(deactivateLicense))
            free.isEnabled = license.hasLicense()
            menu.addItem(free)
            let manage = action(Self.manageDevicesMenuTitle, #selector(manageDevices))
            manage.isEnabled = license.onManageDevices != nil
            menu.addItem(manage)
        }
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
    @objc private func editSplit() { onEditSplit?() }
    @objc private func monitorOrder() { onMonitorOrder?() }
    @objc private func enterLicenseKey() { license?.onEnterKey() }
    @objc private func deactivateLicense() { license?.onDeactivate() }
    @objc private func manageDevices() { license?.onManageDevices?() }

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

// MARK: - license dialogs (§18.3 · §18.10): keyboard only — type or paste, return; esc cancels

/// A text field that takes ⌘V / ⌘C / ⌘X / ⌘A although the accessory app has no Edit menu.
private final class KeyField: NSTextField {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
              let chars = event.charactersIgnoringModifiers else { return super.performKeyEquivalent(with: event) }
        let selector: Selector?
        switch chars {
        case "v": selector = #selector(NSText.paste(_:))
        case "c": selector = #selector(NSText.copy(_:))
        case "x": selector = #selector(NSText.cut(_:))
        case "a": selector = #selector(NSText.selectAll(_:))
        default: selector = nil
        }
        if let selector, NSApp.sendAction(selector, to: nil, from: self) { return true }
        return super.performKeyEquivalent(with: event)
    }
}

public enum LicenseDialogs {
    /// 「라이선스…」: the key, or nil when cancelled.
    public static func askKey(statusLine: String?) -> String? {
        let alert = NSAlert()
        alert.messageText = "라이선스 키 입력"
        alert.informativeText = [statusLine, "구매 메일의 키를 붙여 넣고 return"].compactMap { $0 }.joined(separator: "\n")
        alert.addButton(withTitle: "활성화")
        alert.addButton(withTitle: "취소").keyEquivalent = "\u{1b}"  // esc (NSAlert maps it only for "Cancel")
        let field = KeyField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.placeholderString = "ZP-…"
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingMiddle
        alert.accessoryView = field
        alert.layout()
        alert.window.initialFirstResponder = field
        NSApp.activate()  // an accessory app's alert would otherwise open behind the frontmost app
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let key = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return key.isEmpty ? nil : key
    }

    /// The result of an activation or a release; at the Mac limit, 「기기 관리」 opens the customer portal.
    public static func show(_ outcome: LicenseOutcome, portal: URL?) {
        let alert = NSAlert()
        alert.messageText = outcome.ok ? "zonepad 라이선스" : "라이선스 처리 실패"
        alert.informativeText = outcome.message
        alert.alertStyle = outcome.ok ? .informational : .warning
        let offerPortal = outcome.limitReached && portal != nil
        if offerPortal { alert.addButton(withTitle: "기기 관리") }
        let close = alert.addButton(withTitle: offerPortal ? "닫기" : "확인")
        if offerPortal { close.keyEquivalent = "\u{1b}" }
        NSApp.activate()
        let answer = alert.runModal()
        if offerPortal, answer == .alertFirstButtonReturn, let portal { NSWorkspace.shared.open(portal) }
    }

    /// §18.8: a zonepad chord pressed after the trial; true = the user chose 「라이선스…」.
    public static func trialEnded() -> Bool {
        let alert = NSAlert()
        alert.messageText = "zonepad 체험 종료"
        alert.informativeText = "7일 체험이 끝나 단축키가 꺼짐 — 라이선스 키를 넣으면 바로 다시 동작"
        alert.addButton(withTitle: "라이선스…")
        alert.addButton(withTitle: "닫기").keyEquivalent = "\u{1b}"
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn
    }
}
