import XCTest
@testable import ZonepadCore

/// spec §24.5 ZP-89: one string table, English default, Korean option.
final class StringsTests: XCTestCase {
    override func tearDown() { L10n.language = .en }

    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// Every `.swift` file under `Sources/`, with its text.
    static func sources() throws -> [(path: String, text: String)] {
        let dir = root.appendingPathComponent("Sources")
        let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil)!
        var out: [(String, String)] = []
        for case let url as URL in e where url.pathExtension == "swift" {
            out.append((url.path.replacingOccurrences(of: root.path + "/", with: ""), try String(contentsOf: url, encoding: .utf8)))
        }
        return out
    }

    /// String literals on a line, outside a `//` comment.
    static func literals(_ line: String) -> [String] {
        var out: [String] = []
        var inString = false, escaped = false, current = ""
        var previous: Character = " "
        for ch in line {
            if inString {
                if escaped { escaped = false; current.append(ch); continue }
                if ch == "\\" { escaped = true; current.append(ch); continue }
                if ch == "\"" { inString = false; out.append(current); current = ""; continue }
                current.append(ch)
            } else {
                if ch == "/" && previous == "/" { break }
                if ch == "\"" { inString = true }
                previous = ch
            }
        }
        return out
    }

    func testEveryKeyHasBothLanguages() {
        XCTAssertGreaterThan(L10n.keys.count, 50)
        for key in L10n.keys {
            let p = L10n.pair(key)!
            XCTAssertFalse(p.en.isEmpty, key); XCTAssertFalse(p.ko.isEmpty, key)
            if key != "language.ko" {  // a language's own name, in both
                XCTAssertNil(p.en.range(of: "[가-힣]", options: .regularExpression), "\(key): Hangul in the English text")
            }
            // the same placeholders in both
            func holes(_ s: String) -> Set<String> {
                Set(s.matches(of: /\{\d\}/).map { String($0.output) })
            }
            XCTAssertEqual(holes(p.en), holes(p.ko), key)
        }
    }

    func testDefaultIsEnglishAndKoreanSwitches() {
        XCTAssertEqual(L10n.language, .en)
        XCTAssertEqual(L10n.t("menu.settings"), "Settings…")
        L10n.language = .ko
        XCTAssertEqual(L10n.t("menu.settings"), "설정…")
        XCTAssertEqual(L10n.t("menu.settings", in: .en), "Settings…", "an explicit language wins")
        XCTAssertEqual(L10n.t("menu.modeLine", "x"), "모드: x")
        XCTAssertEqual(LocalizedText("license.line.trial", "3").text(in: .en), "Trial: 3 days left")
    }

    func testNoHangulLiteralOutsideTheTable() throws {
        var found: [String] = []
        for (path, text) in try Self.sources() where !path.hasSuffix("ZonepadCore/Strings.swift") {
            for (i, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("//") || trimmed.hasPrefix("///") { continue }
                for lit in Self.literals(String(line)) where lit.range(of: "[가-힣]", options: .regularExpression) != nil {
                    found.append("\(path):\(i + 1): \(lit)")
                }
            }
        }
        XCTAssertEqual(found, [], "user-facing Korean belongs in Strings.swift")
    }

    func testEveryKeyIsUsed() throws {
        let all = try Self.sources().map(\.text).joined(separator: "\n")
        var unused: [String] = []
        for key in L10n.keys {
            if key.hasPrefix("setting.") { continue }  // registry entries: checked in SettingsRegistryTests
            // the table line itself is one occurrence
            if all.components(separatedBy: "\"\(key)\"").count - 1 < 2 { unused.append(key) }
        }
        XCTAssertEqual(unused.sorted(), [], "keys no code asks for")
    }

    func testEveryRegistryEntryHasKoreanAndNoneIsLeftOver() {
        let ids = Set(SettingsRegistry.entries.map(\.id))
        XCTAssertEqual(Set(L10n.settingKorean.keys), ids, "every registry entry, nothing else")
        for e in SettingsRegistry.entries {
            XCTAssertEqual(e.title, e.englishTitle, e.id); XCTAssertEqual(e.help, e.englishHelp, e.id)
        }
        L10n.language = .ko
        XCTAssertEqual(SettingsRegistry.entry("general.language")?.title, "언어")
        XCTAssertEqual(SettingsRegistry.entry("debug.log_level")?.help, "debug: app log 에 더 많은 줄")
        XCTAssertFalse(SettingsRegistry.manualTable().contains("app log 에"), "the MANUAL table stays English")
    }

    func testLanguageConfig() throws {
        XCTAssertEqual(ZonepadConfiguration.defaults.language, .en)
        XCTAssertEqual(try ConfigurationLoader.parse("[general]\nlanguage = \"ko\"\n").0.language, .ko)
        XCTAssertEqual(try ConfigurationLoader.parse("[general]\nlanguage = \"en\"\n").0.language, .en)
        do {
            _ = try ConfigurationLoader.parse("[general]\nlanguage = \"de\"\n")
            XCTFail("de is not a language")
        } catch {
            XCTAssertEqual(error.line, 2)
            XCTAssertTrue(error.message.contains("general.language"), error.message)
        }
        XCTAssertTrue(ConfigurationLoader.knownKeys.contains("general.language"))
    }

    func testLanguageCLI() throws {
        XCTAssertEqual(try CLIParser.parse(["language", "ko"]).get(), .request(.language(.ko), json: false))
        XCTAssertEqual(try CLIParser.parse(["language", "en"]).get(), .request(.language(.en), json: false))
        XCTAssertEqual(try CLIParser.parse(["language", "status"]).get(), .request(.language(nil), json: false))
        XCTAssertThrowsError(try CLIParser.parse(["language"]).get())
        XCTAssertThrowsError(try CLIParser.parse(["language", "de"]).get())
        XCTAssertTrue(CLIParser.helpText.contains("language <en|ko|status>"))
    }

    func testCoreTextsFollowTheLanguage() {
        XCTAssertEqual(WindowMode.magnet.title, "Magnet")
        XCTAssertEqual(OccupiedPlacement.swapFallback(occupants: 3), "3 pinned windows — placed on top")
        XCTAssertEqual(LicenseState.menuLine(.trial(daysLeft: 2), license: nil), "Trial: 2 days left")
        L10n.language = .ko
        XCTAssertEqual(WindowMode.magnet.title, "마그넷")
        XCTAssertEqual(OccupiedPlacement.swapFallback(occupants: 3), "고정 창 3개 — 겹쳐 배치")
        XCTAssertEqual(LicenseState.menuLine(.trial(daysLeft: 2), license: nil), "체험 2일 남음")
        XCTAssertEqual(LicenseState.plainLine(.trial(daysLeft: 2), license: nil).contains("체험"), false, "doctor stays English")
    }
}
