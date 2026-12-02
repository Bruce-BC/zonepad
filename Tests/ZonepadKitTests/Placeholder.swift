import XCTest
@testable import ZonepadKit

final class PlaceholderTests: XCTestCase {
    func testVersion() { XCTAssertEqual(ZonepadKitVersion.value, "0.1.0") }
}
