import XCTest
import ZonepadCore
@testable import ZonepadKit

final class FavoritesProviderTests: XCTestCase {
    func config(_ texts: [String]) -> ZonepadConfiguration {
        var c = ZonepadConfiguration.defaults
        c.favorites = texts.map { ZoneAddress.parse($0)! }
        return c
    }

    func testConfigListDeduped() {
        let l = FavoritesProvider.list(configuration: config(["1.3.12", "2.q.1", "1.3.21", "1.3.12"]), displayCount: 3)
        XCTAssertEqual(l.map(\.text), ["1.3.12", "2.q.1"])
    }

    func testDropsUnreachableMonitor() {
        let l = FavoritesProvider.list(configuration: config(["3.3.1", "2.3.1", "1.3.1"]), displayCount: 2)
        XCTAssertEqual(l.map(\.text), ["2.3.1", "1.3.1"])
    }

    func testDropsNonRectangleAndUnknownZones() {
        let l = FavoritesProvider.list(configuration: config(["1.3.14", "1.3.1", "1.3.9"]), displayCount: 1)
        XCTAssertEqual(l.map(\.text), ["1.3.14", "1.3.1"])  // §16.11: 1+4 is valid now; only the unknown zone drops
    }

    func testCapsAtNine() {
        let texts = ["1.3.1", "1.3.2", "1.3.3", "1.3.4", "1.3.12", "1.3.34", "1.3.13", "1.3.24", "1.3.1234", "1.q.1", "1.q.2"]
        let l = FavoritesProvider.list(configuration: config(texts), displayCount: 1)
        XCTAssertEqual(l.count, 9)
        XCTAssertEqual(l.last?.text, "1.3.1234")
    }
}
