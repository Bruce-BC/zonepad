import XCTest
@testable import ZonepadCore

/// spec §25.4 ZP-93 helper: `zonepad debug qc-windows` — what each test window should end with, and the verdict.
final class QCCheckTests: XCTestCase {
    let target = Rect(x: 0, y: 25, width: 720, height: 437)

    func testParseKinds() {
        XCTAssertEqual(QCCheck.parseKinds("free,cells"), [.free, .cells])
        XCTAssertEqual(QCCheck.parseKinds("min, async ,min"), [.minSize, .async])
        XCTAssertNil(QCCheck.parseKinds("free,bogus"))
        XCTAssertNil(QCCheck.parseKinds(""))
        XCTAssertNil(QCCheck.parseKinds("free,,cells"))
    }

    func testExpectedFrames() {
        XCTAssertEqual(QCCheck.expected(.free, target: target, size: (500, 400)), target)
        XCTAssertEqual(QCCheck.expected(.async, target: target, size: (500, 400)), target)
        XCTAssertEqual(QCCheck.expected(.fixed, target: target, size: (500, 400)), Rect(x: 0, y: 25, width: 500, height: 400))
        let min = (width: 900.0, height: 700.0)
        XCTAssertEqual(QCCheck.expected(.minSize, target: target, size: (500, 400), minSize: min),
                       Rect(x: 0, y: 25, width: 900, height: 700))
        let big = Rect(x: 0, y: 25, width: 1440, height: 875)
        XCTAssertEqual(QCCheck.expected(.minSize, target: big, size: (500, 400), minSize: min), big)
    }

    func testJudgeTolerances() {
        let ok = QCCheck.judge(.free, address: "0.3.1", target: target, expected: target,
                               actual: Rect(x: 1, y: 26, width: 722, height: 435))
        XCTAssertTrue(ok.passed); XCTAssertEqual(ok.note, "ok")
        let off = QCCheck.judge(.free, address: "0.3.1", target: target, expected: target,
                                actual: Rect(x: 5, y: 25, width: 720, height: 430))
        XCTAssertFalse(off.passed); XCTAssertEqual(off.note, "off: origin + size")
        // a terminal sizes in cells: one cell of slack, the origin still within 2 px
        let cells = QCCheck.judge(.cells, address: "0.3.1", target: target, expected: target,
                                  actual: Rect(x: 0, y: 25, width: 711, height: 420))
        XCTAssertTrue(cells.passed)
        XCTAssertFalse(QCCheck.judge(.cells, address: "0.3.1", target: target, expected: target,
                                     actual: Rect(x: 0, y: 25, width: 700, height: 437)).passed)
        let gone = QCCheck.judge(.async, address: "0.3.1", target: target, expected: target, actual: nil)
        XCTAssertFalse(gone.passed); XCTAssertEqual(gone.note, "window gone")
    }

    func testReport() {
        let a = QCCheck.judge(.free, address: "0.3.1", target: target, expected: target, actual: target)
        let b = QCCheck.judge(.fixed, address: "0.3.w", target: target, expected: target, actual: nil)
        let text = QCCheck.report([a, b])
        XCTAssertEqual(text.split(separator: "\n").count, 3)
        XCTAssertTrue(text.hasPrefix("pass free  0.3.1   target 0,25 720x437 actual 0,25 720x437 ok"), text)
        XCTAssertTrue(text.contains("FAIL fixed 0.3.w   target 0,25 720x437 actual - window gone"), text)
        XCTAssertTrue(text.hasSuffix("qc-windows: 1/2 passed"))
    }

    func testAddressesAreValid() {
        for a in QCCheck.addresses { XCTAssertNotNil(ZoneAddress.parse(a), a) }
    }
}
