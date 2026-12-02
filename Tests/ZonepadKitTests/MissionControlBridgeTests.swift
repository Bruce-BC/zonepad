import XCTest
import ZonepadCore
@testable import ZonepadKit

/// A fake Dock AX element (spec §20.2 spike S-MC shape): role, identifier, title, frame, children, AXPress.
final class FakeMCNode: MCAXNode {
    var role: String?
    var identifier: String?
    var title: String?
    var frame: Rect?
    var children: [MCAXNode]
    var pressResult = true
    var presses = 0
    /// Runs inside `press()` (e.g. Mission Control closing as the real one does after AXPress).
    var onPress: (() -> Void)?
    init(_ role: String?, id: String? = nil, title: String? = nil, frame: Rect? = nil, _ children: [MCAXNode] = []) {
        self.role = role; self.identifier = id; self.title = title; self.frame = frame; self.children = children
    }
    func press() -> Bool { presses += 1; onPress?(); return pressResult }
}

/// Builds the Dock AX tree the spike recorded: the Dock's icon list, then per display `mc.display` → the Space bar
/// (`mc.spaces` → `mc.spaces.list` with one large pressable button per Space, an add-desktop button) and
/// `mc.windows` with the window thumbnails as `AXButton`s.
enum FakeDockTree {
    static func closed() -> FakeMCNode {
        FakeMCNode("AXApplication", [dockList()])
    }

    static func open(_ displays: [(display: Rect, thumbnails: [FakeMCNode])]) -> FakeMCNode {
        FakeMCNode("AXApplication", [dockList()] + displays.map { entry in
            FakeMCNode("AXGroup", id: "mc.display", frame: entry.display, [
                FakeMCNode("AXGroup", id: "mc.spaces", [
                    FakeMCNode("AXList", id: "mc.spaces.list", (0..<2).map { i in
                        FakeMCNode("AXButton", title: "Desktop \(i + 1)", frame: spaceFrame(entry.display, i))
                    }),
                    FakeMCNode("AXButton", title: "add desktop", frame: Rect(x: entry.display.maxX - 60, y: entry.display.y + 10,
                                                                           width: 50, height: 50)),
                ]),
                FakeMCNode("AXGroup", id: "mc.windows", entry.thumbnails),
            ])
        })
    }

    /// Space buttons are large and pressable: a size or action heuristic would take them for thumbnails.
    static func spaceFrame(_ display: Rect, _ i: Int) -> Rect {
        Rect(x: display.x + 40 + Double(i) * 260, y: display.y + 10, width: 240, height: 140)
    }

    static func thumb(_ frame: Rect, title: String? = nil) -> FakeMCNode {
        FakeMCNode("AXButton", title: title, frame: frame)
    }

    private static func dockList() -> FakeMCNode {
        FakeMCNode("AXList", [FakeMCNode("AXDockItem", title: "Finder", frame: Rect(x: 800, y: 1020, width: 60, height: 60))])
    }
}

/// spec §20.2 ZP-57 stage A: reading thumbnails from the Dock AX tree, waiting for them to settle, AXPress and
/// close, and mapping thumbnails to listed windows (fake AX tree; the real one only on the device).
final class MissionControlBridgeTests: XCTestCase {
    let mid = FakeDisplays.mid.frame
    let left = FakeDisplays.left.frame

    /// A bridge on a fake clock: `sleep` advances `t`; `tree(poll)` gives the tree for each read.
    final class Rig {
        var t = 0.0
        var reads = 0
        var toggles = 0
        var toggleResult = true
        var sleeps: [Double] = []
        var tree: (Int) -> FakeMCNode = { _ in FakeDockTree.closed() }
        lazy var bridge = MissionControlBridge(
            root: { [unowned self] in self.reads += 1; return self.tree(self.reads) },
            toggle: { [unowned self] in self.toggles += 1; return self.toggleResult },
            sleep: { [unowned self] s in self.sleeps.append(s); self.t += s },
            now: { [unowned self] in self.t })
    }

