import XCTest
@testable import ZonepadCore

/// spec §25.5 ZP-94: the known tools and the risk rules.
final class KnownConflictsTests: XCTestCase {
    private func tool(_ name: String) -> KnownConflict { KnownConflicts.all.first { $0.name == name }! }

    func testAltTabAndAeroSpaceAreHighAgainstTheDefaultPrefix() {
        var inputs = ConflictInputs()
        inputs.running = [tool("AltTab"), tool("AeroSpace")]
        let f = ConflictCheck.findings(configuration: .defaults, inputs: inputs)
        let prefix = try! KeyChord.parse("alt+tab")
        XCTAssertTrue(f.contains { $0.source == "AltTab" && $0.kind == .k1 && $0.risk == .high && $0.chord == prefix
            && $0.binding == "prefix" && $0.advice == .changeChord })
        XCTAssertTrue(f.contains { $0.source == "AeroSpace" && $0.kind == .k1 && $0.risk == .high && $0.chord == prefix })
        // an auto-tiler moves the same windows with its default settings: high K3 too
        XCTAssertTrue(f.contains { $0.source == "AeroSpace" && $0.kind == .k3 && $0.risk == .high && $0.advice == .oneWindowTool })
    }

    func testAnotherPrefixClearsTheChordClash() {
        var c = ZonepadConfiguration.defaults
        c.prefix = try! .parse("ctrl+alt+z")
        var inputs = ConflictInputs()
        inputs.running = [tool("AltTab")]
        let f = ConflictCheck.findings(configuration: c, inputs: inputs)
        XCTAssertFalse(f.contains { $0.risk == .high })
        XCTAssertEqual(f, [ConflictFinding(source: "AltTab", kind: .k1, risk: .medium, advice: .checkHotkeys)])
    }

    func testMatchByBundleIDOrProcessName() {
        XCTAssertEqual(KnownConflicts.match(bundleID: "com.knollsoft.Rectangle", processName: nil)?.name, "Rectangle")
        XCTAssertEqual(KnownConflicts.match(bundleID: nil, processName: "yabai")?.name, "yabai")
        XCTAssertEqual(KnownConflicts.match(bundleID: nil, processName: "karabiner_console_user_server")?.name,
                       "Karabiner-Elements")
        XCTAssertNil(KnownConflicts.match(bundleID: "com.apple.Safari", processName: "Safari"))
        XCTAssertNil(KnownConflicts.match(bundleID: nil, processName: nil))
    }

    func testEveryToolIsWellFormed() {
        var names = Set<String>(), ids = Set<String>()
        for k in KnownConflicts.all {
            XCTAssertTrue(names.insert(k.name).inserted, "\(k.name) twice")
            XCTAssertFalse(k.kinds.isEmpty, k.name)
            XCTAssertFalse(k.bundleIDs.isEmpty && k.processNames.isEmpty, "\(k.name) cannot be found")
            for id in k.bundleIDs { XCTAssertTrue(ids.insert(id).inserted, "\(id) twice") }
            for f in k.configFiles { XCTAssertTrue(ForeignConfigFile.allCases.contains { $0.name == f }, f) }
        }
        // the §25.5 table: every kind K1–K5 has a tool (K6 = macOS itself)
        for kind in [ConflictKind.k1, .k2, .k3, .k4, .k5] {
            XCTAssertTrue(KnownConflicts.all.contains { $0.kinds.contains(kind) }, kind.rawValue)
        }
    }

    func testRunningToolsWithoutAChordAreMediumByTheirKind() {
        var inputs = ConflictInputs()
        inputs.running = [tool("Rectangle"), tool("Hammerspoon"), tool("1Password"), tool("Hyperkey")]
        let f = ConflictCheck.findings(configuration: .defaults, inputs: inputs)
        XCTAssertEqual(f.map(\.source), ["Rectangle", "Hammerspoon", "1Password", "Hyperkey"])
        XCTAssertEqual(f.map(\.kind), [.k3, .k4, .k5, .k2])
        XCTAssertEqual(f.map(\.advice), [.oneWindowTool, .watchKeys, .secureInput, .checkRemap])
        XCTAssertTrue(f.allSatisfy { $0.risk == .medium && $0.chord == nil })
    }

    func testInstalledOnlyIsInfo() {
        var inputs = ConflictInputs()
        inputs.installed = [tool("Magnet")]
        XCTAssertEqual(ConflictCheck.findings(configuration: .defaults, inputs: inputs),
                       [ConflictFinding(source: "Magnet", kind: .k3, risk: .info, advice: .installedOnly)])
    }

    func testFindingsAreSortedHighFirst() {
        var inputs = ConflictInputs()
        inputs.installed = [tool("Magnet")]
        inputs.running = [tool("Rectangle"), tool("AltTab")]
        let f = ConflictCheck.findings(configuration: .defaults, inputs: inputs)
        XCTAssertEqual(f.map(\.risk), [.high, .medium, .info])
        XCTAssertEqual(ConflictCheck.summary(f), "conflicts: 3 (high 1, medium 1, info 1)")
        XCTAssertEqual(ConflictCheck.summary([]), "conflicts: 0 (high 0, medium 0, info 0)")
    }

    func testLineIsEnglishAndNamesOnlySourceChordAndAdvice() {
        let f = ConflictFinding(source: "AltTab", kind: .k1, risk: .high, chord: try! .parse("alt+tab"), binding: "prefix",
                                advice: .changeChord)
        let line = ConflictCheck.line(f)
        XCTAssertTrue(line.hasPrefix("high   K1  AltTab alt+tab (prefix) — "), line)
        XCTAssertTrue(line.contains("Settings → Keys"), line)
        XCTAssertNil(line.range(of: "\\p{Hangul}", options: .regularExpression))
    }

    func testRiskAndAdviceTextInBothLanguages() {
        for r in ConflictRisk.allCases {
            XCTAssertFalse(r.title(in: .en).isEmpty); XCTAssertNotEqual(r.title(in: .en), r.title(in: .ko))
        }
        for a in ConflictAdvice.allCases {
            XCTAssertNotEqual(a.text("X", in: .en), a.text("X", in: .ko), a.rawValue)
            XCTAssertFalse(a.text("X", in: .en).contains("{0}"), a.rawValue)
        }
        XCTAssertTrue(ConflictAdvice.oneWindowTool.text("yabai", in: .en).contains("yabai"))
    }
}
