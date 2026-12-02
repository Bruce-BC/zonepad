import XCTest
@testable import ZonepadCore

/// spec §16.17 / §16.18 / §20.1: configuration and ordering parts of Task 8 (part of ConfigurationTests and
/// MonitorsTests; own file for readability).
extension ConfigurationTests {
    func parseError(_ text: String) -> ConfigError? {
        do { _ = try ConfigurationLoader.parse(text); return nil } catch { return error }
    }

    func testCustomSlotsInConfigToml() throws {
        let (c, warnings) = try ConfigurationLoader.parse("[presets.z]\ngrid = [\"1 2\"]\n[presets.c]\nname = \"wide\"\ngrid = [\"1 1 2\"]\n")
        XCTAssertEqual(warnings, [])
        XCTAssertEqual(c.presets[.z]?.name, "z")
        XCTAssertEqual(c.presets[.c]?.name, "wide")
        XCTAssertNil(c.presets[.x])
        XCTAssertEqual(c.presetsInConfigFile, [.z, .c])
        XCTAssertNil(ZonepadConfiguration.defaults.presets[.z], "z x c are empty by default")
    }

    func testMonitorOrderModes() throws {
        func order(_ v: String) throws -> ZonepadConfiguration { try ConfigurationLoader.parse("[monitors]\norder = \(v)\n").0 }
        XCTAssertEqual(try order("\"left-to-right\"").monitorOrder, .leftToRight)
        XCTAssertEqual(try order("\"top-to-bottom\"").monitorOrder, .topToBottom)
        XCTAssertEqual(try order("\"custom\"").monitorOrder, .leftToRight, "custom = the editor's order, none saved yet")
        XCTAssertFalse(try order("\"custom\"").monitorOrderInConfigFile)
        XCTAssertEqual(try order("[\"U1\"]").monitorOrder, .uuids(["U1"]))
        // review round 1 ruling: config.toml wins — any explicit order other than "custom" locks the editor out
        XCTAssertTrue(try order("[\"U1\"]").monitorOrderInConfigFile)
        XCTAssertTrue(try order("\"top-to-bottom\"").monitorOrderInConfigFile, "explicit top-to-bottom locks")
        XCTAssertTrue(try order("\"left-to-right\"").monitorOrderInConfigFile, "explicit left-to-right locks")
        XCTAssertFalse(try ConfigurationLoader.parse("gap = 2\n").0.monitorOrderInConfigFile, "unset = editor free")
        XCTAssertEqual(parseError("[monitors]\norder = \"diagonal\"\n")?.line, 2)
    }

    // §20.1: `[keys] order` / `split_editor` clash on their screen → ConfigError with the line
    func testEditorKeyClashesWithACustomSlot() {
        let e = parseError("gap = 1\n[keys]\nsplit_editor = \"z\"\n")
        XCTAssertEqual(e?.line, 3)
        XCTAssertTrue(e?.message.contains("preset screen") == true, e?.message ?? "")
    }

    func testConfirmKeyClashOnTheEditorScreens() {
        let split = parseError("[keys]\nconfirm = \"]\"\n")
        XCTAssertEqual(split?.line, 2)
        XCTAssertTrue(split?.message.contains("split editor") == true, split?.message ?? "")
        let order = parseError("[keys]\nconfirm = \"z\"\n")  // z = preset z and the order editor's undo
        XCTAssertEqual(order?.line, 2)
    }

    func testBracketKeyNames() {
        XCTAssertEqual(PhysicalKey(name: "["), .leftBracket)
        XCTAssertEqual(PhysicalKey(name: "]"), .rightBracket)
        XCTAssertEqual(PhysicalKey.leftBracket.name, "[")
        XCTAssertEqual(PresetKey(physicalKey: .z), .z)
        XCTAssertEqual(PresetKey.c.physicalKey, .c)
    }
}

extension MonitorsTests {
    func testTopToBottom() {  // top-to-bottom
        let below = DisplayInfo(id: "U", frame: Rect(x: 500, y: 1080, width: 1920, height: 1080),
                                visibleFrame: Rect(x: 500, y: 1080, width: 1920, height: 1080))
        XCTAssertEqual(MonitorOrdering.ordered([below, builtin, mid, left], order: .topToBottom).map(\.id), ["L", "M", "B", "U"])
        // equal top → left first
        let a = DisplayInfo(id: "A", frame: Rect(x: 100, y: 0, width: 10, height: 10), visibleFrame: Rect(x: 100, y: 0, width: 10, height: 10))
        let b = DisplayInfo(id: "Bb", frame: Rect(x: 0, y: 0, width: 10, height: 10), visibleFrame: Rect(x: 0, y: 0, width: 10, height: 10))
        XCTAssertEqual(MonitorOrdering.ordered([a, b], order: .topToBottom).map(\.id), ["Bb", "A"])
    }

    func testCustomOrderWithANewMonitor() {  // 새 모니터: after the list, left to right
        XCTAssertEqual(MonitorOrdering.ordered([builtin, mid, left], order: .uuids(["M", "L"])).map(\.id), ["M", "L", "B"])
    }

    func testCustomOrderWithAMissingMonitor() {  // 빠진 모니터: skipped, the numbers close up
        XCTAssertEqual(MonitorOrdering.ordered([builtin, left], order: .uuids(["B", "M", "L"])).map(\.id), ["B", "L"])
    }
}
