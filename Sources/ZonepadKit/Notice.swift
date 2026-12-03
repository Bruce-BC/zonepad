import AppKit
import ZonepadCore

/// A two-choice notice the app shows without the user asking for it (spec §21.3 ZE901 notice, §18.8 trial notice).
public struct Notice: Equatable {
    public var title: String
    public var message: String
    /// `onChoice(true)`.
    public var primary: String
    /// `onChoice(false)`; closing the panel counts as this one.
    public var secondary: String
    public init(title: String, message: String, primary: String, secondary: String) {
        self.title = title; self.message = message; self.primary = primary; self.secondary = secondary
    }
}

/// One notice on screen, as `show` returned it.
public struct NoticeID: Hashable, Sendable {
    let raw: Int
}

/// Shows a notice and returns at once; the choice arrives later on main. Never a modal run loop: while a notice is
/// on screen, the CLI socket, `zonepad doctor`, the event tap and key sessions keep working (DIRECTIVES §2 — the
/// app never waits on a click). Task 9 fix round 1: the ZE901 `NSAlert.runModal` blocked main until clicked.
public protocol NoticePresenting: AnyObject {
    @discardableResult func show(_ notice: Notice, onChoice: @escaping (Bool) -> Void) -> NoticeID
    /// Takes that notice off screen (its pending choice arrives as `false`); nothing if it was answered already.
    func dismiss(_ id: NoticeID)
    /// Changes the title, text and button titles of a notice still on screen (its key hint after a reload, a new
    /// language — Task 11b review M3); nothing if answered.
    func update(_ id: NoticeID, _ notice: Notice)
}

/// The app's presenter: a floating, non-activating panel that never takes the keyboard (spec §27.2, Task 9 fix
/// round 3 / review M7: a Return typed into another app must not answer it). Answered with the mouse, from the menu,
/// or from a key session (`[keys] notice` on the monitor numbers → return / esc, `AbnormalExitNotice.answer`).
public final class PanelNoticePresenter: NoticePresenting {
    /// Panels on screen (kept alive until answered).
    private(set) var open: [NoticeID: NSPanel] = [:]
    private var nextID = 0
    /// Tests leave the panels off screen.
    var ordersFront = true

    public init() {}

    @discardableResult
    public func show(_ notice: Notice, onChoice: @escaping (Bool) -> Void) -> NoticeID {
        nextID += 1
        let id = NoticeID(raw: nextID)
        var panelRef: NSPanel?
        let panel = Self.makePanel(notice) { [weak self] choice in
            guard let p = panelRef else { return }
            panelRef = nil  // answered once; closing after the answer reports nothing more
            p.orderOut(nil)
            self?.open[id] = nil
            // review M2: this runs inside the panel's own button action / windowWillClose — the panel and its button
            // target live one more main-queue turn instead of being released under their own call
            DispatchQueue.main.async { withExtendedLifetime(p) {} }
            onChoice(choice)
        }
        panelRef = panel
        open[id] = panel
        if ordersFront {
            panel.center()
            panel.orderFrontRegardless()  // shown, never made key (no makeKey; see NoticePanel)
        }
        return id
    }

    public func update(_ id: NoticeID, _ notice: Notice) {
        guard let content = open[id]?.contentView else { return }
        func label(_ v: NSView, _ name: String) -> NSTextField? {
            if let t = v as? NSTextField, t.identifier?.rawValue == name { return t }
            return v.subviews.lazy.compactMap { label($0, name) }.first
        }
        func button(_ v: NSView, _ name: String) -> NSButton? {
            if let b = v as? NSButton, b.identifier?.rawValue == name { return b }
            return v.subviews.lazy.compactMap { button($0, name) }.first
        }
        label(content, Self.titleID)?.stringValue = notice.title
        label(content, Self.messageID)?.stringValue = notice.message
        button(content, Self.primaryID)?.title = notice.primary
        button(content, Self.secondaryID)?.title = notice.secondary
    }

    static let titleID = "notice.title", messageID = "notice.message"
    static let primaryID = "notice.primary", secondaryID = "notice.secondary"

    public func dismiss(_ id: NoticeID) {
        open[id]?.close()  // windowWillClose → secondary → removed by the choice handler (release deferred, M2)
    }

