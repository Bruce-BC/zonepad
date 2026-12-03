import AppKit
import XCTest
import ZonepadCore
@testable import ZonepadKit

/// spec §24.5 ZP-89: English default, Korean option — menus, notices and captions follow at once; CLI, doctor and logs
/// stay English.
final class LanguageTests: XCTestCase {
    override func tearDown() { L10n.language = .en }

    private func titles() -> [String] {
        MenuBarController.items(status: AppStatus(trusted: false, secureInput: false, configError: nil), license: nil,
                                pinsOn: false, loginOn: false, editSplit: true, monitorOrder: true,
                                donationURL: URL(string: "https://example.org")!, bugReport: true, mode: .magnet,
                                unlock: true, settings: true, target: nil)
            .filter { !$0.isSeparatorItem }.map(\.title)
    }

    func testMenuIsEnglishByDefaultAndRebuiltInKorean() {
        let en = titles()
        XCTAssertEqual(en, ["No Accessibility permission", "Open Accessibility Settings…", "Settings…",
                            "Reload Config", "Open Config", "Start at Login", "Pin Placed Zones", "Window Mode",
                            "Unlock This Window", "Edit Splits…", "Monitor Order…", "Report a Bug…", "Sponsor…", "Quit zonepad"])
        L10n.language = .ko
        let ko = titles()  // the menu is built each time it opens: no restart
        XCTAssertEqual(ko, ["손쉬운 사용 권한 없음", "손쉬운 사용 설정 열기…", "설정…", "config 다시 읽기",
                            "config 열기", "로그인 시 실행", "배치 구역 고정", "창 모드", "이 창 고정 풀기", "분할 편집…",
                            "모니터 순서…", "버그 보고…", "후원…", "zonepad 종료"])
        let sub = MenuBarController.modeMenu(.locked, target: nil).submenu!.items.map(\.title)
        XCTAssertEqual(sub, ["일반", "마그넷", "고정"])
        XCTAssertEqual(MenuBarIcon.for(status: nil, mode: .magnet).description, "zonepad — 마그넷 모드")
        XCTAssertEqual(MenuBarIcon.modeLine(.magnet), "모드: 마그넷")
    }

    func testNoticesAndCaptionsFollowTheLanguage() {
        let previous = PreviousRun.abnormal(startedAt: Date(timeIntervalSince1970: 0), build: "abc", crashReports: [])
        XCTAssertEqual(AbnormalExitNotice.notice(for: previous).primary, "Make Report")
        L10n.language = .ko
        let n = AbnormalExitNotice.notice(for: previous, keyName: "b")
        XCTAssertEqual(n.primary, "보고서 만들기"); XCTAssertEqual(n.secondary, "닫기")
        XCTAssertTrue(n.title.hasPrefix("지난번 zonepad 비정상 종료 (ZE901)"), n.title)
        XCTAssertTrue(n.message.contains("prefix → 모니터 번호 화면에서 b"), n.message)
        XCTAssertEqual(EditorCaption.slots, "분할 편집 — 칸 키 (1 2 3 q w e a s d z x c) · esc 뒤로")
        XCTAssertEqual(WindowModeService.lockedHUDText, "고정됨")
        XCTAssertEqual(WindowModeService.hudText(.normal), "모드: 일반")
    }

    func testCLIAndDoctorStayEnglish() {
        L10n.language = .ko
        let r = Rig()
        let h = r.handler()
        XCTAssertEqual(h.handle(.mode(nil)).message.components(separatedBy: "\n").first, "Mode: Normal (config)")
        XCTAssertEqual(h.handle(.language(nil)).message, "language: en (English)")
        let e = ConfigError(line: 4, message: "x")
        XCTAssertEqual(AppStatus.configErrorText(e, in: .en), "config error (line 4)")
        XCTAssertEqual(AppStatus.configErrorText(e), "config 오류 (4행)")
    }