    func testReadsThumbnailsUnderEachDisplaysWindowsGroup() {
        let a = FakeDockTree.thumb(Rect(x: 200, y: 150, width: 500, height: 400), title: "t1")
        let b = FakeDockTree.thumb(Rect(x: 800, y: 500, width: 500, height: 400))
        let c = FakeDockTree.thumb(Rect(x: -1700, y: 100, width: 500, height: 400), title: "t3")
        let tree = FakeDockTree.open([(mid, [b, a]), (left, [c])])
        let list = MissionControlTree.thumbnails(tree)
        XCTAssertEqual(list.map(\.frame), [b.frame!, a.frame!, c.frame!], "AX order, display by display")
        XCTAssertEqual(list.map(\.title), [nil, "t1", "t3"])
        XCTAssertTrue(list[1].element === a)
        XCTAssertTrue(list.allSatisfy { $0.pid == nil }, "the Dock does not expose the owning process")
        XCTAssertTrue(MissionControlTree.isOpen(tree))
        XCTAssertFalse(MissionControlTree.isOpen(FakeDockTree.closed()))
        XCTAssertEqual(MissionControlTree.thumbnails(FakeDockTree.closed()).count, 0)
    }

    func testSpaceButtonsAreNeverThumbnails() {
        let a = FakeDockTree.thumb(Rect(x: 200, y: 300, width: 500, height: 400))
        let tree = FakeDockTree.open([(mid, [a]), (left, [])])
        let list = MissionControlTree.thumbnails(tree)
        XCTAssertEqual(list.map(\.frame), [a.frame!], "only the children of mc.windows")
        // a thumbnail-shaped button inside the Space list is still a Space
        let spaces = FakeMCNode("AXList", id: "mc.spaces.list", [FakeDockTree.thumb(Rect(x: 0, y: 0, width: 900, height: 600))])
        let odd = FakeMCNode("AXApplication", [FakeMCNode("AXGroup", id: "mc.display", frame: mid, [
            FakeMCNode("AXGroup", id: "mc.windows", [spaces, a]),
        ])])
        XCTAssertEqual(MissionControlTree.thumbnails(odd).map(\.frame), [a.frame!])
        // a zero-sized or frameless button is no thumbnail
        let ghost = FakeMCNode("AXApplication", [FakeMCNode("AXGroup", id: "mc.display", frame: mid, [
            FakeMCNode("AXGroup", id: "mc.windows", [FakeMCNode("AXButton"), FakeDockTree.thumb(Rect(x: 1, y: 1, width: 0, height: 9)), a]),
        ])])
        XCTAssertEqual(MissionControlTree.thumbnails(ghost).map(\.frame), [a.frame!])
    }

    func testThumbnailsWaitUntilFramesSettle() {
        let rig = Rig()
        // reads 1–2: closed, 3–4: opening (the thumbnails still grow), 5–6: settled
        rig.tree = { n in
            switch n {
            case ...2: return FakeDockTree.closed()
            case 3...4: return FakeDockTree.open([(self.mid, [FakeDockTree.thumb(Rect(x: 100, y: 100, width: 100 * Double(n), height: 80 * Double(n)))])])
            default: return FakeDockTree.open([(self.mid, [FakeDockTree.thumb(Rect(x: 200, y: 150, width: 500, height: 400))])])
            }
        }
        let list = rig.bridge.thumbnails(timeout: 0.6)
        XCTAssertEqual(list?.map(\.frame), [Rect(x: 200, y: 150, width: 500, height: 400)])
        XCTAssertEqual(rig.reads, 6, "two equal reads in a row")
        XCTAssertEqual(rig.sleeps, Array(repeating: MissionControlBridge.pollInterval, count: 5))
    }

