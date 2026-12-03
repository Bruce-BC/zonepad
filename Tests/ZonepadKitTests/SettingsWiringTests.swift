import AppKit
import XCTest
import ZonepadCore
@testable import ZonepadKit

/// spec §24.1 ZP-85: how the settings window opens — menu 「설정…」 (`cmd+,`), CLI `zonepad settings` — and the doctor
/// line that shows its values.
final class SettingsWiringTests: XCTestCase {
    func testMenuItemWithCommandComma() throws {
        let items = MenuBarController.items(status: AppStatus(trusted: true, secureInput: false, configError: nil), license: nil,
                                            pinsOn: false, loginOn: false, editSplit: true, monitorOrder: true, donationURL: nil,
                                            settings: true, target: nil)
        let item = try XCTUnwrap(items.first { $0.title == MenuBarController.settingsMenuTitle })
        XCTAssertEqual(item.title, "Settings…")
        XCTAssertEqual(item.keyEquivalent, ",")
        XCTAssertEqual(item.keyEquivalentModifierMask, .command)
        let titles = items.filter { !$0.isSeparatorItem }.map(\.title)
        XCTAssertLessThan(titles.firstIndex(of: "Settings…")!, titles.firstIndex(of: "Reload Config")!, "settings before the file items")
        let without = MenuBarController.items(status: nil, license: nil, pinsOn: false, loginOn: false, editSplit: false,
                                              monitorOrder: false, donationURL: nil, target: nil)
        XCTAssertFalse(without.contains { $0.title == "Settings…" })
    }

    func testCLISettingsCommand() {
        XCTAssertEqual(try CLIParser.parse(["settings"]).get(), .request(.settings, json: false))
        if case .success = CLIParser.parse(["settings", "extra"]) { XCTFail("no arguments") }
        XCTAssertTrue(CLIParser.helpText.contains("settings "))
        // round trip through the socket's JSON
        let data = try! JSONEncoder().encode(ZonepadRequest.settings)
        XCTAssertEqual(try JSONDecoder().decode(ZonepadRequest.self, from: data), .settings)
    }

    func testHandlerOpensTheWindow() {
        let r = Rig()
        let h = r.handler()
        XCTAssertFalse(h.handle(.settings).ok, "not wired → refused")
        var opened = 0
        h.openSettings = { opened += 1 }
        let res = h.handle(.settings)
        XCTAssertTrue(res.ok)
        XCTAssertEqual(opened, 1)
    }

    func testDoctorSettingsLine() throws {
        var c = ZonepadConfiguration.defaults
        XCTAssertEqual(CommandHandler.settingsLine(c),
                       "settings: prefix alt+tab · animation ghost 250 ms · window mode normal · on_occupied swap")
        c = try ConfigurationLoader.parse("prefix = \"ctrl+;\"\n[animation]\nmode = \"live\"\nduration_ms = 400\n").0
        XCTAssertTrue(CommandHandler.settingsLine(c).hasPrefix("settings: prefix ctrl+; · animation live 400 ms"))
    }
}
