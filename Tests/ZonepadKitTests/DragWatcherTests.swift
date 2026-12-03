import XCTest
import ZonepadCore
@testable import ZonepadKit

/// spec §23.2: a fake mouse event stream → drag begin / move / end per window; clicks are not drags.
final class DragWatcherTests: XCTestCase {
    var events: [String] = []
    var window = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300))
    var watcher: DragWatcher!

    override func setUp() {
        watcher = DragWatcher(windowAt: { [unowned self] p in
            self.window.frame!.contains(x: p.x, y: p.y) ? DragWindow(window: self.window, startFrame: self.window.frame!) : nil
        }, emit: { [unowned self] e in
            switch e {
            case .began(let w): self.events.append("began \(Int(w.startFrame.x))")
            case .moved(_, let c): self.events.append("moved \(Int(c.x))")
            case .ended(_, let c, let shift): self.events.append("ended \(Int(c.x))\(shift ? " shift" : "")")
            }
        })
    }

    func testClickIsNoDrag() {
        watcher.handle(.down(Point(x: 200, y: 110), at: 0))
        watcher.handle(.dragged(Point(x: 201, y: 110), at: 50))
        watcher.handle(.up(Point(x: 201, y: 110), shift: false, at: 80))
        XCTAssertEqual(events, [])
    }

    func testDragBeginsOnceTheWindowMoves() {
        watcher.handle(.down(Point(x: 200, y: 110), at: 0))
        window.frame = Rect(x: 150, y: 100, width: 400, height: 300)
        watcher.handle(.dragged(Point(x: 250, y: 110), at: 10))  // inside the 40 ms read interval: no AX read yet
        XCTAssertEqual(events, [])
        watcher.handle(.dragged(Point(x: 260, y: 110), at: 45))
        watcher.handle(.dragged(Point(x: 300, y: 110), at: 60))
        watcher.handle(.up(Point(x: 300, y: 110), shift: true, at: 90))
        XCTAssertEqual(events, ["began 100", "moved 260", "moved 300", "ended 300 shift"])
        XCTAssertNil(watcher.pressedWindow)
    }

    func testQuickFlickSeenAtRelease() {
        watcher.handle(.down(Point(x: 200, y: 110), at: 0))
        window.frame = Rect(x: 600, y: 100, width: 400, height: 300)
        watcher.handle(.up(Point(x: 700, y: 110), shift: false, at: 20))
        XCTAssertEqual(events, ["began 100", "ended 700"])
    }

    func testPressOutsideAWatchedWindowIsIgnored() {
        watcher.handle(.down(Point(x: 900, y: 900), at: 0))
        window.frame = Rect(x: 600, y: 100, width: 400, height: 300)
        watcher.handle(.dragged(Point(x: 950, y: 900), at: 100))
        watcher.handle(.up(Point(x: 950, y: 900), shift: false, at: 200))
        XCTAssertEqual(events, [])
    }

    func testAXChangeBeginsAtOnce() {
        watcher.handle(.down(Point(x: 200, y: 110), at: 0))
        window.frame = Rect(x: 100, y: 100, width: 500, height: 300)  // resized by its edge
        watcher.windowChanged(window)
        XCTAssertEqual(events, ["began 100", "moved 200"])
        XCTAssertNotNil(watcher.dragging)
    }

    func testLostReleaseEndsTheDragAtTheNextPress() {
        watcher.handle(.down(Point(x: 200, y: 110), at: 0))
        window.frame = Rect(x: 150, y: 100, width: 400, height: 300)
        watcher.handle(.dragged(Point(x: 250, y: 110), at: 50))
        watcher.handle(.down(Point(x: 9000, y: 9000), at: 500))
        XCTAssertEqual(events, ["began 100", "moved 250", "ended 9000"])
    }

    func testTwoDragsTwoWindows() {
        let other = FakeWindow(frame: Rect(x: 1000, y: 100, width: 400, height: 300))
        watcher.windowAt = { [unowned self] p in
            for w in [self.window, other] where w.frame!.contains(x: p.x, y: p.y) { return DragWindow(window: w, startFrame: w.frame!) }
            return nil
        }
        watcher.handle(.down(Point(x: 200, y: 110), at: 0))
        window.frame = Rect(x: 150, y: 100, width: 400, height: 300)
        watcher.handle(.up(Point(x: 250, y: 110), shift: false, at: 50))
        watcher.handle(.down(Point(x: 1100, y: 110), at: 100))
        other.frame = Rect(x: 900, y: 100, width: 400, height: 300)
        watcher.handle(.up(Point(x: 1000, y: 110), shift: false, at: 150))
        XCTAssertEqual(events, ["began 100", "ended 250", "began 1000", "ended 1000"])
    }

    func testTapEventConversion() {
        XCTAssertEqual(EventTapController.mouseInput(type: .leftMouseDown, x: 1, y: 2, flags: [], at: 5), .down(Point(x: 1, y: 2), at: 5))
        XCTAssertEqual(EventTapController.mouseInput(type: .leftMouseDragged, x: 1, y: 2, flags: [], at: 5),
                       .dragged(Point(x: 1, y: 2), at: 5))
        XCTAssertEqual(EventTapController.mouseInput(type: .leftMouseUp, x: 1, y: 2, flags: .maskShift, at: 5),
                       .up(Point(x: 1, y: 2), shift: true, at: 5))
        XCTAssertNil(EventTapController.mouseInput(type: .rightMouseDown, x: 1, y: 2, flags: [], at: 5))
    }
}
