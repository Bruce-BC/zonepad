import XCTest
@testable import ZonepadKit
@testable import ZonepadCore

/// spec §29 (Task 14): `--version` carries the short line, the Support tab's Acknowledgements button opens the bundled
/// notices file, and the copyright line is not translated.
final class CopyrightKitTests: XCTestCase {
    func testVersionOutputHasTheShortLineSecond() {
        XCTAssertEqual(ZonepadKitVersion.versionOutput(buildYear: 2026), "0.1.0\n© 2026 Bruce Kang")
        XCTAssertEqual(ZonepadKitVersion.versionOutput(buildYear: 2027), "0.1.0\n© 2026–2027 Bruce Kang")
        XCTAssertEqual(ZonepadKitVersion.versionOutput(buildYear: 2026).components(separatedBy: "\n").first, ZonepadKitVersion.value)
    }

    func testAcknowledgementsStopOpensTheNoticesFile() {
        var env = SettingsEnvironment()
        let file = URL(fileURLWithPath: "/tmp/ThirdPartyNotices.txt")
        env.acknowledgementsURL = file
        var opened: [URL] = []
        env.openURL = { opened.append($0) }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zp-ack-\(UUID().uuidString.prefix(8))")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = SettingsModel(configURL: dir.appendingPathComponent("config.toml"), layoutsURL: dir.appendingPathComponent("layouts.toml"), environment: env)
        XCTAssertEqual(m.stops(.support).last, .button(.acknowledgements))
        m.press(.acknowledgements)
        XCTAssertEqual(opened, [file])
    }

    func testCopyrightLinkIsAKeyboardStopOpeningTheAuthorPage() {
        var env = SettingsEnvironment()
        var opened: [URL] = []
        env.openURL = { opened.append($0) }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zp-cl-\(UUID().uuidString.prefix(8))")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = SettingsModel(configURL: dir.appendingPathComponent("config.toml"), layoutsURL: dir.appendingPathComponent("layouts.toml"), environment: env)
        XCTAssertTrue(m.stops(.support).contains(.button(.copyrightLink)))
        m.press(.copyrightLink)
        XCTAssertEqual(opened, [URL(string: CopyrightNotice.zonepad.url)!])
    }

    func testAcknowledgementsHiddenWithoutTheFile() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zp-ack-\(UUID().uuidString.prefix(8))")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = SettingsModel(configURL: dir.appendingPathComponent("config.toml"), layoutsURL: dir.appendingPathComponent("layouts.toml"), environment: SettingsEnvironment())
        XCTAssertFalse(m.stops(.support).contains(.button(.acknowledgements)))
    }

    func testButtonLabelFollowsLanguageButCopyrightDoesNot() {
        let saved = L10n.language
        defer { L10n.language = saved }
        L10n.language = .en
        XCTAssertEqual(SettingsText.buttonLabel(.acknowledgements), "Acknowledgements")
        let en = SettingsText.copyrightLine(buildYear: 2026)
        L10n.language = .ko
        XCTAssertNotEqual(SettingsText.buttonLabel(.acknowledgements), "Acknowledgements")
        XCTAssertEqual(SettingsText.copyrightLine(buildYear: 2026), en)
        XCTAssertEqual(en, "© 2026 Bruce Kang")
    }
}
