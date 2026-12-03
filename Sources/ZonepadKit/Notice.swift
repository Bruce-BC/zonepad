import AppKit
import ZonepadCore

/// A two-choice notice the app shows without the user asking for it (spec §21.3 ZE901 notice, §18.8 trial notice).
public struct Notice: Equatable {
    public var title: String
    public var message: String
    /// return; `onChoice(true)`.
    public var primary: String
    /// esc (or closing the panel); `onChoice(false)`.
    public var secondary: String
    public init(title: String, message: String, primary: String, secondary: String) {
        self.title = title; self.message = message; self.primary = primary; self.secondary = secondary
    }
}

/// Shows a notice and returns at once; the choice arrives later on main. Never a modal run loop: while a notice is
/// on screen, the CLI socket, `zonepad doctor`, the event tap and key sessions keep working (DIRECTIVES §2 — the
/// app never waits on a click). Task 9 fix round 1: the ZE901 `NSAlert.runModal` blocked main until clicked.
public protocol NoticePresenting: AnyObject {
    func show(_ notice: Notice, onChoice: @escaping (Bool) -> Void)
    /// Takes every open notice off screen (its pending choice arrives as `false`).
    func dismissAll()
}

/// The app's presenter: a floating, non-activating panel (the frontmost app stays active) that still takes the
/// keyboard — return = primary, esc = secondary, no mouse needed.
public final class PanelNoticePresenter: NoticePresenting {
    /// Panels on screen (kept alive until answered).
    private var open: [NSPanel] = []

    public init() {}

    public func show(_ notice: Notice, onChoice: @escaping (Bool) -> Void) {
        var panelRef: NSPanel?
        let panel = Self.makePanel(notice) { [weak self] choice in
            guard let p = panelRef else { return }
            panelRef = nil  // answered once; closing after the answer reports nothing more
            self?.open.removeAll { $0 === p }
            p.orderOut(nil)
            onChoice(choice)
        }
        panelRef = panel
        open.append(panel)
        panel.center()
        panel.orderFrontRegardless()
        panel.makeKey()
    }

    public func dismissAll() {
        for p in open { p.close() }  // windowWillClose → secondary → removed by the choice handler
        open.removeAll()
    }

    /// The panel with its two buttons wired to `onChoice` (tests read its style and key equivalents).
    static func makePanel(_ notice: Notice, onChoice: @escaping (Bool) -> Void) -> NSPanel {
        let panel = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: 440, height: 150),
                                 styleMask: [.titled, .closable, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.title = "zonepad"
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let target = ChoiceTarget(onChoice)
        panel.choiceTarget = target

        let title = NSTextField(labelWithString: notice.title)
        title.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        let message = NSTextField(wrappingLabelWithString: notice.message)
        message.preferredMaxLayoutWidth = 400
        let primary = NSButton(title: notice.primary, target: target, action: #selector(ChoiceTarget.primary))
        primary.keyEquivalent = "\r"
        let secondary = NSButton(title: notice.secondary, target: target, action: #selector(ChoiceTarget.secondary))
        secondary.keyEquivalent = "\u{1b}"
        let buttons = NSStackView(views: [secondary, primary])
        buttons.orientation = .horizontal
        let stack = NSStackView(views: [title, message, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 20, bottom: 16, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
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

/// A non-activating panel that can still become key (the keyboard reaches its buttons).
private final class KeyablePanel: NSPanel {
    var choiceTarget: ChoiceTarget?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Button actions → one answer (the first wins).
private final class ChoiceTarget: NSObject, NSWindowDelegate {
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

/// Spec §21.3 ZP-72: after a launch that found the previous run ended abnormally — one notice (non-modal) and, until it
/// is answered, the menu item 「지난번 비정상 종료 — 보고서 만들기…」. 「보고서 만들기」 (return) or the menu item = the
/// same report as 「버그 보고…」 / `zonepad report`; 「닫기」 (esc) = not asked again this run. Main thread.
public final class AbnormalExitNotice {
    private let presenter: NoticePresenting
    private let makeReport: () -> Void
    /// Shown and not answered yet (the menu item is listed while true).
    public private(set) var pending = false

    public init(presenter: NoticePresenting, makeReport: @escaping () -> Void) {
        self.presenter = presenter; self.makeReport = makeReport
    }

    public static func notice(for previous: PreviousRun) -> Notice {
        Notice(title: "지난번 zonepad 가 비정상 종료됐습니다 (\(ErrorCode.ze901.rawValue))",
               message: previous.doctorLine + "\n보고서 (zip) 는 이 Mac 에만 만들어지고 자동으로 보내지지 않음 · return = 보고서 만들기 · esc = 닫기",
               primary: "보고서 만들기", secondary: "닫기")
    }

    /// Returns at once; nothing for a clean exit.
    public func present(_ previous: PreviousRun) {
        guard case .abnormal = previous else { return }
        pending = true
        presenter.show(Self.notice(for: previous)) { [weak self] wantsReport in
            guard let self, self.pending else { return }  // already handled (menu item)
            self.pending = false
            if wantsReport { self.makeReport() }
        }
    }

    /// The menu item: the report, and the notice counts as answered.
    public func reportFromMenu() {
        pending = false
        presenter.dismissAll()
        makeReport()
    }
}