    func testCLISetsTheLanguageInConfigAndReloads() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("config.toml")
        let r = Rig()
        var reloads = 0
        let h = CommandHandler(service: r.service, reload: { reloads += 1; return ZonepadResponse(ok: true, message: "reloaded") },
                               doctor: { ZonepadResponse(ok: true, message: "doctor") }, quit: {})
        XCTAssertFalse(h.handle(.language(.ko)).ok, "no config path → refused")
        h.configURL = url
        let res = h.handle(.language(.ko))
        XCTAssertTrue(res.ok, res.message); XCTAssertEqual(res.message, "language: ko")
        XCTAssertEqual(reloads, 1)
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertEqual(try ConfigurationLoader.parse(text).0.language, .ko)
        XCTAssertTrue(text.contains("[general]") && text.contains("language = \"ko\""), text)
        // back to the default: the line goes
        XCTAssertTrue(h.handle(.language(.en)).ok)
        let back = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(back.contains("language"), back)
        XCTAssertEqual(reloads, 2)
    }

    /// The settings window: General → Language with the keyboard only; the app's reload (here the same rule the app
    /// applies on a successful reload) sets the language, and the window's next render is in it.
    func testSettingsWindowSwitchesTheLanguageByKeyboard() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let config = dir.appendingPathComponent("config.toml")
        var env = SettingsEnvironment()
        env.reload = {
            let text = (try? String(contentsOf: config, encoding: .utf8)) ?? ""
            if let c = try? ConfigurationLoader.parse(text).0 { L10n.language = c.language }
        }
        let m = SettingsModel(configURL: config, layoutsURL: dir.appendingPathComponent("layouts.toml"), environment: env)
        m.refresh()
        XCTAssertEqual(SettingsText.tabTitle(.general), "General")
        while m.focusedStop != .field("general.language") { m.handle(.tab) }
        m.handle(.right)
        XCTAssertEqual(L10n.language, .ko)
        XCTAssertEqual(m.configuration.language, .ko)
        XCTAssertEqual(SettingsText.tabTitle(.general), "일반")
        XCTAssertEqual(SettingsText.windowTitle, "zonepad 설정")
        XCTAssertTrue(try String(contentsOf: config, encoding: .utf8).contains("language = \"ko\""))
        m.handle(.left)
        XCTAssertEqual(L10n.language, .en)
        XCTAssertFalse(try String(contentsOf: config, encoding: .utf8).contains("language"), "the default removes the line")
    }

    /// The language field opens its own section rather than sitting under Multi-mapping.
    func testLanguageHasItsOwnSection() {
        XCTAssertEqual(SettingsText.section(.field("general.language")), "Language")
        L10n.language = .ko
        XCTAssertEqual(SettingsText.section(.field("general.language")), "언어")
    }

    /// Review M2: section headers are upper-cased in English only; Korean shows the table text as written, and the
    /// Korean "session" is written one way (lower case) everywhere.
    func testSectionHeadersUpperCaseInEnglishOnly() {
        XCTAssertEqual(SettingsText.sectionHeader("Global chords"), "GLOBAL CHORDS")
        L10n.language = .ko
        XCTAssertEqual(SettingsText.sectionHeader("전역 chord"), "전역 chord")
        var korean: [String] = []
        for key in L10n.keys { korean.append(L10n.pair(key)!.ko) }
        for e in SettingsRegistry.entries { korean += [e.title, e.help] }  // Korean now
        XCTAssertEqual(korean.filter { $0.contains("Session") }, [], "Korean writes session in lower case")
        XCTAssertEqual(SettingsRegistry.entry("overlay.dim")?.title, "배경 어둡기")
    }

    func testFailureMessagesAreRedInBothLanguages() {
        let e = ConfigError(line: 2, message: "x", code: .ze402)
        for l in Language.allCases {
            L10n.language = l
            XCTAssertTrue(SettingsText.isFailure(SettingsText.refused(e)), "\(l)")
            XCTAssertTrue(SettingsText.isFailure(SettingsText.writeFailed("/p", "e")), "\(l)")
            XCTAssertTrue(SettingsText.isFailure(SettingsText.undoRefused(e)), "\(l)")
            XCTAssertTrue(SettingsText.isFailure(SettingsText.undoChangedOutside("config.toml")), "\(l)")
            XCTAssertTrue(SettingsText.isFailure(SettingsText.readBackDiffers("/p")), "\(l)")
            XCTAssertTrue(SettingsText.isFailure(SettingsText.fileBroken(e)), "\(l)")
            XCTAssertFalse(SettingsText.isFailure(SettingsText.saved("gap")), "\(l)")
            XCTAssertFalse(SettingsText.isFailure(SettingsText.noChange), "\(l)")
        }
    }
}
