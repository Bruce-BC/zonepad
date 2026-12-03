import AppKit
import XCTest
import ZonepadCore
@testable import ZonepadKit

/// Task 9 fix round 1 (spec §21.3 · DIRECTIVES §2): the ZE901 notice never blocks main — doctor, the CLI, the tap and
/// key sessions keep working while it is on screen; the choice comes back later through a callback.
final class AbnormalExitNoticeTests: XCTestCase {
    /// Records what is shown and keeps the choice callback; never answers by itself (a user who has not clicked yet).
    final class HeldPresenter: NoticePresenting {
        var shown: [Notice] = []
        var choices: [(Bool) -> Void] = []
        var dismissed: [NoticeID] = []
        func show(_ notice: Notice, onChoice: @escaping (Bool) -> Void) -> NoticeID {
            shown.append(notice); choices.append(onChoice)
            return NoticeID(raw: shown.count)
        }
        func dismiss(_ id: NoticeID) { dismissed.append(id) }
    }

    let abnormal = PreviousRun.abnormal(startedAt: Date(timeIntervalSince1970: 1_800_000_000), build: "aaa", crashReports: [])

    func testAbnormalExitNoticeReturnsBeforeTheUserAnswersAndCLIStillAnswers() {
        let presenter = HeldPresenter()
        var reports = 0
        let notice = AbnormalExitNotice(presenter: presenter, makeReport: { reports += 1 })
        notice.present(abnormal)  // returns at once: the startup path goes on
        XCTAssertEqual(presenter.shown.count, 1)
        XCTAssertTrue(notice.pending)
        XCTAssertEqual(reports, 0, "nothing chosen yet")
        XCTAssertEqual(presenter.shown[0].primary, "보고서 만들기")
        XCTAssertEqual(presenter.shown[0].secondary, "닫기")
        XCTAssertTrue(presenter.shown[0].title.contains("ZE901"))

        // the CLI handler answers while the notice is up
        let r = Rig()
        let h = r.handler()
        h.lastExit = { self.abnormal }
        let doctor = h.handle(.doctor)
        XCTAssertTrue(doctor.ok)
        XCTAssertTrue(doctor.message.contains("last_exit: abnormal"), doctor.message)

        presenter.choices[0](true)  // return = 보고서 만들기
        XCTAssertEqual(reports, 1)
        XCTAssertFalse(notice.pending)
        presenter.choices[0](true)  // a second answer (e.g. close after the button) changes nothing
        XCTAssertEqual(reports, 1)
    }

    func testDismissOrMenuItemEndsThePendingNotice() {
        let presenter = HeldPresenter()
        var reports = 0
        let notice = AbnormalExitNotice(presenter: presenter, makeReport: { reports += 1 })
        notice.present(.clean)
        XCTAssertTrue(presenter.shown.isEmpty, "a clean exit shows nothing")
        XCTAssertFalse(notice.pending)

        notice.present(abnormal)
        presenter.choices[0](false)  // esc = 닫기: not asked again this run
        XCTAssertFalse(notice.pending)
        XCTAssertEqual(reports, 0)

        // the menu item (until handled) is the same report, and handles the notice
        let other = AbnormalExitNotice(presenter: presenter, makeReport: { reports += 1 })
        other.present(abnormal)
        XCTAssertTrue(other.pending)
        other.reportFromMenu()
        XCTAssertEqual(reports, 1)
        XCTAssertEqual(presenter.dismissed, [NoticeID(raw: 2)], "that panel goes away when the menu handled it")
        XCTAssertFalse(other.pending)
        presenter.choices[1](true)  // the panel's late answer after the menu handled it: no second report
        XCTAssertEqual(reports, 1)
    }

    func testMenuShowsThePendingReportItemOnlyWhilePending() {
        func titles(_ pending: Bool) -> [String] {
            MenuBarController.items(status: nil, license: nil, pinsOn: false, loginOn: false, editSplit: false,
                                    monitorOrder: false, donationURL: nil, bugReport: true,
                                    abnormalExitPending: pending, target: nil).map(\.title)
        }
        XCTAssertEqual(MenuBarController.abnormalExitMenuTitle, "지난번 비정상 종료 — 보고서 만들기…")
        XCTAssertFalse(titles(false).contains(MenuBarController.abnormalExitMenuTitle))
        XCTAssertEqual(titles(true).first, MenuBarController.abnormalExitMenuTitle)
    }