    func testThumbnailsTimeOutWhenNothingSettles() {
        let rig = Rig()
        rig.tree = { n in FakeDockTree.open([(self.mid, [FakeDockTree.thumb(Rect(x: 10 * Double(n), y: 0, width: 500, height: 400))])]) }
        XCTAssertNil(rig.bridge.thumbnails(timeout: 0.6))
        XCTAssertLessThanOrEqual(rig.t, 0.6 + 1e-9, "never waits past the timeout")
        XCTAssertGreaterThanOrEqual(rig.t, 0.55)
        // open but empty (no window on any display) is no settled list either
        let empty = Rig()
        empty.tree = { _ in FakeDockTree.open([(self.mid, [])]) }
        XCTAssertNil(empty.bridge.thumbnails(timeout: 0.6))
        // never opened
        let closed = Rig()
        XCTAssertNil(closed.bridge.thumbnails(timeout: 0.6))
    }

    func testOpenAndCloseToggleOnlyWhenNeeded() {
        let rig = Rig()
        var open = false
        rig.tree = { _ in open ? FakeDockTree.open([(self.mid, [])]) : FakeDockTree.closed() }
        XCTAssertTrue(rig.bridge.open())
        XCTAssertEqual(rig.toggles, 1, "closed → Mission Control.app opens it")
        open = true
        rig.bridge.close()
        XCTAssertEqual(rig.toggles, 2, "open → the same app closes it (toggle)")
        open = false
        // already closed (e.g. by AXPress): toggling again would reopen Mission Control
        XCTAssertTrue(rig.bridge.open())
        rig.bridge.close()
        XCTAssertEqual(rig.toggles, 3, "open toggled, close did not")
        // close without an open is a no-op even if Mission Control is up (the user opened it)
        open = true
        rig.bridge.close()
        XCTAssertEqual(rig.toggles, 3)
        // Mission Control already up when zonepad opens it: no toggle (it would close it)
        XCTAssertTrue(rig.bridge.open())
        XCTAssertEqual(rig.toggles, 3)
        rig.bridge.close()
        XCTAssertEqual(rig.toggles, 4)
        // the app cannot be opened
        open = false
        rig.toggleResult = false
        XCTAssertFalse(rig.bridge.open())
    }

    func testPressWaitsForMissionControlToClose() {
        let rig = Rig()
        var open = false
        let a = FakeDockTree.thumb(Rect(x: 200, y: 150, width: 500, height: 400))
        rig.tree = { _ in open ? FakeDockTree.open([(self.mid, [a])]) : FakeDockTree.closed() }
        XCTAssertTrue(rig.bridge.open())
        XCTAssertEqual(rig.toggles, 1)
        open = true
        let thumb = MissionControlTree.thumbnails(rig.tree(0))[0]
        var readsAtPress = 0
        a.onPress = { readsAtPress = rig.reads }
        // Mission Control takes two polls to go away after the press
        rig.tree = { n in n <= readsAtPress + 2 ? FakeDockTree.open([(self.mid, [a])]) : FakeDockTree.closed() }
        XCTAssertTrue(rig.bridge.press(thumb))
        XCTAssertEqual(a.presses, 1)
        XCTAssertEqual(rig.reads, readsAtPress + 3, "returns once Mission Control is gone")
        rig.bridge.close()
        XCTAssertEqual(rig.toggles, 1, "nothing to close after a press")
        // a refused press returns at once, Mission Control stays for the caller to close
        let b = FakeDockTree.thumb(Rect(x: 0, y: 0, width: 500, height: 400))
        b.pressResult = false
        open = true
        rig.tree = { _ in open ? FakeDockTree.open([(self.mid, [b])]) : FakeDockTree.closed() }
        XCTAssertTrue(rig.bridge.open())
        let sleepsBefore = rig.sleeps.count
        XCTAssertFalse(rig.bridge.press(MissionControlTree.thumbnails(rig.tree(0))[0]))
        XCTAssertEqual(rig.sleeps.count, sleepsBefore)
        rig.bridge.close()
        XCTAssertEqual(rig.toggles, 2, "open did not toggle (already up); close toggles it away")
        // press accepted but Mission Control never closes: the wait is bounded
        let c = FakeDockTree.thumb(Rect(x: 0, y: 0, width: 500, height: 400))
        rig.tree = { _ in FakeDockTree.open([(self.mid, [c])]) }
        let t0 = rig.t
        XCTAssertTrue(rig.bridge.press(MissionControlTree.thumbnails(rig.tree(0))[0]))
        XCTAssertLessThanOrEqual(rig.t - t0, MissionControlBridge.closeWait + 1e-9)
    }

