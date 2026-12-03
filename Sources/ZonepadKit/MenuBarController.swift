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

/// §23.5 ZP-84: the menu bar icon — an error state first (its own symbol, as before), else the base symbol with a
/// small badge for the window mode: none (normal) · magnet · lock (locked) · two dots (monitors differ).
public struct MenuBarIcon: Equatable {
    public enum Badge: String, Equatable { case magnet, lock, mixed }
    public static let baseSymbol = "rectangle.split.2x2"
    /// §23.5 충돌 정리: Secure Input no longer uses `lock` (that is the locked mode's badge).
    public static let secureInputSymbols = ["keyboard.badge.exclamationmark", "exclamationmark.shield"]

    /// Preferred SF Symbol names, first available wins.
    public var symbols: [String]
    public var badge: Badge?
    /// VoiceOver (`accessibilityDescription`), e.g. `zonepad — Magnet mode`.
    public var description: String
    public var symbol: String { symbols[0] }

    public static func `for`(status: AppStatus?, modes: [WindowMode]) -> MenuBarIcon {
        switch status?.kind ?? .normal {
        case .noPermission:
            return MenuBarIcon(symbols: ["exclamationmark.triangle"], badge: nil, description: "zonepad — No Accessibility permission")
        case .secureInput:
            return MenuBarIcon(symbols: secureInputSymbols, badge: nil, description: "zonepad — Secure Input on, keys blocked")
        case .configError:
            return MenuBarIcon(symbols: ["exclamationmark.circle"], badge: nil, description: "zonepad — config error")
        case .normal:
            break
        }
        let distinct = Set(modes)
        guard distinct.count <= 1 else {
            return MenuBarIcon(symbols: [baseSymbol], badge: .mixed, description: "zonepad — Mixed modes")
        }
        switch modes.first ?? .normal {
        case .normal: return MenuBarIcon(symbols: [baseSymbol], badge: nil, description: "zonepad — Normal mode")
        case .magnet: return MenuBarIcon(symbols: [baseSymbol], badge: .magnet, description: "zonepad — Magnet mode")
        case .locked: return MenuBarIcon(symbols: [baseSymbol], badge: .lock, description: "zonepad — Locked mode")
        }
    }

    /// The menu's first line: `Mode: Magnet`, or `Mode: Mixed (1: Magnet · 2: Normal)`.
    public static func modeLine(_ modes: [WindowMode]) -> String {
        guard Set(modes).count > 1 else { return "Mode: \((modes.first ?? .normal).title)" }
        return "Mode: Mixed (" + modes.enumerated().map { "\($0.offset + 1): \($0.element.title)" }.joined(separator: " · ") + ")"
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
        case .mixed:
            let d = r.width * 0.36
            for cx in [r.minX + d / 2 + 0.3, r.maxX - d / 2 - 0.3] {
                NSBezierPath(ovalIn: NSRect(x: cx - d / 2, y: r.midY - d / 2, width: d, height: d)).fill()
            }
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
    public var onOpenURL: (URL) -> Void = { NSWorkspace.shared.open($0) }
    /// §21.4 ZP-73 「버그 보고…」: builds the report zip and shows it (+ the bug form or the guideline); nil = hidden.
    public var onBugReport: (() -> Void)?
    /// §21.3: the ZE901 notice is not answered yet → 「지난번 비정상 종료 — 보고서 만들기…」 heads the menu.
    public var abnormalExitPending: () -> Bool = { false }
    public var onAbnormalExitReport: (() -> Void)?
    /// §23 「창 모드」: the mode of each monitor now (zonepad's order); the choice (`monitor` nil = every monitor).
    public var windowModes: () -> [WindowMode] = { [] }
    public var onSetMode: ((WindowMode, Int?) -> Void)?
    /// §23.3 「이 창 고정 풀기」 (the focused window); nil = hidden.
    public var onUnlockWindow: (() -> Void)?
    private var shownModes: [WindowMode] = []

    public static let settingsMenuTitle = "설정…"
    public static let splitEditorMenuTitle = "분할 편집…"
    public static let monitorOrderMenuTitle = "모니터 순서…"

    public static let licenseMenuTitle = "라이선스…"
    public static let deactivateMenuTitle = "이 Mac 해제"
    public static let manageDevicesMenuTitle = "기기 관리…"
    /// §26.1 ZP-67 / ZP-68: the only in-app donation mention — no popup, no launch-count reminder.
    public static let supportMenuTitle = "후원…"
    /// §21.4 / §21.5: same as `zonepad report` (+ the bug form when `[report] issues_repo` is set).
    public static let bugReportMenuTitle = "버그 보고…"
    public static let abnormalExitMenuTitle = "지난번 비정상 종료 — 보고서 만들기…"
    /// §23.1 / §23.3 (user-facing strings in one place; Task 11b moves them to the string table).
    public static let windowModeMenuTitle = "창 모드"
    public static let allMonitorsMenuTitle = "모든 모니터"
    public static func monitorMenuTitle(_ n: Int) -> String { "모니터 \(n)" }
    public static let unlockMenuTitle = "이 창 고정 풀기"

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
        refreshIcon()
    }

