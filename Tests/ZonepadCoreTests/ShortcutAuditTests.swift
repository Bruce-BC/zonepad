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
