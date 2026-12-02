import XCTest
@testable import ZonepadCore

final class ZoneAddressTests: XCTestCase {
    func testParseAndFormat() {
        XCTAssertEqual(ZoneAddress.parse("1.3.12"), ZoneAddress(monitor: .index(1), preset: .three, zones: [1,2]))
        XCTAssertEqual(ZoneAddress.parse("0.q.1234")?.monitor, .current)
        XCTAssertEqual(ZoneAddress.parse("2.w.1")?.text, "2.w.1")
        for bad in ["", "1.3", "1.x.1", "a.3.1", "1.3.", "1.3.1a", "-1.3.1"] { XCTAssertNil(ZoneAddress.parse(bad), bad) }
    }
}
