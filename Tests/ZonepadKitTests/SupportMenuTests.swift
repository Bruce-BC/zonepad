import AppKit
import XCTest
import ZonepadCore
@testable import ZonepadKit

/// §26.1 ZP-66–68: the menu's 「후원…」 item and the free build's missing license items; the app's license wiring.
final class SupportMenuTests: XCTestCase {
    private func titles(license: LicenseMenu? = nil, donationURL: URL?) -> [String] {
        MenuBarController.items(status: AppStatus(trusted: true, secureInput: false, configError: nil), license: license,
                                pinsOn: false, loginOn: false, editSplit: true, monitorOrder: true,
                                donationURL: donationURL, target: nil)
            .filter { !$0.isSeparatorItem }.map(\.title)
    }

    func testDonationItemHiddenWithoutLink() {
        let t = titles(donationURL: nil)
        XCTAssertFalse(t.contains(MenuBarController.supportMenuTitle), "\(t)")
        XCTAssertEqual(t.last, "Quit zonepad")
    }

    func testDonationItemShownWithLink() {
        let t = titles(donationURL: URL(string: "https://example.org/donate")!)
        XCTAssertEqual(MenuBarController.supportMenuTitle, "Sponsor…")
        XCTAssertEqual(t.filter { $0 == "Sponsor…" }.count, 1, "\(t)")
        XCTAssertEqual(t.suffix(2), ["Sponsor…", "Quit zonepad"])
        let item = MenuBarController.items(status: nil, license: nil, pinsOn: false, loginOn: false, editSplit: false,
                                           monitorOrder: false, donationURL: URL(string: "https://example.org/donate")!,
                                           target: nil).first { $0.title == "Sponsor…" }
        XCTAssertEqual(item?.keyEquivalent, "", "no shortcut; reached through the menu")
    }

    func testLicenseItemsOnlyWithALicenseMenu() {
        let menu = LicenseMenu(statusLine: { "체험 3일 남음" }, hasLicense: { false }, onEnterKey: {}, onDeactivate: {},
                               onManageDevices: nil)
        let licensed = titles(license: menu, donationURL: nil)
        XCTAssertTrue(licensed.contains("License…"))
        XCTAssertTrue(licensed.contains("체험 3일 남음"))
        let free = titles(license: nil, donationURL: nil)
        for title in ["License…", "Deactivate This Mac", "Manage Devices…"] { XCTAssertFalse(free.contains(title), title) }
    }

