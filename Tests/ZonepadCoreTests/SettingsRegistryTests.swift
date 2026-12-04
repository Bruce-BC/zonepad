import XCTest
@testable import ZonepadCore

/// spec §24.4 ZP-88: the settings registry against the parser.
final class SettingsRegistryTests: XCTestCase {
    /// Non-default values per key (each parsed alone); optional chords and keys also try `""` (off).
    static let samples: [String: [SettingValue]] = [
        "prefix": [.text("ctrl+alt+z")],
        "overlay.show_on_prefix": [.bool(false)],
        "wildcard.enabled": [.bool(false)],
        "general.language": [.text("ko")],
        "placement.target_fullscreen": [.text("refuse")],
        "gap": [.double(4), .double(0)],
        "cursor_follows_focus": [.bool(true)],
        "modal_timeout_ms": [.int(5_000)],
        "look.native": [.bool(false)],
        "multi.enabled": [.bool(false)],
        "multi.allow_same_zone": [.bool(true)],
        "multi.visible_cards": [.int(3)],
        "hotswap.enabled": [.bool(false)],
        "hotswap.chord_ms": [.int(80)],
        "hotswap.release_ms": [.int(160)],
        "hotswap.fullscreen_timeout_ms": [.int(5000)],
        "hotswap.fullscreen_revealed": [.text("swap")],
        "hotswap.glow_strength": [.double(0.8)],
        "hotswap.glow_fall_ms": [.int(200)],
        "animation.plate_cover": [.double(0.4)],
        "animation.reveal_fade_ms": [.int(60)],
        "focus_control.prefix": [.text("ctrl+alt+p")],
        "focus.west": [.text("ctrl+alt+h"), .text("")],
        "focus.south": [.text("ctrl+alt+j"), .text("")],
        "focus.north": [.text("ctrl+alt+k"), .text("")],
        "focus.east": [.text("ctrl+alt+l"), .text("")],
        "keys.mode_cycle": [.text("ctrl+alt+m")],
        "keys.confirm": [.text("y")],
        "keys.multi": [.text("m")],
        "keys.order": [.text("u")],
        "keys.split_editor": [.text("v")],
        "keys.session_focus": [.list(["y", "u", "i", "p"])],
        "keys.notice": [.text("n"), .text("")],
        "keys.unlock": [.text("u")],
        "multi.skip_key": [.text("v")],
        "multi.finish_key": [.text("b")],
        "focus_control.labels": [.text("asdf")],
        "reserved": [.list(["ctrl+b"]), .list([])],
        "favorites.list": [.list(["1.3.12", "2.1.1"])],
        "window_mode.default": [.text("magnet"), .text("locked")],
        "pinning.on_occupied": [.text("block"), .text("overlap")],
        "monitors.order": [.text("top-to-bottom"), .text("left-to-right")],
        "animation.mode": [.text("live"), .text("none")],
        "animation.duration_ms": [.int(400), .int(0)],
        "overlay.dim": [.double(0.4)],
        "overlay.label_white": [.double(0.8)],
        "overlay.label_alpha": [.double(0.6)],
        "overlay.outline_width": [.double(1.5)],
        "overlay_delay_ms": [.int(50)],
        "pinning.enabled": [.bool(false)],
        "merge_release_grace_ms": [.int(120)],
        "debug.placement_trace": [.bool(true)],
        "debug.log_level": [.text("debug")],
        "report.issues_repo": [.text("someone/zonepad-issues")],
    ]

    func testRegistryMatchesParserKeys() {
        let registry = SettingsRegistry.entries.flatMap(SettingsRegistry.coveredKeys)
        XCTAssertEqual(registry.count, Set(registry).count, "one entry per key")
        XCTAssertEqual(Set(registry), Set(ConfigurationLoader.knownKeys),
                       "missing in the registry: \(Set(ConfigurationLoader.knownKeys).subtracting(registry).sorted()) · "
                       + "unknown to the parser: \(Set(registry).subtracting(ConfigurationLoader.knownKeys).sorted())")
        // the keys added after the plan was written are there
        for id in ["pinning.on_occupied", "placement.target_fullscreen", "report.issues_repo", "debug.log_level", "keys.notice",
                   "keys.unlock", "keys.mode_cycle", "window_mode.default"] {
            XCTAssertNotNil(SettingsRegistry.entry(id), id)
        }
        XCTAssertNil(SettingsRegistry.entry("window_mode.per_monitor"), "§23.6 ZP-99: one mode for every monitor")
    }

    func testEveryEntryHasATabOrIsAnAlias() {
        for e in SettingsRegistry.entries {
            if case .alias(let of) = e.kind {
                XCTAssertNil(e.tab, e.id)
                XCTAssertNotNil(SettingsRegistry.entry(of)?.tab, "\(e.id) → \(of)")
            } else {
                XCTAssertNotNil(e.tab, e.id)
                XCTAssertFalse(e.title.isEmpty, e.id); XCTAssertFalse(e.help.isEmpty, e.id)
            }
        }
    }