    /// The panel with its two buttons wired to `onChoice` (tests read its style and buttons).
    static func makePanel(_ notice: Notice, onChoice: @escaping (Bool) -> Void) -> NSPanel {
        let panel = NoticePanel(contentRect: NSRect(x: 0, y: 0, width: 440, height: 150),
                                styleMask: [.titled, .closable, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.title = "zonepad"
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true  // a click on a button answers without taking the keyboard
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let target = ChoiceTarget(onChoice)
        panel.choiceTarget = target

        let title = NSTextField(labelWithString: notice.title)
        title.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        title.identifier = NSUserInterfaceItemIdentifier(titleID)
        let message = NSTextField(wrappingLabelWithString: notice.message)
        message.identifier = NSUserInterfaceItemIdentifier(messageID)
        message.preferredMaxLayoutWidth = 400
        // no key equivalents: the panel is never key, and a default button must not look like it takes return
        let primary = FirstMouseButton(title: notice.primary, target: target, action: #selector(ChoiceTarget.primary))
        let secondary = FirstMouseButton(title: notice.secondary, target: target, action: #selector(ChoiceTarget.secondary))
        primary.identifier = NSUserInterfaceItemIdentifier(primaryID)
        secondary.identifier = NSUserInterfaceItemIdentifier(secondaryID)
        let buttons = NSStackView(views: [secondary, primary])
        buttons.orientation = .horizontal
        let stack = NSStackView(views: [title, message, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 20, bottom: 16, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = FirstMouseView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            buttons.trailingAnchor.constraint(equalTo: stack.trailingAnchor, constant: -20),
        ])
        panel.contentView = content
        panel.delegate = target  // the title bar's close button = secondary
        return panel
    }
}

/// A non-activating panel that never becomes key or main: the frontmost app keeps its keyboard (spec §27.2).
final class NoticePanel: NSPanel {
    var choiceTarget: ChoiceTarget?
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Re-review 2 Minor 1: the panel never becomes key and never activates the app, so a click would otherwise only
/// "activate the window" — the first click on a button (and on the content) is the click.
final class FirstMouseButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class FirstMouseView: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Button actions → one answer (the first wins).
final class ChoiceTarget: NSObject, NSWindowDelegate {
    private var onChoice: ((Bool) -> Void)?
    init(_ onChoice: @escaping (Bool) -> Void) { self.onChoice = onChoice }
    private func answer(_ choice: Bool) {
        let f = onChoice
        onChoice = nil
        f?(choice)
    }
    @objc func primary() { answer(true) }
    @objc func secondary() { answer(false) }
    func windowWillClose(_ notification: Notification) { answer(false) }
}

/// Spec §21.3 ZP-72: after a launch that found the previous run ended abnormally — one notice (non-modal, never key)
/// and, until it is answered, the menu item 「지난번 비정상 종료 — 보고서 만들기…」. 「보고서 만들기」 (button, the menu
/// item, or `[keys] notice` then return) = the same report as 「버그 보고…」 / `zonepad report`; 「닫기」 (button, title-bar
/// close, or `[keys] notice` then `x`) = not asked again this run. Main thread.
public final class AbnormalExitNotice {
    private let presenter: NoticePresenting
    private let makeReport: () -> Void
    /// Name of `[keys] notice`, for the notice's text; nil = the key is off (menu and mouse only).
    private var keyName: String?
    /// `show_on_prefix = false`: the first prefix only arms, the numbers need a second one (the text says so).
    private var prefixTwice: Bool
    private var shown: NoticeID?
    private var previous: PreviousRun?
    /// The language the notice on screen was written in (review M3: a change re-renders it).
    private var shownLanguage = Language.en
    /// Shown and not answered yet (the menu item is listed and `[keys] notice` answers while true).
    public private(set) var pending = false {
        didSet { if pending != oldValue { onPendingChange?(pending) } }
    }
    /// Main thread: `pending` changed (the app copies it to the key session's context).
    public var onPendingChange: ((Bool) -> Void)?

    public init(presenter: NoticePresenting, keyName: String? = "b", prefixTwice: Bool = false,
                makeReport: @escaping () -> Void) {
        self.presenter = presenter; self.keyName = keyName; self.prefixTwice = prefixTwice; self.makeReport = makeReport
    }

    public static func notice(for previous: PreviousRun, keyName: String? = "b", prefixTwice: Bool = false) -> Notice {
        let prefix = prefixTwice ? "prefix ×2" : "prefix"
        let keyboard = keyName.map { L10n.t("notice.abnormalExit.keyboard", prefix, $0) }
            ?? L10n.t("notice.abnormalExit.menuOnly", MenuBarController.abnormalExitMenuTitle)
        return Notice(title: L10n.t("notice.abnormalExit.title", ErrorCode.ze901.rawValue),
                      message: previous.doctorLine + "\n" + L10n.t("notice.abnormalExit.local") + "\n" + keyboard,
                      primary: L10n.t("notice.makeReport"), secondary: L10n.t("common.close"))
    }

    /// Returns at once; nothing for a clean exit.
    public func present(_ previous: PreviousRun) {
        guard case .abnormal = previous else { return }
        pending = true
        self.previous = previous
        shownLanguage = L10n.language
        shown = presenter.show(Self.notice(for: previous, keyName: keyName, prefixTwice: prefixTwice)) { [weak self] wantsReport in
            self?.handle(wantsReport, dismiss: false)
        }
    }

    /// A configuration took effect (re-review 2 Minors 3 · 4): the pending notice's key hint follows `[keys] notice`
    /// (nil = stepped aside / off) and `show_on_prefix`.
    public func setKeyboard(keyName: String?, prefixTwice: Bool) {
        guard keyName != self.keyName || prefixTwice != self.prefixTwice else { return }
        self.keyName = keyName; self.prefixTwice = prefixTwice
        rerender()
    }

    /// §24.5 ZP-89 · Task 11b review M3: the interface language changed — the pending notice's title, text and buttons
    /// follow at once (the app calls this right after setting `L10n.language`).
    public func languageChanged() {
        guard L10n.language != shownLanguage else { return }
        rerender()
    }

    private func rerender() {
        guard pending, let id = shown, let previous else { return }
        shownLanguage = L10n.language
        presenter.update(id, Self.notice(for: previous, keyName: keyName, prefixTwice: prefixTwice))
    }

    /// The menu item: the report, and the notice counts as answered.
    public func reportFromMenu() { answer(true) }

    /// A key session's answer (`[keys] notice`, then return = true / `x` = false); the panel goes away.
    public func answer(_ wantsReport: Bool) { handle(wantsReport, dismiss: true) }

    private func handle(_ wantsReport: Bool, dismiss: Bool) {
        guard pending else { return }  // already handled (the panel, the menu or a key session)
        pending = false
        if dismiss, let id = shown { presenter.dismiss(id) }  // its late `false` finds nothing pending
        shown = nil
        if wantsReport { makeReport() }
    }
}