    /// Runs in both builds: the free build (`-Xswiftc -DZONEPAD_NO_LICENSE`) builds no service, so no license menu,
    /// and never creates `license.json`; the licensed build keeps today's behaviour (trial record written at launch).
    func testAppLicenseWiringAndLicenseFile() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("zonepad-support-\(UUID().uuidString)/Application Support/Zonepad", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent().deletingLastPathComponent()) }
        let file = dir.appendingPathComponent("license.json")
        var deviceAsked = false
        let service = LicenseService.app(directory: dir, provider: nil, deviceID: { deviceAsked = true; return "dev" })
        #if ZONEPAD_NO_LICENSE
        XCTAssertNil(service)
        XCTAssertNil(LicenseMenu.app(service: service, onEnterKey: {}, onDeactivate: {}, portal: nil))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "free build never writes license.json")
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path), "nor its folder")
        #else
        let s = try XCTUnwrap(service)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "trial record written at launch")
        XCTAssertNotNil(LicenseMenu.app(service: s, onEnterKey: {}, onDeactivate: {}, portal: nil))
        #endif
        XCTAssertFalse(deviceAsked, "the device id is read only for an activation")
    }

    // MARK: - Task 6d (spec §26.6): two links from support.json, About

    private func titles(sponsors: URL?, koFi: URL?, about: Bool = false) -> [String] {
        MenuBarController.items(status: AppStatus(trusted: true, secureInput: false, configError: nil), license: nil,
                                pinsOn: false, loginOn: false, editSplit: true, monitorOrder: true,
                                donationURL: sponsors, koFiURL: koFi, bugReport: true, about: about, target: nil)
            .filter { !$0.isSeparatorItem }.map(\.title)
    }

    func testBothLinksSetShowTwoItemsAboveQuitInOrder() {
        let t = titles(sponsors: URL(string: "https://github.com/sponsors/a")!, koFi: URL(string: "https://ko-fi.com/a")!)
        XCTAssertEqual(t.suffix(3), ["Sponsor…", "Buy Me a Coffee…", "Quit zonepad"])
    }

    func testEmptyLinksShowNeither() {
        let t = titles(sponsors: nil, koFi: nil)
        XCTAssertFalse(t.contains("Sponsor…") || t.contains("Buy Me a Coffee…"), "\(t)")
        XCTAssertEqual(t.suffix(2), ["Report a Bug…", "Quit zonepad"])
        let onlyKoFi = titles(sponsors: nil, koFi: URL(string: "https://ko-fi.com/a")!)
        XCTAssertEqual(onlyKoFi.suffix(2), ["Buy Me a Coffee…", "Quit zonepad"])
        XCTAssertFalse(onlyKoFi.contains("Sponsor…"))
    }

    func testKoFiItemOpensKoFiOnce() {
        let c = MenuBarController(onReload: {}, onOpenConfig: {}, onQuit: {})
        var opened: [URL] = []
        c.onOpenURL = { opened.append($0) }
        c.donationURL = URL(string: "https://github.com/sponsors/a")
        c.koFiURL = URL(string: "https://ko-fi.com/b")
        let items = MenuBarController.items(status: nil, license: nil, pinsOn: false, loginOn: false, editSplit: false,
                                            monitorOrder: false, donationURL: c.donationURL, koFiURL: c.koFiURL, target: c)
        let kofi = items.first { $0.title == "Buy Me a Coffee…" }
        _ = kofi.flatMap { $0.target?.perform($0.action, with: $0) }
        XCTAssertEqual(opened, [URL(string: "https://ko-fi.com/b")!])
    }

    /// About = the settings window's Support tab (version, build, the two link buttons; keyboard tab · return).
    func testAboutItemOpensTheSupportTab() {
        XCTAssertTrue(titles(sponsors: nil, koFi: nil, about: true).contains("About zonepad"))
        XCTAssertFalse(titles(sponsors: nil, koFi: nil, about: false).contains("About zonepad"))
        let c = MenuBarController(onReload: {}, onOpenConfig: {}, onQuit: {})
        var asked = 0
        c.onAbout = { asked += 1 }
        let item = MenuBarController.items(status: nil, license: nil, pinsOn: false, loginOn: false, editSplit: false,
                                           monitorOrder: false, donationURL: nil, about: true, target: c)
            .first { $0.title == "About zonepad" }
        _ = item.flatMap { $0.target?.perform($0.action, with: $0) }
        XCTAssertEqual(asked, 1)
    }

    func testMenuNamesInKorean() {
        defer { L10n.language = .en }
        L10n.language = .ko
        let t = titles(sponsors: URL(string: "https://github.com/sponsors/a")!, koFi: URL(string: "https://ko-fi.com/a")!,
                       about: true)
        XCTAssertEqual(t.suffix(3), ["후원…", "커피 한 잔 사기…", "zonepad 종료"])
        XCTAssertTrue(t.contains("zonepad 정보"))
    }

    /// The app's links come from the bundled support.json; no file = nothing shown.
    func testAppLinksComeFromTheBundledFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zp-sj-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("support.json")
        try #"{"github_sponsors": "", "ko_fi": ""}"#.write(to: file, atomically: true, encoding: .utf8)
        XCTAssertTrue(ZonepadSupportConfig.links(from: file).isEmpty)
        try #"{"github_sponsors": "https://github.com/sponsors/a", "ko_fi": "https://ko-fi.com/b"}"#
            .write(to: file, atomically: true, encoding: .utf8)
        let filled = ZonepadSupportConfig.links(from: file)
        XCTAssertEqual(filled.githubSponsors?.absoluteString, "https://github.com/sponsors/a")
        XCTAssertEqual(filled.koFi?.absoluteString, "https://ko-fi.com/b")
        XCTAssertTrue(ZonepadSupportConfig.links(from: nil).isEmpty)
        // the test runner has no bundled copy: the shipped defaults are hidden
        XCTAssertNil(ZonepadSupportConfig.donationURL); XCTAssertNil(ZonepadSupportConfig.koFiURL)
    }
}