    // MARK: - thumbnails → windows

    func snap(_ id: Int, _ frame: Rect, title: String = "", pid: Int32 = 100) -> PickerWindow {
        WindowSnapshot(id: id, pid: pid, app: "App\(id)", title: title, frame: frame)
    }

    func testLabelOrderIsMonitorThenTopThenLeft() {
        let ordered = [FakeDisplays.left, FakeDisplays.mid, FakeDisplays.builtin]
        let frames = [
            Rect(x: 800, y: 500, width: 100, height: 100),    // mid, lower
            Rect(x: 2000, y: 100, width: 100, height: 100),   // builtin
            Rect(x: -1700, y: 100, width: 100, height: 100),  // left
            Rect(x: 600, y: 100, width: 100, height: 100),    // mid, top right
            Rect(x: 200, y: 100, width: 100, height: 100),    // mid, top left
        ]
        XCTAssertEqual(MissionControlMatcher.labelOrder(frames, displays: ordered), [2, 4, 3, 0, 1])
    }

    func testMatchByTitleThenOrderAndAspect() {
        let ordered = [FakeDisplays.left, FakeDisplays.mid, FakeDisplays.builtin]
        let w1 = snap(1, Rect(x: 100, y: 100, width: 1000, height: 800), title: "Notes")
        let w2 = snap(2, Rect(x: 900, y: 200, width: 1000, height: 800))
        let w3 = snap(3, Rect(x: 950, y: 250, width: 800, height: 800))  // mid, square
        let w4 = snap(4, Rect(x: -1900, y: -150, width: 1000, height: 800), title: "Same")
        let w5 = snap(5, Rect(x: -1500, y: -100, width: 1000, height: 800), title: "Same")
        let thumbs: [(frame: Rect, title: String?)] = [
            (Rect(x: 700, y: 600, width: 400, height: 400), nil),       // square on mid → w3 (aspect)
            (Rect(x: 600, y: 500, width: 500, height: 400), nil),       // 1.25 on mid → w2 (w1 is taken by title)
            (Rect(x: 200, y: 150, width: 500, height: 400), "Notes"),   // → w1 by AX title
            (Rect(x: -1700, y: 100, width: 500, height: 400), "Same"),  // two "Same" windows: title is ambiguous → order
            (Rect(x: -1200, y: 100, width: 500, height: 400), "Same"),
            (Rect(x: 2000, y: 100, width: 300, height: 100), nil),      // builtin, no window there → none
        ]
        // AX titles win over the list's titles
        let matches = MissionControlMatcher.match(thumbnails: thumbs, windows: [w1, w2, w3, w4, w5],
                                                  titles: [2: "Mail"], displays: ordered)
        XCTAssertEqual(matches.map { $0.window?.id }, [3, 2, 1, 4, 5, nil])
        XCTAssertEqual(matches.map(\.rule), [.orderAspect, .orderAspect, .title, .orderAspect, .orderAspect, .none])
        // a thumbnail titled like the AX title of a window matches it even when the list title differs
        let byAX = MissionControlMatcher.match(thumbnails: [(Rect(x: 600, y: 500, width: 300, height: 300), "Mail")],
                                               windows: [w1, w2], titles: [2: "Mail"], displays: ordered)
        XCTAssertEqual(byAX.map { $0.window?.id }, [2])
        XCTAssertEqual(byAX.map(\.rule), [.title], "the title rule ignores the aspect")
        // a wrong aspect on the same monitor is no match
        let off = MissionControlMatcher.match(thumbnails: [(Rect(x: 600, y: 500, width: 600, height: 200), nil)],
                                              windows: [w1, w2], titles: [:], displays: ordered)
        XCTAssertEqual(off.map(\.rule), [.none])
        XCTAssertEqual(MCMatchRule.orderAspect.rawValue, "order-aspect")
    }

