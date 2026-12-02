import XCTest
@testable import ZonepadCore

final class ZoneAddressTests: XCTestCase {
    func testParseAndFormat() {
        XCTAssertEqual(ZoneAddress.parse("1.3.12"), ZoneAddress(monitor: .index(1), preset: .three, zones: [1,2]))
        XCTAssertEqual(ZoneAddress.parse("0.q.1234")?.monitor, .current)
        XCTAssertEqual(ZoneAddress.parse("2.w.1")?.text, "2.w.1")
        for bad in ["", "1.3", "1.x.1", "a.3.1", "1.3.", "1.3.1x", "1.3.10", "-1.3.1"] { XCTAssertNil(ZoneAddress.parse(bad), bad) }
    }

    func testAddressParsesLettersAndDigits() {
        XCTAssertEqual(ZoneAddress.parse("2.q.1w"), ZoneAddress.parse("2.q.15"))
        XCTAssertEqual(ZoneAddress.parse("2.q.1w")?.zones, [1, 5])
        XCTAssertEqual(ZoneAddress.parse("0.q.QWEasd")?.zones, [4, 5, 6, 7, 8, 9])
        XCTAssertEqual(ZoneAddress.parse("1.3.4")?.zones, [4])
    }
    func testAddressTextUsesGridLetters() {
        let six = DefaultPresets.all[.q]!
        let left = ZoneAddress(monitor: .index(2), preset: .q, zones: [1, 2, 4, 5])
        XCTAssertEqual(left.text(using: six), "2.q.12qw")
        XCTAssertEqual(left.text, "2.q.1245", "callers without a grid keep the digit form")
        XCTAssertEqual(left.text(using: nil), "2.q.1245")
        XCTAssertEqual(ZoneAddress.parse("1.3.14")!.text(using: DefaultPresets.all[.three]!), "1.3.14")
        // reading order (top → bottom, left → right) in a user-written grid
        let old = try! PresetGrid(name: "sixths", rows: ["1 2 5", "3 4 6"])
        XCTAssertEqual(ZoneAddress(monitor: .current, preset: .q, zones: [3, 5]).text(using: old), "0.q.53")
    }
}
