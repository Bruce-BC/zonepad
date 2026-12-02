import CoreGraphics
import XCTest
import ZonepadCore
@testable import ZonepadKit

final class CoordinateTests: XCTestCase {
    func testCocoaToAXCoordinates() {
        XCTAssertEqual(Coordinates.axRect(fromCocoa: CGRect(x: 0, y: 0, width: 1920, height: 1055), primaryHeight: 1080),
                       Rect(x: 0, y: 25, width: 1920, height: 1055))
    }

    func testDisplayAboveAndLeftOfPrimary() {
        // a 1920x1080 display placed above-left of a 1080-high primary: cocoa y = 1080 → AX y = -1080
        XCTAssertEqual(Coordinates.axRect(fromCocoa: CGRect(x: -1920, y: 1080, width: 1920, height: 1080), primaryHeight: 1080),
                       Rect(x: -1920, y: -1080, width: 1920, height: 1080))
    }

    func testRoundTrip() {
        let ax = Rect(x: 1920, y: 25, width: 1512, height: 957)
        let cocoa = Coordinates.cocoaRect(fromAX: ax, primaryHeight: 1080)
        XCTAssertEqual(Coordinates.axRect(fromCocoa: cocoa, primaryHeight: 1080), ax)
    }
}