    /// Fix round 1: same-aspect untitled windows on one monitor (the normal tiled state) — order + aspect alone would
    /// guess. With ≥ 2 candidates the thumbnail's left-to-right and top-to-bottom rank among the same-aspect thumbnails
    /// must both name the same window's rank among the same-aspect windows; otherwise none.
    func testSameAspectTiesBrokenByPositionRank() {
        let ordered = [FakeDisplays.left, FakeDisplays.mid, FakeDisplays.builtin]
        // two halves of mid, list order right half first (front to back)
        let right = snap(1, Rect(x: 960, y: 25, width: 960, height: 1055))
        let leftHalf = snap(2, Rect(x: 0, y: 25, width: 960, height: 1055))
        let thumbs: [(frame: Rect, title: String?)] = [
            (Rect(x: 100, y: 200, width: 480, height: 527), nil),  // left on screen → the left half
            (Rect(x: 700, y: 200, width: 480, height: 527), nil),  // right → the right half
        ]
        let m = MissionControlMatcher.match(thumbnails: thumbs, windows: [right, leftHalf], titles: [:], displays: ordered)
        XCTAssertEqual(m.map { $0.window?.id }, [2, 1], "position rank, not list order")
        XCTAssertEqual(m.map(\.rule), [.orderAspect, .orderAspect])
        // Mission Control laid them out crosswise: the x rank says one window, the y rank the other → none
        let a = snap(3, Rect(x: 0, y: 25, width: 960, height: 527))      // top left
        let b = snap(4, Rect(x: 960, y: 552, width: 960, height: 527))   // bottom right
        let crossed: [(frame: Rect, title: String?)] = [
            (Rect(x: 100, y: 600, width: 480, height: 264), nil),  // left but lower
            (Rect(x: 700, y: 100, width: 480, height: 264), nil),  // right but higher
        ]
        let x = MissionControlMatcher.match(thumbnails: crossed, windows: [a, b], titles: [:], displays: ordered)
        XCTAssertEqual(x.map(\.rule), [MCMatchRule.none, .none])
        XCTAssertEqual(x.map { $0.window?.id }, [nil, nil])
        // more same-aspect windows than thumbnails (one on another Space, minimized…) → ranks cannot be compared → none
        let c = snap(5, Rect(x: 400, y: 300, width: 960, height: 527))
        let fewer = MissionControlMatcher.match(thumbnails: [crossed[0]], windows: [a, b, c], titles: [:], displays: ordered)
        XCTAssertEqual(fewer.map(\.rule), [MCMatchRule.none])
        // two same-aspect thumbnails, one same-aspect window: which thumbnail is it? → none for both
        let surplus = MissionControlMatcher.match(thumbnails: crossed, windows: [a], titles: [:], displays: ordered)
        XCTAssertEqual(surplus.map(\.rule), [MCMatchRule.none, .none])
        // stacked windows (same frame, e.g. two windows placed in one zone): no position tells them apart → none
        let s1 = snap(6, Rect(x: 0, y: 25, width: 960, height: 1055)), s2 = snap(7, Rect(x: 0, y: 25, width: 960, height: 1055))
        let stacked = MissionControlMatcher.match(thumbnails: thumbs, windows: [s1, s2], titles: [:], displays: ordered)
        XCTAssertEqual(stacked.map(\.rule), [MCMatchRule.none, .none])
        // a single same-aspect candidate is still matched directly
        let one = MissionControlMatcher.match(thumbnails: [crossed[0]], windows: [a], titles: [:], displays: ordered)
        XCTAssertEqual(one.map { $0.window?.id }, [3])
    }
}
