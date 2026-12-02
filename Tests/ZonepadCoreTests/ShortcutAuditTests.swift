import XCTest
@testable import ZonepadCore

final class ShortcutAuditTests: XCTestCase {
    func testAuditFindsReservedAndSystemConflicts() {
        var c = ZonepadConfiguration.defaults
        c.prefix = try! .parse("ctrl+a")
        let sys = SystemShortcut.parse(symbolicHotKeys: ["60": ["enabled": true, "value": ["parameters": [32, 49, 262144]]]])
        XCTAssertEqual(sys, [SystemShortcut(id: 60, chord: try! .parse("ctrl+space"))])
        XCTAssertTrue(ShortcutAudit.conflicts(configuration: c, system: sys).contains { $0.binding == "prefix" && $0.with == "reserved" })
        XCTAssertEqual(ShortcutAudit.conflicts(configuration: .defaults, system: sys), [])
    }

    func testSystemConflictAndPrefixFocusClash() {
        var c = ZonepadConfiguration.defaults
        c.prefix = try! .parse("ctrl+space")
        c.focus[.east] = c.prefix
        let sys = [SystemShortcut(id: 60, chord: c.prefix)]
        let r = ShortcutAudit.conflicts(configuration: c, system: sys)
        XCTAssertTrue(r.contains { $0.binding == "prefix" && $0.with == "macOS #60" })
        XCTAssertTrue(r.contains { $0.binding == "focus.east" && $0.with == "macOS #60" })
        XCTAssertTrue(r.contains { $0.binding == "prefix" && $0.with == "focus.east" })
    }

    func testFocusFocusClashReported() {
        var c = ZonepadConfiguration.defaults
        c.focus[.east] = c.focus[.west]
        let r = ShortcutAudit.conflicts(configuration: c, system: [])
        XCTAssertEqual(r, [ShortcutConflict(binding: "focus.west", chord: c.focus[.west]!, with: "focus.east")])
        XCTAssertEqual(ShortcutAudit.conflicts(configuration: .defaults, system: []), [])
    }

    func testAuditCoversFocusControlPrefix() {  // §17.3: doctor also checks the picker chord
        var c = ZonepadConfiguration.defaults
        let sys = [SystemShortcut(id: 27, chord: c.focusControlPrefix)]
        XCTAssertEqual(ShortcutAudit.conflicts(configuration: c, system: sys),
                       [ShortcutConflict(binding: "focus_control.prefix", chord: c.focusControlPrefix, with: "macOS #27")])
        c.reserved.append(c.focusControlPrefix)
        XCTAssertTrue(ShortcutAudit.conflicts(configuration: c, system: []).contains {
            $0.binding == "focus_control.prefix" && $0.with == "reserved"
        })
    }

    func testParseSkipsNonFiniteAndHugeDoubles() {
        let sys = SystemShortcut.parse(symbolicHotKeys: [
            "1": ["enabled": true, "value": ["parameters": [32, Double.nan, 262144]]],
            "2": ["enabled": true, "value": ["parameters": [32, 49, Double.infinity]]],
            "3": ["enabled": true, "value": ["parameters": [32, 1e300, 262144]]],
            "4": ["enabled": true, "value": ["parameters": [32, 49.5, 262144]]],
            "5": ["enabled": Double.nan, "value": ["parameters": [32, 49, 262144]]],
            "6": ["enabled": true, "value": ["parameters": [32, 49.0, 262144.0]]],
        ])
        XCTAssertEqual(sys, [SystemShortcut(id: 6, chord: try! .parse("ctrl+space"))])
    }

    func testParseLeniencyAndSkips() {
        let sys = SystemShortcut.parse(symbolicHotKeys: [
            "1": ["enabled": 1, "value": ["parameters": [NSNumber(value: 65535), NSNumber(value: 65535), 0]]],
            "2": ["enabled": false, "value": ["parameters": [32, 49, 262144]]],
            "3": ["enabled": 1, "value": ["parameters": [NSNumber(value: 32), NSNumber(value: 49), NSNumber(value: 1048576)]]],
            "x": ["enabled": true, "value": ["parameters": [32, 49, 262144]]],
        ])
        XCTAssertEqual(sys, [SystemShortcut(id: 3, chord: try! .parse("cmd+space"))])
    }
}
