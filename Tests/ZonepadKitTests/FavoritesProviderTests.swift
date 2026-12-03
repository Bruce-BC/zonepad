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
        let l = FavoritesProvider.list(configuration: config(["1.3.1w", "1.3.1", "1.3.9"]), displayCount: 1)
        XCTAssertEqual(l.map { $0.text(using: DefaultPresets.all[.three]) }, ["1.3.1w", "1.3.1"])  // §16.11: 1+w is valid; only the unknown zone drops
    }

    func testCapsAtNine() {
        let texts = ["1.3.1", "1.3.2", "1.3.q", "1.3.w", "1.3.12", "1.3.qw", "1.3.1q", "1.3.2w", "1.3.12qw", "1.q.1", "1.q.2"]
        let l = FavoritesProvider.list(configuration: config(texts), displayCount: 1)
        XCTAssertEqual(l.count, 9)
        XCTAssertEqual(l.last?.text(using: DefaultPresets.all[.three]), "1.3.12qw")
    }
}
