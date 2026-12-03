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
        var dismissed = 0
        func show(_ notice: Notice, onChoice: @escaping (Bool) -> Void) { shown.append(notice); choices.append(onChoice) }
        func dismissAll() { dismissed += 1 }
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
        XCTAssertEqual(presenter.dismissed, 1, "the panel goes away when the menu handled it")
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

    /// The app's presenter is a non-modal, non-activating panel: return = the primary choice, esc = the secondary.
    func testPanelPresenterIsNonModalWithKeyboardChoices() {
        let notice = Notice(title: "t", message: "m", primary: "보고서 만들기", secondary: "닫기")
        let panel = PanelNoticePresenter.makePanel(notice, onChoice: { _ in })
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertTrue(panel.canBecomeKey, "keyboard reachable without the mouse")
        let buttons = panel.contentView.map(allButtons) ?? []
        XCTAssertEqual(buttons.first { $0.title == "보고서 만들기" }?.keyEquivalent, "\r")
        XCTAssertEqual(buttons.first { $0.title == "닫기" }?.keyEquivalent, "\u{1b}")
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
