import XCTest
import ZonepadCore
@testable import ZonepadKit

final class CommandHandlerTests: XCTestCase {
    func testHandlerPlaceUsesSameEngine() {
        let r = Rig(); let w = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300))
        r.ax.focused = w
        let res = r.handler().handle(.place(address: "2.3.12", app: nil))
        XCTAssertTrue(res.ok, res.message)
        XCTAssertEqual(w.frame, r.expected("2.3.12"))
    }

    func testHandlerPlaceByAppName() {
        let r = Rig()
        let focused = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300))
        let app = FakeWindow(frame: Rect(x: 200, y: 200, width: 400, height: 300))
        r.ax.focused = focused; r.ax.apps["Safari"] = app
        XCTAssertTrue(r.handler().handle(.place(address: "2.1.1", app: "Safari")).ok)
        XCTAssertEqual(app.setFrameCalls.count, 1)
        XCTAssertFalse(focused.touched)
        XCTAssertFalse(r.handler().handle(.place(address: "2.1.1", app: "Nope")).ok)
    }

    func testHandlerBadAddress() {
        let r = Rig()
        let res = r.handler().handle(.place(address: "x", app: nil))
        XCTAssertFalse(res.ok)
        XCTAssertTrue(res.message.hasPrefix("invalid address: "), res.message)
    }

    func testHandlerListMonitorsJSON() throws {
        let r = Rig()
        let res = r.handler().handle(.list(.monitors))
        XCTAssertTrue(res.ok)
        let arr = try JSONSerialization.jsonObject(with: Data(res.json!.utf8)) as! [[String: Any]]
        XCTAssertEqual(arr.map { $0["index"] as! Int }, [1, 2, 3])
    }

    func testHandlerListTextHasOneLinePerItem() {
        let r = Rig()
        let mon = r.handler().handle(.list(.monitors))
        let lines = mon.message.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.first, "monitors")
        XCTAssertEqual(lines.count, 1 + 3, mon.message)
        XCTAssertTrue(lines.dropFirst().first?.hasPrefix("1  ") ?? false, mon.message)
        let pre = r.handler().handle(.list(.presets)).message.split(separator: "\n").map(String.init)
        XCTAssertEqual(pre.first, "presets")
        XCTAssertEqual(pre.count, 1 + 9, pre.joined(separator: "\n"))
        XCTAssertTrue(pre.contains { $0.hasPrefix("q  ") && $0.contains("2 rows × 3 columns") }, pre.joined(separator: "\n"))
        r.ax.windows = []
        r.ax.add(id: 7, app: "Safari", FakeWindow(frame: Rect(x: 10, y: 20, width: 300, height: 200)))
        let win = r.handler().handle(.list(.windows)).message.split(separator: "\n").map(String.init)
        XCTAssertEqual(win, ["windows", "7  Safari — t7  300x200 at 10,20"])
    }

    func testHandlerListEncodeErrorIsReportedNotEmpty() {
        let r = Rig()
        let bad = Rect(x: .nan, y: 0, width: 100, height: 100)  // JSONEncoder refuses non-finite numbers
        r.disp.list = [DisplayInfo(id: "N", frame: bad, visibleFrame: bad)]
        let res = r.handler().handle(.list(.monitors))
        XCTAssertFalse(res.ok, "an encode failure is not an empty list")
        XCTAssertNil(res.json)
        XCTAssertTrue(res.message.contains("cannot encode"), res.message)
    }

    func testHandlerWithoutPermissionFailsClearly() {
        let r = Rig(); r.ax.trusted = false
        for req: ZonepadRequest in [.place(address: "1.1.1", app: nil), .focusDirection(.west), .focusMonitor(1), .list(.windows)] {
            let res = r.handler().handle(req)
            XCTAssertFalse(res.ok); XCTAssertTrue(res.message.contains("Accessibility"), res.message)
        }
        XCTAssertTrue(r.handler().handle(.list(.presets)).ok)
    }

    func testHandlerFocusAndReloadQuit() {
        let r = Rig()
        let m = FakeWindow(frame: Rect(x: 800, y: 300, width: 400, height: 300))
        let l = FakeWindow(frame: Rect(x: -1000, y: 300, width: 400, height: 300))
        r.ax.add(id: 1, m); r.ax.add(id: 2, l); r.ax.focused = m
        var quit = false
        let h = CommandHandler(service: r.service, reload: { ZonepadResponse(ok: true, message: "reloaded") },
                               doctor: { ZonepadResponse(ok: true, message: "d") }, quit: { quit = true })
        XCTAssertTrue(h.handle(.focusDirection(.west)).ok)
        XCTAssertTrue(h.handle(.focusMonitor(1)).ok)
        XCTAssertEqual(h.handle(.reload).message, "reloaded")
        XCTAssertTrue(h.handle(.quit).ok); XCTAssertTrue(quit)
        XCTAssertFalse(h.handle(.focusDirection(.north)).ok)
    }
}