    /// Fix round 3 (review M7, spec §27.2): the panel is non-modal, non-activating and never takes the keyboard — no
    /// key window, no default button — so a Return typed into another app cannot answer it.
    func testPanelPresenterNeverTakesTheKeyboard() {
        let notice = Notice(title: "t", message: "m", primary: "보고서 만들기", secondary: "닫기")
        let panel = PanelNoticePresenter.makePanel(notice, onChoice: { _ in })
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)
        XCTAssertTrue(panel.becomesKeyOnlyIfNeeded)
        let buttons = panel.contentView.map(allButtons) ?? []
        XCTAssertEqual(buttons.map(\.title).sorted(), ["닫기", "보고서 만들기"])
        XCTAssertTrue(buttons.allSatisfy { $0.keyEquivalent.isEmpty }, "no default-button key grab")
        // shown on screen: still not key
        let presenter = PanelNoticePresenter()
        let id = presenter.show(notice) { _ in }
        let shown = try? XCTUnwrap(presenter.open[id])
        XCTAssertEqual(shown?.isVisible, true)
        XCTAssertEqual(shown?.isKeyWindow, false)
        presenter.dismiss(id)
        XCTAssertNil(presenter.open[id])
    }

    /// Fix round 3 (M7): the keyboard answer from a key session (`[keys] notice` then return / esc) and the menu
    /// handle the notice once; the pending flag the key session reads follows it.
    func testKeySessionAnswerAndPendingChanges() {
        let presenter = HeldPresenter()
        var reports = 0, changes: [Bool] = []
        let notice = AbnormalExitNotice(presenter: presenter, keyName: "z", makeReport: { reports += 1 })
        notice.onPendingChange = { changes.append($0) }
        notice.present(abnormal)
        XCTAssertTrue(presenter.shown[0].message.contains("모니터 번호 화면에서 z"), presenter.shown[0].message)
        XCTAssertFalse(presenter.shown[0].message.contains("return = 보고서 만들기 · esc = 닫기\n"), "no claim the panel takes return")
        notice.answer(true)
        XCTAssertEqual(reports, 1)
        XCTAssertEqual(presenter.dismissed, [NoticeID(raw: 1)])
        XCTAssertEqual(changes, [true, false])
        presenter.choices[0](false)  // the dismissed panel's late close
        notice.answer(true)
        XCTAssertEqual(reports, 1)

        let closed = AbnormalExitNotice(presenter: presenter, keyName: nil, makeReport: { reports += 1 })
        closed.present(abnormal)
        XCTAssertFalse(presenter.shown[1].message.contains("모니터 번호 화면에서"), "key off: menu only")
        XCTAssertTrue(presenter.shown[1].message.contains("메뉴 막대"))
        closed.answer(false)  // esc = 닫기
        XCTAssertFalse(closed.pending)
        XCTAssertEqual(reports, 1)
    }

    /// Fix round 3 (review M2): the panel and its button target are released one main-queue turn after the answer,
    /// never inside their own action — for return (primary), esc (secondary), title-bar close and the menu / key
    /// session (dismiss).
    func testAnsweringReleasesThePanelAfterTheActionNotInsideIt() {
        enum Path: String, CaseIterable { case primary, secondary, close, dismiss }
        for path in Path.allCases {
            let presenter = PanelNoticePresenter()
            presenter.ordersFront = false
            weak var weakPanel: NSPanel?
            weak var weakTarget: ChoiceTarget?
            var answered: Bool?
            var aliveInCallback = false
            autoreleasepool {
                let id = presenter.show(Notice(title: "t", message: "m", primary: "p", secondary: "s")) { choice in
                    answered = choice
                    aliveInCallback = weakPanel != nil && weakTarget != nil
                }
                let panel = presenter.open[id] as? NoticePanel
                weakPanel = panel
                weakTarget = panel?.choiceTarget
                let buttons = panel?.contentView.map(allButtons) ?? []
                switch path {
                case .primary: buttons.first { $0.title == "p" }?.performClick(nil)
                case .secondary: buttons.first { $0.title == "s" }?.performClick(nil)
                case .close: panel?.close()
                case .dismiss: presenter.dismiss(id)
                }
            }
            XCTAssertEqual(answered, path == .primary, path.rawValue)
            XCTAssertTrue(aliveInCallback, path.rawValue)
            XCTAssertNotNil(weakTarget, "\(path): the target outlives its own action")
            XCTAssertNotNil(weakPanel, "\(path): the panel outlives its own action")
            let turn = expectation(description: "one main-queue turn")
            DispatchQueue.main.async { turn.fulfill() }
            wait(for: [turn], timeout: 2)
            XCTAssertNil(weakTarget, "\(path): released after the turn")
            XCTAssertNil(weakPanel, "\(path): released after the turn")
        }
    }

    /// Fix round 2 (review I1 remainder): a license result arrives later from the provider — shown through the
    /// non-modal presenter, never `runModal` inside a main-queue block. 「기기 관리」 only at the Mac limit with a portal.
    func testLicenseOutcomeIsANoticeWithThePortalChoice() {
        let portal = URL(string: "https://example.org/portal")!
        let limit = LicenseDialogs.notice(LicenseOutcome(ok: false, message: "2 Macs", limitReached: true), portal: portal)
        XCTAssertEqual(limit.notice.primary, "기기 관리")
        XCTAssertEqual(limit.notice.secondary, "닫기")
        XCTAssertEqual(limit.portal, portal)
        let plain = LicenseDialogs.notice(LicenseOutcome(ok: true, message: "activated"), portal: portal)
        XCTAssertEqual(plain.notice.title, "zonepad 라이선스")
        XCTAssertEqual(plain.notice.primary, "확인")
        XCTAssertNil(plain.portal)
        XCTAssertNil(LicenseDialogs.notice(LicenseOutcome(ok: false, message: "x", limitReached: true), portal: nil).portal)
    }

    private func allButtons(_ v: NSView) -> [NSButton] {
        ((v as? NSButton).map { [$0] } ?? []) + v.subviews.flatMap(allButtons)
    }
}

