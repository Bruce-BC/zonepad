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
}
