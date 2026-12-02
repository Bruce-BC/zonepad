import XCTest
@testable import ZonepadCore

final class KeysTests: XCTestCase {
    func testChordParsing() throws {
        XCTAssertEqual(try KeyChord.parse("alt+tab"), KeyChord(modifiers: .option, key: .tab))
        XCTAssertEqual(try KeyChord.parse("ctrl+;"), KeyChord(modifiers: .control, key: .semicolon))
        XCTAssertEqual(try KeyChord.parse("Ctrl+Alt+Space").modifiers, [.control, .option])
        XCTAssertThrowsError(try KeyChord.parse("tab"))
        XCTAssertThrowsError(try KeyChord.parse("alt+nosuchkey"))
    }
    func testPhysicalKeysAreLayoutIndependent() {
        XCTAssertEqual(PresetKey(physicalKey: PhysicalKey(code: 12)), .q)
        XCTAssertEqual(zoneNumber(for: PhysicalKey(code: 23)), 5)
        XCTAssertNil(zoneNumber(for: .digit0))
        XCTAssertEqual(monitorNumber(for: .digit0), 0)
    }
    func testNamesRoundTrip() {
        for n in ["a", "z", "0", "9", "tab", "space", "escape", "return", "delete", ";", "left", "up"] {
            XCTAssertEqual(PhysicalKey(name: n)?.name, n)
        }
        XCTAssertEqual(PhysicalKey(name: "esc"), .escape)
        XCTAssertEqual(PhysicalKey(name: "backspace"), .delete)
    }
    func testPresetKeysRoundTrip() {
        for k in PresetKey.allCases { XCTAssertEqual(PresetKey(physicalKey: k.physicalKey), k) }
    }
    func testDigitMapping() {
        XCTAssertEqual((1...9).compactMap { PhysicalKey(name: String($0)) }.map { zoneNumber(for: $0) }, Array(1...9))
    }
    func testCocoaFlags() {
        XCTAssertEqual(Modifiers(cocoaFlags: 0x80000 | 0x100000), [.option, .command])
    }
    func testChordText() throws {
        XCTAssertEqual(try KeyChord.parse("cmd+ctrl+alt+h").text, "ctrl+alt+cmd+h")
    }
}
