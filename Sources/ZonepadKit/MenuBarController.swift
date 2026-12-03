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

    /// `language` nil = the language in effect; the CLI and doctor pass `.en` (§24.5).
    public static func configErrorText(_ e: ConfigError, in language: Language? = nil) -> String {
        e.line.map { L10n.t("status.configErrorLine", $0, in: language) } ?? L10n.t("status.configError", in: language)
    }

    public var lines: [String] {
        var l: [String] = []
        if !trusted { l.append(L10n.t("status.noPermission")) }
        if secureInput { l.append(L10n.t("status.secureInput")) }
        if let e = configError { l.append(Self.configErrorText(e)) }
        return l.isEmpty ? [L10n.t("status.running")] : l
    }
}

/// §23.5 ZP-84: the menu bar icon — an error state first (its own symbol, as before), else the base symbol with a
/// small badge for the window mode: none (normal) · magnet · lock (locked). §23.6 ZP-99: one mode for every monitor,
/// so no mixed state.
public struct MenuBarIcon: Hashable {
    public enum Badge: String, Hashable, CaseIterable { case magnet, lock }
    public static let baseSymbol = "rectangle.split.2x2"
    /// §23.5 충돌 정리: Secure Input no longer uses `lock` (that is the locked mode's badge).
    public static let secureInputSymbols = ["keyboard.badge.exclamationmark", "exclamationmark.shield"]

    /// Preferred SF Symbol names, first available wins.
    public var symbols: [String]
    public var badge: Badge?
    /// VoiceOver (`accessibilityDescription`), e.g. `zonepad — Magnet mode`.
    public var description: String
    public var symbol: String { symbols[0] }

    public static func `for`(status: AppStatus?, mode: WindowMode) -> MenuBarIcon {
        switch status?.kind ?? .normal {
        case .noPermission:
            return MenuBarIcon(symbols: ["exclamationmark.triangle"], badge: nil, description: L10n.t("icon.noPermission"))
        case .secureInput:
            return MenuBarIcon(symbols: secureInputSymbols, badge: nil, description: L10n.t("icon.secureInput"))
        case .configError:
            return MenuBarIcon(symbols: ["exclamationmark.circle"], badge: nil, description: L10n.t("icon.configError"))
        case .normal:
            break
        }
        switch mode {
        case .normal: return MenuBarIcon(symbols: [baseSymbol], badge: nil, description: L10n.t("icon.mode", mode.title))
        case .magnet: return MenuBarIcon(symbols: [baseSymbol], badge: .magnet, description: L10n.t("icon.mode", mode.title))
        case .locked: return MenuBarIcon(symbols: [baseSymbol], badge: .lock, description: L10n.t("icon.mode", mode.title))
        }
    }

    /// The menu's first line: `Mode: Magnet`.
    public static func modeLine(_ mode: WindowMode, in language: Language? = nil) -> String {
        L10n.t("menu.modeLine", mode.title(in: language), in: language)
    }