    /// §23.5: the modes changed (menu, CLI, `mode_cycle`, config, monitors) — the icon follows at once, no animation.
    public func modesChanged() {
        let modes = windowModes()
        guard modes != shownModes else { return }
        shownModes = modes
        refreshIcon()
    }

    private func refreshIcon() {
        let icon = MenuBarIcon.for(status: status, modes: shownModes)
        item.button?.image = icon.image()
        item.button?.setAccessibilityLabel(icon.description)
        var tip = status?.lines ?? []
        if status?.kind == .normal || status == nil { tip.append(MenuBarIcon.modeLine(shownModes)) }
        item.button?.toolTip = tip.joined(separator: "\n")
    }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for i in Self.items(status: status, license: license, pinsOn: pinsEnabled(), loginOn: LoginItem.isEnabled,
                            editSplit: onEditSplit != nil, monitorOrder: onMonitorOrder != nil,
                            donationURL: donationURL, bugReport: onBugReport != nil,
                            abnormalExitPending: abnormalExitPending() && onAbnormalExitReport != nil,
                            modes: onSetMode != nil ? windowModes() : nil, unlock: onUnlockWindow != nil,
                            settings: onOpenSettings != nil, target: self) {
            menu.addItem(i)
        }
    }

    /// §23 「창 모드」 submenu: every monitor at once, then each monitor (with two or more); checked = the mode now.
    static func modeMenu(_ modes: [WindowMode], target: MenuBarController?) -> NSMenuItem {
        let top = NSMenuItem(title: windowModeMenuTitle, action: nil, keyEquivalent: "")
        let sub = NSMenu(title: windowModeMenuTitle)
        func add(_ menu: NSMenu, monitor: Int?, current: WindowMode?) {
            for m in WindowMode.allCases {
                let i = NSMenuItem(title: m.title, action: #selector(MenuBarController.modeItem(_:)), keyEquivalent: "")
                i.target = target
                i.representedObject = ModeChoice(mode: m, monitor: monitor)
                i.state = current == m ? .on : .off
                menu.addItem(i)
            }
        }
        let header = NSMenuItem(title: allMonitorsMenuTitle, action: nil, keyEquivalent: "")
        header.isEnabled = false
        sub.addItem(header)
        add(sub, monitor: nil, current: Set(modes).count == 1 ? modes.first : nil)
        if modes.count > 1 {
            for (i, m) in modes.enumerated() {
                sub.addItem(.separator())
                let h = NSMenuItem(title: monitorMenuTitle(i + 1), action: nil, keyEquivalent: "")
                h.isEnabled = false
                sub.addItem(h)
                add(sub, monitor: i + 1, current: m)
            }
        }
        top.submenu = sub
        return top
    }

    /// The menu's items, built without a status item (tests read the titles). `target` nil = items act on nothing.
    static func items(status: AppStatus?, license: LicenseMenu?, pinsOn: Bool, loginOn: Bool, editSplit: Bool,
                      monitorOrder: Bool, donationURL: URL?, bugReport: Bool = false,
                      abnormalExitPending: Bool = false, modes: [WindowMode]? = nil, unlock: Bool = false,
                      settings: Bool = false, target: MenuBarController?) -> [NSMenuItem] {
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
        if let modes, status?.kind ?? .normal == .normal { info(MenuBarIcon.modeLine(modes)) }  // §23.5 첫 줄
        for line in status?.lines ?? [] { info(line) }
        if let line = license?.statusLine() { info(line) }
        if status?.trusted == false {
            items.append(action("Open Accessibility Settings…", #selector(MenuBarController.openAccessibility)))
        }
        items.append(.separator())
        if settings {  // §24.1: the main way to change options; the file items stay for advanced users
            let s = action(Self.settingsMenuTitle, #selector(MenuBarController.openSettingsItem))
            s.keyEquivalent = ","
            s.keyEquivalentModifierMask = .command
            items.append(s)
        }
        items.append(action("Reload Config", #selector(MenuBarController.reload)))
        items.append(action("Open Config", #selector(MenuBarController.openConfig)))
        let login = action("Start at Login", #selector(MenuBarController.toggleLogin))
        login.state = loginOn ? .on : .off
        items.append(login)
        let pins = action(Self.pinMenuTitle, #selector(MenuBarController.togglePinsItem))
        pins.state = pinsOn ? .on : .off
        items.append(pins)
        if let modes { items.append(modeMenu(modes, target: target)) }  // §23.1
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
        if bugReport { items.append(action(Self.bugReportMenuTitle, #selector(MenuBarController.bugReportItem))) }
        if donationURL != nil { items.append(action(Self.supportMenuTitle, #selector(MenuBarController.openSupport))) }
        items.append(action("Quit zonepad", #selector(MenuBarController.quit)))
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
    @objc private func unlockItem() { onUnlockWindow?() }
    @objc fileprivate func modeItem(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? ModeChoice else { return }
        onSetMode?(choice.mode, choice.monitor)
    }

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

/// One 「창 모드」 choice (`representedObject` of its item).
final class ModeChoice: NSObject {
    let mode: WindowMode
    let monitor: Int?
    init(mode: WindowMode, monitor: Int?) { self.mode = mode; self.monitor = monitor }
}

// MARK: - diagnostics (§21.3 · §21.4)

public enum DiagnosticDialogs {
    /// A report that could not be made (disk, permission) — shown without blocking main (`NoticePresenting`).
    public static func reportFailed(_ message: String) -> Notice {
        Notice(title: "보고서를 만들지 못했습니다", message: message, primary: "확인", secondary: "닫기")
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

    /// The result of an activation or a release (it arrives later, from the provider): shown through
    /// `NoticePresenting`, never a modal (Task 9 fix round 2). At the Mac limit with a portal, the primary choice
    /// 「기기 관리」 opens `portal`; otherwise `portal` is nil and both choices just close it.
    public static func notice(_ outcome: LicenseOutcome, portal: URL?) -> (notice: Notice, portal: URL?) {
        let offerPortal = outcome.limitReached && portal != nil
        let n = Notice(title: outcome.ok ? "zonepad 라이선스" : "라이선스 처리 실패", message: outcome.message,
                       primary: offerPortal ? "기기 관리" : "확인", secondary: "닫기")
        return (n, offerPortal ? portal : nil)
    }

    /// §18.8: a zonepad chord pressed after the trial (licensed variant only); primary = 「라이선스…」. Shown through
    /// `NoticePresenting` — it appears on a key press, not a menu choice, so it must not block main (Task 9 fix 1).
    public static let trialEnded = Notice(title: "zonepad 체험 종료",
                                          message: "7일 체험이 끝나 단축키가 꺼짐 — 라이선스 키를 넣으면 바로 다시 동작",
                                          primary: "라이선스…", secondary: "닫기")
}
