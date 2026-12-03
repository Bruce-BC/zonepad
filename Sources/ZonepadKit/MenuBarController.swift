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

    /// The app's license items: nil when there is no license service (the free build, §26.2 ZP-66) or no license
    /// is required, so the menu shows no 「라이선스…」 · 「이 Mac 해제」 · 「기기 관리…」 and no status line.
    public static func app(service: LicenseService?, onEnterKey: @escaping () -> Void, onDeactivate: @escaping () -> Void,
                           portal: URL?) -> LicenseMenu? {
        guard LicenseState.isRequired, let service else { return nil }
        return LicenseMenu(statusLine: { service.menuLine }, hasLicense: { service.license != nil },
                           onEnterKey: onEnterKey, onDeactivate: onDeactivate,
                           onManageDevices: portal.map { url in { NSWorkspace.shared.open(url) } })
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
    /// §26.1 ZP-67 「후원…」: the donation page; nil = item hidden. Opened with `onOpenURL` (the default browser).
    public var donationURL: URL?
    public var onOpenURL: (URL) -> Void = { NSWorkspace.shared.open($0) }
    /// §21.4 ZP-73 「버그 보고…」: builds the report zip and shows it (+ the bug form or the guideline); nil = hidden.
    public var onBugReport: (() -> Void)?

    public static let splitEditorMenuTitle = "분할 편집…"
    public static let monitorOrderMenuTitle = "모니터 순서…"

    public static let licenseMenuTitle = "라이선스…"
    public static let deactivateMenuTitle = "이 Mac 해제"
    public static let manageDevicesMenuTitle = "기기 관리…"
    /// §26.1 ZP-67 / ZP-68: the only in-app donation mention — no popup, no launch-count reminder.
    public static let supportMenuTitle = "후원…"
    /// §21.4 / §21.5: same as `zonepad report` (+ the bug form when `[report] issues_repo` is set).
    public static let bugReportMenuTitle = "버그 보고…"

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
        for i in Self.items(status: status, license: license, pinsOn: pinsEnabled(), loginOn: LoginItem.isEnabled,
                            editSplit: onEditSplit != nil, monitorOrder: onMonitorOrder != nil,
                            donationURL: donationURL, bugReport: onBugReport != nil, target: self) {
            menu.addItem(i)
        }
    }

    /// The menu's items, built without a status item (tests read the titles). `target` nil = items act on nothing.
    static func items(status: AppStatus?, license: LicenseMenu?, pinsOn: Bool, loginOn: Bool, editSplit: Bool,
                      monitorOrder: Bool, donationURL: URL?, bugReport: Bool = false,
                      target: MenuBarController?) -> [NSMenuItem] {
        var items: [NSMenuItem] = []
        func action(_ title: String, _ selector: Selector) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: selector, keyEquivalent: "")
            i.target = target
            return i
        }
        func info(_ line: String) {
            let i = NSMenuItem(title: line, action: nil, keyEquivalent: "")
            i.isEnabled = false
            items.append(i)
        }
        for line in status?.lines ?? [] { info(line) }
        if let line = license?.statusLine() { info(line) }
        if status?.trusted == false {
            items.append(action("Open Accessibility Settings…", #selector(MenuBarController.openAccessibility)))
        }
        items.append(.separator())
        items.append(action("Reload Config", #selector(MenuBarController.reload)))
        items.append(action("Open Config", #selector(MenuBarController.openConfig)))
        let login = action("Start at Login", #selector(MenuBarController.toggleLogin))
        login.state = loginOn ? .on : .off
        items.append(login)
        let pins = action(Self.pinMenuTitle, #selector(MenuBarController.togglePinsItem))
        pins.state = pinsOn ? .on : .off
        items.append(pins)
        if editSplit { items.append(action(Self.splitEditorMenuTitle, #selector(MenuBarController.editSplit))) }
        if monitorOrder { items.append(action(Self.monitorOrderMenuTitle, #selector(MenuBarController.monitorOrder))) }
        if let license {
            items.append(.separator())
            items.append(action(Self.licenseMenuTitle, #selector(MenuBarController.enterLicenseKey)))
            let free = action(Self.deactivateMenuTitle, #selector(MenuBarController.deactivateLicense))
            free.isEnabled = license.hasLicense()
            items.append(free)
            let manage = action(Self.manageDevicesMenuTitle, #selector(MenuBarController.manageDevices))
            manage.isEnabled = license.onManageDevices != nil
            items.append(manage)
        }
        items.append(.separator())
        if bugReport { items.append(action(Self.bugReportMenuTitle, #selector(MenuBarController.bugReportItem))) }
        if donationURL != nil { items.append(action(Self.supportMenuTitle, #selector(MenuBarController.openSupport))) }
        items.append(action("Quit zonepad", #selector(MenuBarController.quit)))
        return items
    }

    @objc private func reload() { onReload() }
    @objc private func openConfig() { onOpenConfig() }
    @objc private func quit() { onQuit() }
    @objc private func togglePinsItem() { onTogglePins() }
    @objc private func editSplit() { onEditSplit?() }
    @objc private func monitorOrder() { onMonitorOrder?() }
    @objc private func enterLicenseKey() { license?.onEnterKey() }
    @objc private func deactivateLicense() { license?.onDeactivate() }
    @objc private func manageDevices() { license?.onManageDevices?() }
    @objc private func bugReportItem() { onBugReport?() }
    @objc private func openSupport() { if let url = donationURL { onOpenURL(url) } }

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

// MARK: - diagnostics (§21.3 · §21.4)

public enum DiagnosticDialogs {
    /// §21.3 ZP-72: shown once after a launch that found the previous run ended abnormally; true = 「보고서 만들기」.
    /// Ignoring it is final: the next abnormal exit asks again.
    public static func abnormalExit(_ previous: PreviousRun) -> Bool {
        let alert = NSAlert()
        alert.messageText = "지난번 zonepad 가 비정상 종료됐습니다 (\(ErrorCode.ze901.rawValue))"
        alert.informativeText = previous.doctorLine + "\n보고서 (zip) 는 이 Mac 에만 만들어지고 자동으로 보내지지 않음"
        alert.addButton(withTitle: "보고서 만들기")
        alert.addButton(withTitle: "닫기").keyEquivalent = "\u{1b}"
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// A report that could not be made (disk, permission).
    public static func reportFailed(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "보고서를 만들지 못했습니다"
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: "확인")
        NSApp.activate()
        alert.runModal()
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