    func testDefaultsAreTheParserDefaults() throws {
        let parsed = try ConfigurationLoader.parse("").0
        for e in SettingsRegistry.entries {
            XCTAssertEqual(e.value(in: parsed), e.defaultValue, e.id)
            XCTAssertNil(e.literal(for: e.defaultValue), "\(e.id): the default removes the line")
        }
    }

    /// settings field → file → parser → the same value; and back to the default removes the line.
    func testEveryFieldRoundTrips() throws {
        for e in SettingsRegistry.entries {
            switch e.kind {
            case .alias, .presetTables: continue
            default: break
            }
            guard let samples = Self.samples[e.id] else { XCTFail("no sample for \(e.id)"); continue }
            for sample in samples {
                XCTAssertNotEqual(sample, e.defaultValue, "\(e.id): a sample must differ from the default")
                guard let literal = e.literal(for: sample) else { XCTFail("\(e.id) \(sample): no literal"); continue }
                let text = ConfigEditor.set("# mine\n", table: e.table, key: e.key, literal: literal)
                let parsed: ZonepadConfiguration
                do { parsed = try ConfigurationLoader.parse(text).0 } catch {
                    XCTFail("\(e.id) = \(literal): \(error.message)"); continue
                }
                XCTAssertEqual(e.value(in: parsed), sample, "\(e.id) = \(literal)")
                let back = ConfigEditor.remove(text, table: e.table, key: e.key)
                XCTAssertEqual(e.value(in: try ConfigurationLoader.parse(back).0), e.defaultValue, e.id)
            }
        }
    }

    func testRangesAndChoicesAreAcceptedByTheParser() throws {
        for e in SettingsRegistry.entries {
            var values: [SettingValue] = []
            switch e.kind {
            case .int(let r, _): values = [.int(r.lowerBound), .int(r.upperBound)]
            case .double(let r, _): values = [.double(r.lowerBound), .double(r.upperBound)]
            case .choice(let c): values = c.map { .text($0) }
            default: continue
            }
            for v in values {
                guard let literal = e.literal(for: v) else { continue }
                let text = ConfigEditor.set("", table: e.table, key: e.key, literal: literal)
                XCTAssertNoThrow(try ConfigurationLoader.parse(text), "\(e.id) = \(literal)")
            }
        }
    }

    func testPresetTablesAndAlias() throws {
        let e = try XCTUnwrap(SettingsRegistry.entry("presets.*"))
        XCTAssertEqual(e.defaultValue, .list([]))
        let text = "[presets.z]\ngrid = [\"1 2\"]\n\n[presets.q]\ngrid = [\"12\", \"qw\"]\n"
        XCTAssertEqual(e.value(in: try ConfigurationLoader.parse(text).0), .list(["q", "z"]))
        XCTAssertEqual(e.value(in: try ConfigurationLoader.parse(ConfigEditor.removeTable(text, table: "presets.z")).0), .list(["q"]))
        let alias = try XCTUnwrap(SettingsRegistry.entry("multi.key"))
        XCTAssertEqual(alias.value(in: try ConfigurationLoader.parse("[multi]\nkey = \"m\"\n").0), .text("m"))
    }

    func testManualTableListsEveryKey() {
        let table = SettingsRegistry.manualTable()
        for e in SettingsRegistry.entries { XCTAssertTrue(table.contains("| `\(e.id)` |"), e.id) }
    }
}

/// §24.4: the MANUAL settings table is the registry's (`ZONEPAD_WRITE_MANUAL=1 swift test --filter ManualSettingsTable`
/// writes it).
final class ManualSettingsTableTests: XCTestCase {
    func testManualTableIsGeneratedFromTheRegistry() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("docs/MANUAL.md")
        let text = try String(contentsOf: url, encoding: .utf8)
        let begin = "<!-- settings-table:begin -->\n", end = "<!-- settings-table:end -->"
        let b = try XCTUnwrap(text.range(of: begin)), e = try XCTUnwrap(text.range(of: end))
        let expected = SettingsRegistry.manualTable() + "\n"
        if ProcessInfo.processInfo.environment["ZONEPAD_WRITE_MANUAL"] == "1" {
            try (String(text[..<b.upperBound]) + expected + String(text[e.lowerBound...])).write(to: url, atomically: true, encoding: .utf8)
            return
        }
        XCTAssertEqual(String(text[b.upperBound..<e.lowerBound]), expected, "run ZONEPAD_WRITE_MANUAL=1 swift test --filter ManualSettingsTable")
    }
}