/// Fix round 3 (M7): the key session's notice key reaches the app's notice through `SessionController.answerNotice`,
/// only while the context says a notice is pending; nothing is placed.
final class NoticeKeySessionTests: XCTestCase {
    func testNoticeKeyInASessionAnswersThroughTheController() {
        let r = Rig(); let o = FakeOverlay()
        var now: Millis = 1_000
        let s = SessionController(service: r.service, overlay: o, feedback: r.fb, clock: { now }, configuration: .defaults)
        r.ax.focused = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300))
        var answers: [Bool] = []
        s.answerNotice = { answers.append($0) }
        func tap(_ key: PhysicalKey, _ mods: Modifiers = []) {
            now += 10; s.handle(.keyDown(KeyStroke(key: key, modifiers: mods), at: now))
            now += 10; s.handle(.keyUp(key, at: now))
        }
        // no notice pending: b beeps, the session stays on the numbers
        tap(.tab, .option); now += 10; s.handle(.modifiers([], at: now))
        let beeps = r.fb.beeps
        tap(.b)
        XCTAssertEqual(r.fb.beeps, beeps + 1)
        XCTAssertEqual(answers, [])
        tap(.escape)
        XCTAssertTrue(s.isIdle)

        s.context.update { $0.noticePending = true }
        tap(.tab, .option); now += 10; s.handle(.modifiers([], at: now))
        tap(.b)
        XCTAssertEqual(o.events.last, .hide, "the numbers go away; the notice panel stays")
        tap(.returnKey)
        XCTAssertEqual(answers, [true])
        XCTAssertTrue(s.isIdle)

        tap(.tab, .option); now += 10; s.handle(.modifiers([], at: now))
        tap(.b); tap(.escape)
        XCTAssertEqual(answers, [true, false])
        XCTAssertTrue(s.isIdle)
    }
}