    /// The 18 pt template image: the symbol, and the badge in the bottom-right corner over a knocked-out disc so it
    /// reads on light and dark menu bars alike.
    public func image() -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
        guard let base = symbols.lazy.compactMap({ NSImage(systemSymbolName: $0, accessibilityDescription: description) }).first?
            .withSymbolConfiguration(config) else { return nil }
        guard let badge else { base.isTemplate = true; return base }
        let side = 18.0
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            let b = base.size
            base.draw(in: NSRect(x: (rect.width - b.width) / 2 - 1, y: (rect.height - b.height) / 2 + 1, width: b.width, height: b.height))
            let d = 9.0
            let disc = NSRect(x: rect.maxX - d, y: rect.minY, width: d, height: d)
            NSGraphicsContext.current?.compositingOperation = .clear
            NSBezierPath(ovalIn: disc.insetBy(dx: -1.5, dy: -1.5)).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            NSColor.black.set()
            Self.drawBadge(badge, in: disc)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = description
        return image
    }

    private static func drawBadge(_ badge: Badge, in r: NSRect) {
        switch badge {
        case .lock:
            if let lock = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 8, weight: .bold)) {
                let s = lock.size
                lock.draw(in: NSRect(x: r.midX - s.width / 2, y: r.midY - s.height / 2, width: s.width, height: s.height))
            }
        case .magnet:
            // a horseshoe magnet (SF Symbols has none): a thick U, open at the top, with the pole tips cut off
            let w = r.width, lw = w * 0.3
            let u = NSBezierPath()
            u.lineWidth = lw
            u.lineCapStyle = .butt
            let left = r.minX + lw / 2 + 0.5, right = r.maxX - lw / 2 - 0.5, top = r.maxY - 0.5
            let radius = (right - left) / 2, cy = r.minY + radius + lw / 2
            u.move(to: NSPoint(x: left, y: top))
            u.line(to: NSPoint(x: left, y: cy))
            u.appendArc(withCenter: NSPoint(x: r.midX, y: cy), radius: radius, startAngle: 180, endAngle: 360)
            u.line(to: NSPoint(x: right, y: top))
            u.stroke()
            NSGraphicsContext.current?.compositingOperation = .clear
            NSBezierPath(rect: NSRect(x: r.minX, y: top - w * 0.22, width: w, height: 0.9)).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
        }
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
    /// §24.1 ZP-85 「설정…」 (`cmd+,`): the settings window; nil = item not shown.
    public var onOpenSettings: (() -> Void)?
    /// §16.17 「분할 편집…」 / §16.18 「모니터 순서…」: open the editors (keyboard from there on); nil = items not shown.
    public var onEditSplit: (() -> Void)?
    public var onMonitorOrder: (() -> Void)?
    /// §26.1 ZP-67 「후원…」: the donation page; nil = item hidden. Opened with `onOpenURL` (the default browser).
    public var donationURL: URL?
    /// §26.6 「Buy Me a Coffee…」 (Ko-fi); nil = hidden.
    public var koFiURL: URL?
    /// §26.6 「About zonepad」: version, build and the two links (the settings window's Support tab); nil = hidden.
    public var onAbout: (() -> Void)?
    public var onOpenURL: (URL) -> Void = { NSWorkspace.shared.open($0) }
    /// §21.4 ZP-73 「버그 보고…」: builds the report zip and shows it (+ the bug form or the guideline); nil = hidden.
    public var onBugReport: (() -> Void)?
    /// §21.3: the ZE901 notice is not answered yet → 「지난번 비정상 종료 — 보고서 만들기…」 heads the menu.
    public var abnormalExitPending: () -> Bool = { false }
    public var onAbnormalExitReport: (() -> Void)?
    /// §23 「창 모드」: the mode now (§23.6: every monitor's); the choice.
    public var windowMode: () -> WindowMode = { .normal }
    public var onSetMode: ((WindowMode) -> Void)?
    /// §23.3 「이 창 고정 풀기」 (the focused window); nil = hidden.
    public var onUnlockWindow: (() -> Void)?
    private var shownMode: WindowMode = .normal

    // §24.5 ZP-89: computed — the menu is rebuilt each time it opens, so a language change shows at once
    public static var settingsMenuTitle: String { L10n.t("menu.settings") }
    public static var splitEditorMenuTitle: String { L10n.t("menu.splitEditor") }
    public static var monitorOrderMenuTitle: String { L10n.t("menu.monitorOrder") }

    public static var licenseMenuTitle: String { L10n.t("menu.license") }
    public static var deactivateMenuTitle: String { L10n.t("menu.deactivate") }
    public static var manageDevicesMenuTitle: String { L10n.t("menu.manageDevices") }
    /// §26.1 ZP-67 / ZP-68: the only in-app donation mention — no popup, no launch-count reminder.
    public static var supportMenuTitle: String { L10n.t("menu.support") }
    public static var koFiMenuTitle: String { L10n.t("menu.koFi") }
    public static var aboutMenuTitle: String { L10n.t("menu.about") }
    /// §21.4 / §21.5: same as `zonepad report` (+ the bug form when `[report] issues_repo` is set).
    public static var bugReportMenuTitle: String { L10n.t("menu.bugReport") }
    public static var abnormalExitMenuTitle: String { L10n.t("menu.abnormalExit") }
    /// §23.1 / §23.3.
    public static var windowModeMenuTitle: String { L10n.t("menu.windowMode") }
    public static var unlockMenuTitle: String { L10n.t("menu.unlock") }

    /// Menu item for placed-zone pins (§16.6); checked = `PinStore.isEnabled`.
    public static var pinMenuTitle: String { L10n.t("menu.pin") }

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
        refreshIcon()
    }

    /// §23.5: the modes changed (menu, CLI, `mode_cycle`, config, monitors) — the icon follows at once, no animation.
    public func modesChanged() {
        let mode = windowMode()
        guard mode != shownMode else { return }
        shownMode = mode
        refreshIcon()
    }

    /// §24.5 ZP-89: the language changed — the icon's description and tooltip follow at once.
    public func languageChanged() { refreshIcon() }

    private func refreshIcon() {
        let icon = MenuBarIcon.for(status: status, mode: shownMode)
        item.button?.image = icon.image()
        item.button?.setAccessibilityLabel(icon.description)
        var tip = status?.lines ?? []
        if status?.kind == .normal || status == nil { tip.append(MenuBarIcon.modeLine(shownMode)) }
        item.button?.toolTip = tip.joined(separator: "\n")
    }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for i in Self.items(status: status, license: license, pinsOn: pinsEnabled(), loginOn: LoginItem.isEnabled,
                            editSplit: onEditSplit != nil, monitorOrder: onMonitorOrder != nil,
                            donationURL: donationURL, koFiURL: koFiURL, bugReport: onBugReport != nil,
                            abnormalExitPending: abnormalExitPending() && onAbnormalExitReport != nil,
                            mode: onSetMode != nil ? windowMode() : nil, unlock: onUnlockWindow != nil,
                            settings: onOpenSettings != nil, about: onAbout != nil, target: self) {
            menu.addItem(i)
        }
    }

    /// §23 「창 모드」 submenu: three items (normal · magnet · locked), the mode now checked — §23.6 ZP-99: every
    /// monitor, no per-monitor items.
    static func modeMenu(_ mode: WindowMode, target: MenuBarController?) -> NSMenuItem {
        let top = NSMenuItem(title: windowModeMenuTitle, action: nil, keyEquivalent: "")
        let sub = NSMenu(title: windowModeMenuTitle)
        for m in WindowMode.allCases {
            let i = NSMenuItem(title: m.title, action: #selector(MenuBarController.modeItem(_:)), keyEquivalent: "")
            i.target = target
            i.representedObject = ModeChoice(mode: m)
            i.state = mode == m ? .on : .off
            sub.addItem(i)
        }
        top.submenu = sub
        return top
    }

    /// The menu's items, built without a status item (tests read the titles). `target` nil = items act on nothing.
    static func items(status: AppStatus?, license: LicenseMenu?, pinsOn: Bool, loginOn: Bool, editSplit: Bool,
                      monitorOrder: Bool, donationURL: URL?, koFiURL: URL? = nil, bugReport: Bool = false,
                      abnormalExitPending: Bool = false, mode: WindowMode? = nil, unlock: Bool = false,
                      settings: Bool = false, about: Bool = false, target: MenuBarController?) -> [NSMenuItem] {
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
        if abnormalExitPending {
            items.append(action(Self.abnormalExitMenuTitle, #selector(MenuBarController.abnormalExitItem)))
            items.append(.separator())
        }
        if let mode, status?.kind ?? .normal == .normal { info(MenuBarIcon.modeLine(mode)) }  // §23.5 첫 줄
        for line in status?.lines ?? [] { info(line) }
        if let line = license?.statusLine() { info(line) }
        if status?.trusted == false {
            items.append(action(L10n.t("menu.openAccessibility"), #selector(MenuBarController.openAccessibility)))
        }
        items.append(.separator())
        if settings {  // §24.1: the main way to change options; the file items stay for advanced users
            let s = action(Self.settingsMenuTitle, #selector(MenuBarController.openSettingsItem))
            s.keyEquivalent = ","
            s.keyEquivalentModifierMask = .command
            items.append(s)
        }
        items.append(action(L10n.t("menu.reloadConfig"), #selector(MenuBarController.reload)))
        items.append(action(L10n.t("menu.openConfig"), #selector(MenuBarController.openConfig)))
        let login = action(L10n.t("menu.startAtLogin"), #selector(MenuBarController.toggleLogin))
        login.state = loginOn ? .on : .off
        items.append(login)
        let pins = action(Self.pinMenuTitle, #selector(MenuBarController.togglePinsItem))
        pins.state = pinsOn ? .on : .off
        items.append(pins)
        if let mode { items.append(modeMenu(mode, target: target)) }  // §23.1
        if unlock { items.append(action(Self.unlockMenuTitle, #selector(MenuBarController.unlockItem))) }  // §23.3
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
        if about { items.append(action(Self.aboutMenuTitle, #selector(MenuBarController.aboutItem))) }
        if bugReport { items.append(action(Self.bugReportMenuTitle, #selector(MenuBarController.bugReportItem))) }
        // §26.6: the donation entries sit right above Quit, each only while its support.json value is set
        if donationURL != nil { items.append(action(Self.supportMenuTitle, #selector(MenuBarController.openSupport))) }
        if koFiURL != nil { items.append(action(Self.koFiMenuTitle, #selector(MenuBarController.openKoFi))) }
        items.append(action(L10n.t("menu.quit"), #selector(MenuBarController.quit)))
        return items
    }

    @objc private func reload() { onReload() }
    @objc private func openSettingsItem() { onOpenSettings?() }
    @objc private func openConfig() { onOpenConfig() }
    @objc private func quit() { onQuit() }
    @objc private func togglePinsItem() { onTogglePins() }
    @objc private func editSplit() { onEditSplit?() }
    @objc private func monitorOrder() { onMonitorOrder?() }
    @objc private func enterLicenseKey() { license?.onEnterKey() }
    @objc private func deactivateLicense() { license?.onDeactivate() }
    @objc private func manageDevices() { license?.onManageDevices?() }
    @objc private func bugReportItem() { onBugReport?() }
    @objc private func abnormalExitItem() { onAbnormalExitReport?() }
    @objc private func openSupport() { if let url = donationURL { onOpenURL(url) } }
    @objc private func openKoFi() { if let url = koFiURL { onOpenURL(url) } }
    @objc private func aboutItem() { onAbout?() }
    @objc private func unlockItem() { onUnlockWindow?() }
    @objc fileprivate func modeItem(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? ModeChoice else { return }
        onSetMode?(choice.mode)
    }

    @objc private func toggleLogin() {
        if let message = LoginItem.setEnabled(!LoginItem.isEnabled) {
            let alert = NSAlert()
            alert.messageText = L10n.t("alert.loginFailed")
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

/// One 「창 모드」 choice (`representedObject` of its item).
final class ModeChoice: NSObject {
    let mode: WindowMode
    init(mode: WindowMode) { self.mode = mode }
}

// MARK: - diagnostics (§21.3 · §21.4)

public enum DiagnosticDialogs {
    /// A report that could not be made (disk, permission) — shown without blocking main (`NoticePresenting`).
    public static func reportFailed(_ message: String) -> Notice {
        Notice(title: L10n.t("notice.reportFailed"), message: message, primary: L10n.t("common.ok"), secondary: L10n.t("common.close"))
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
        alert.messageText = L10n.t("license.askKey.title")
        alert.informativeText = [statusLine, L10n.t("license.askKey.help")].compactMap { $0 }.joined(separator: "\n")
        alert.addButton(withTitle: L10n.t("license.activate"))
        alert.addButton(withTitle: L10n.t("common.cancel")).keyEquivalent = "\u{1b}"  // esc (NSAlert maps it only for "Cancel")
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

    /// The result of an activation or a release (it arrives later, from the provider): shown through
    /// `NoticePresenting`, never a modal (Task 9 fix round 2). At the Mac limit with a portal, the primary choice
    /// 「기기 관리」 opens `portal`; otherwise `portal` is nil and both choices just close it.
    public static func notice(_ outcome: LicenseOutcome, portal: URL?) -> (notice: Notice, portal: URL?) {
        let offerPortal = outcome.limitReached && portal != nil
        let n = Notice(title: L10n.t(outcome.ok ? "license.notice.ok" : "license.notice.failed"), message: outcome.display,
                       primary: offerPortal ? L10n.t("license.manageDevices") : L10n.t("common.ok"), secondary: L10n.t("common.close"))
        return (n, offerPortal ? portal : nil)
    }

    /// §18.8: a zonepad chord pressed after the trial (licensed variant only); primary = 「라이선스…」. Shown through
    /// `NoticePresenting` — it appears on a key press, not a menu choice, so it must not block main (Task 9 fix 1).
    public static var trialEnded: Notice {
        Notice(title: L10n.t("license.trialEnded.title"), message: L10n.t("license.trialEnded.message"),
               primary: L10n.t("menu.license"), secondary: L10n.t("common.close"))
    }
}
