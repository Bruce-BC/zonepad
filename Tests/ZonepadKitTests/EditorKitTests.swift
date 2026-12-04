import CoreGraphics
import XCTest
import ZonepadCore
@testable import ZonepadKit

/// spec §16.17 / §16.18 effect side: the editor scenes, `layouts.toml` writes, the menu / CLI entries, the preset
/// card's fourth row. Temp directories only — never `~/.config/zonepad`.
final class EditorKitTests: XCTestCase {
    var now: Millis = 1_000
    var dir: URL!
    var layouts: URL { dir.appendingPathComponent("layouts.toml") }

    override func setUp() {
        dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("zp-editor-\(UUID().uuidString.prefix(8))")
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func makeSession(_ r: Rig, _ o: FakeOverlay, config: ZonepadConfiguration = .defaults) -> SessionController {
        let s = SessionController(service: r.service, overlay: o, feedback: r.fb, clock: { [unowned self] in self.now },
                                  configuration: config)
        s.layoutsURL = layouts
        return s
    }

    func tap(_ s: SessionController, _ key: PhysicalKey, _ mods: Modifiers = []) {
        now += 10; s.handle(.keyDown(KeyStroke(key: key, modifiers: mods), at: now))
        now += 10; s.handle(.keyUp(key, at: now))
    }

    // MARK: - split editor

    func testSplitEditorScenesAndSaveWritesLayoutsThenPlaces() throws {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        let w = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300))
        r.ax.focused = w
        tap(s, .tab, .option)
        tap(s, .digit2)  // monitor 2 = M (left-to-right: L M B)
        tap(s, .t)
        guard case .splitSlots(let d, _)? = o.lastScene else { return XCTFail("the slot card: \(String(describing: o.lastScene))") }
        XCTAssertEqual(d.id, "M")
        tap(s, .z)
        guard case .splitEditor(let d2, .z, let editor)? = o.lastScene else { return XCTFail("the editor") }
        XCTAssertEqual(d2.id, "M")
        XCTAssertEqual(editor.stage, .size)
        tap(s, .d)  // 1 2
        tap(s, .space); tap(s, .space)  // paint → weights
        tap(s, .space)  // save
        guard case .zones(let d3, let grid, _, _, _, _, _, _, _, _)? = o.lastScene else { return XCTFail("the zone screen") }
        XCTAssertEqual(d3.id, "M")
        XCTAssertEqual(grid.rowSpecs, ["1 2"])
        let saved = try LayoutsFile.load(url: layouts)
        XCTAssertEqual(saved.presets[.z]?.rowSpecs, ["1 2"], "layouts.toml written")
        XCTAssertEqual(r.service.configuration.presets[.z]?.rowSpecs, ["1 2"], "placement sees it at once")
        tap(s, .digit2)
        XCTAssertEqual(w.setFrameCalls.last, LayoutEngine.frame(for: grid.cells(of: 2)!, in: grid,
                                                                usable: FakeDisplays.mid.visibleFrame, gap: 1))
        XCTAssertTrue(s.isIdle)
    }

    func testClearSlotRemovesItFromLayouts() throws {
        try LayoutsFile.save(LayoutsFile.Contents(presets: [.x: try PresetGrid(name: "custom-x", rows: ["1 2"])]), url: layouts)
        var c = ZonepadConfiguration.defaults
        c.presets[.x] = try PresetGrid(name: "custom-x", rows: ["1 2"])
        let r = Rig(config: c); let o = FakeOverlay(); let s = makeSession(r, o, config: c)
        r.ax.focused = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300))
        tap(s, .tab, .option); tap(s, .digit1); tap(s, .t); tap(s, .x); tap(s, .x)
        guard case .presets(_, let presets, _, _)? = o.lastScene else { return XCTFail("back on the preset screen") }
        XCTAssertNil(presets[.x])
        XCTAssertNil(try LayoutsFile.load(url: layouts).presets[.x])
        XCTAssertNil(r.service.configuration.presets[.x])
    }

    func testEditorCellFramesFollowTheMonitorAndWeights() {  // 대상 모니터 실제 비율로 미리보기
        var e = SplitEditor(existing: nil, name: "custom-z")
        _ = e.handle(.d, modifiers: [])
        _ = e.handle(.returnKey, modifiers: []); _ = e.handle(.returnKey, modifiers: [])
        _ = e.handle(.e, modifiers: []); _ = e.handle(.e, modifiers: []); _ = e.handle(.e, modifiers: []); _ = e.handle(.e, modifiers: [])
        XCTAssertEqual(e.cols, [2, 1])
        let usable = Rect(x: 0, y: 25, width: 1800, height: 1000)
        let frames = SplitEditorLayout.cellFrames(e, usable: usable, gap: 0)
        XCTAssertEqual(frames[GridCell(col: 0, row: 0)], Rect(x: 0, y: 25, width: 1200, height: 1000))
        XCTAssertEqual(frames[GridCell(col: 1, row: 0)], Rect(x: 1200, y: 25, width: 600, height: 1000))
    }

    // MARK: - 카드 4번째 줄

    func testPresetCardHasAFourthRowForZXC() {
        let layout = PresetCardLayout.layout(in: CGRect(x: 0, y: 0, width: 1000, height: 800))
        XCTAssertEqual(layout.tiles.count, 12)
        let a = layout.tiles[.a]!, z = layout.tiles[.z]!, x = layout.tiles[.x]!, c = layout.tiles[.c]!, one = layout.tiles[.one]!
        XCTAssertGreaterThan(z.minY, a.maxY, "z x c sit under a s d")
        XCTAssertEqual(z.minX, a.minX); XCTAssertEqual(x.minX, layout.tiles[.s]!.minX); XCTAssertEqual(c.minX, layout.tiles[.d]!.minX)
        XCTAssertEqual(z.size, one.size)
        XCTAssertTrue(layout.card.contains(c), "the card holds the fourth row")
        XCTAssertGreaterThanOrEqual(layout.card.minY, 0); XCTAssertLessThanOrEqual(layout.card.maxY, 800)
    }

    // MARK: - order editor

    func testOrderEditorSceneAndSaveRenumbersTheMonitors() throws {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        r.ax.focused = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300))
        tap(s, .tab, .option)
        tap(s, .r)
        guard case .monitorOrder(let displays, let editor)? = o.lastScene else { return XCTFail("the order editor") }
        XCTAssertEqual(displays.map(\.id), ["L", "M", "B"])
        XCTAssertEqual(editor.pressed, [])
        tap(s, .digit3)
        guard case .monitorOrder(_, let e2)? = o.lastScene else { return XCTFail() }
        XCTAssertEqual(e2.newNumber(of: 3), 1)
        tap(s, .digit1); tap(s, .digit2)
        XCTAssertEqual(try LayoutsFile.load(url: layouts).order, .uuids(["B", "L", "M"]))
        guard case .observation(let shown, _, _, _)? = o.lastScene else { return XCTFail("the monitor numbers again") }
        XCTAssertEqual(shown.map(\.id), ["B", "L", "M"], "numbered in the new order at once")
        XCTAssertEqual(s.context.value.currentMonitor, 3, "the target's monitor (M) is number 3 now")
        tap(s, .digit1)  // monitor 1 = B now
        guard case .presets(let d, _, _, _)? = o.lastScene else { return XCTFail() }
        XCTAssertEqual(d.id, "B")
        // reset with c
        tap(s, .escape); tap(s, .r); tap(s, .c)
        XCTAssertNil(try LayoutsFile.load(url: layouts).order)
        guard case .observation(let back, _, _, _)? = o.lastScene else { return XCTFail() }
        XCTAssertEqual(back.map(\.id), ["L", "M", "B"])
    }

    func testMenuOpensTheEditorsOnTheFocusedWindowsMonitor() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        r.ax.focused = FakeWindow(frame: Rect(x: 2000, y: 100, width: 400, height: 300))  // on B = monitor 3
        s.openSplitEditor(nil)
        guard case .splitSlots(let d, _)? = o.lastScene else { return XCTFail("the slot card") }
        XCTAssertEqual(d.id, "B")
        tap(s, .escape)
        XCTAssertTrue(s.isIdle)
        s.openSplitEditor(.c)
        guard case .splitEditor(_, .c, _)? = o.lastScene else { return XCTFail("the editor for c") }
        tap(s, .escape)
        s.openMonitorOrder()
        guard case .monitorOrder? = o.lastScene else { return XCTFail("the order editor") }
        tap(s, .escape)
        XCTAssertTrue(s.isIdle)
    }

    // review round 1: the menu's split editor goes through the same license gate as the chords and the CLI
    func testMenuSplitEditorIsGatedAfterTheTrial() {
        let r = Rig(); let o = FakeOverlay(); let s = makeSession(r, o)
        let w = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300))
        r.ax.focused = w
        var notices = 0
        s.tilingAllowed = { false }
        s.onBlockedChord = { notices += 1 }
        s.openSplitEditor(nil)
        s.openSplitEditor(.z)
        XCTAssertTrue(s.isIdle, "no session")
        XCTAssertTrue(o.scenes.isEmpty, "no overlay")
        XCTAssertEqual(notices, 2, "the trial-ended notice, as for a blocked chord")
        XCTAssertTrue(w.setFrameCalls.isEmpty, "nothing placed")
        XCTAssertNil(try? LayoutsFile.load(url: layouts).presets[.z])
    }

    func testOrderEditorRefusedWhenConfigSetsTopToBottom() throws {
        let r = Rig(); let o = FakeOverlay()
        let c = try ConfigurationLoader.parse("[monitors]\norder = \"top-to-bottom\"\n").0
        r.service.configuration = c
        let s = makeSession(r, o, config: c)
        r.ax.focused = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300))
        s.openMonitorOrder()  // menu
        XCTAssertTrue(s.isIdle)
        XCTAssertTrue(o.scenes.isEmpty)
        tap(s, .tab, .option); tap(s, .r)  // key
        guard case .observation? = o.lastScene else { return XCTFail("stays on the monitor numbers") }
        XCTAssertEqual(r.fb.beeps, 2)
        tap(s, .escape)
        let refused = handler(r).handle(.monitorOrder([2, 1]))  // CLI
        XCTAssertFalse(refused.ok)
        XCTAssertTrue(refused.message.contains("[monitors] order is set in config.toml"), refused.message)
        XCTAssertFalse(handler(r).handle(.monitorOrderReset).ok)
        XCTAssertFalse(FileManager.default.fileExists(atPath: layouts.path), "nothing saved")
        XCTAssertEqual(handler(r).handle(.list(.monitors)).message.split(separator: "\n").first,
                       "monitors  order: top-to-bottom (config.toml)")
    }

    // MARK: - CLI

    func handler(_ r: Rig, opened: @escaping (PresetKey) -> Void = { _ in }) -> CommandHandler {
        CommandHandler(service: r.service, reload: { ZonepadResponse(ok: true, message: "reloaded") },
                       doctor: { ZonepadResponse(ok: true, message: "doctor") }, quit: {},
                       openSplitEditor: opened, layoutsURL: layouts)
    }

    func testCLIPresetEditOpensTheEditor() {
        let r = Rig()
        var opened: [PresetKey] = []
        let res = handler(r, opened: { opened.append($0) }).handle(.editPreset(.z))
        XCTAssertTrue(res.ok, res.message)
        XCTAssertEqual(opened, [.z])
        var c = ZonepadConfiguration.defaults
        c.presetsInConfigFile = [.z]
        r.service.configuration = c
        let refused = handler(r, opened: { opened.append($0) }).handle(.editPreset(.z))
        XCTAssertFalse(refused.ok)
        XCTAssertTrue(refused.message.contains("config.toml"), refused.message)
        XCTAssertEqual(opened, [.z])
    }

    func testCLIMonitorsOrderAndReset() throws {
        let r = Rig()
        let h = handler(r)
        let res = h.handle(.monitorOrder([3, 1]))
        XCTAssertTrue(res.ok, res.message)
        XCTAssertEqual(try LayoutsFile.load(url: layouts).order, .uuids(["B", "L", "M"]), "pressed first, the rest in order")
        XCTAssertEqual(r.service.orderedDisplays().map(\.id), ["B", "L", "M"])
        XCTAssertFalse(h.handle(.monitorOrder([4])).ok, "no monitor 4")
        XCTAssertTrue(h.handle(.monitorOrderReset).ok)
        XCTAssertNil(try LayoutsFile.load(url: layouts).order)
        XCTAssertEqual(r.service.orderedDisplays().map(\.id), ["L", "M", "B"])
        var c = ZonepadConfiguration.defaults
        c.monitorOrder = .uuids(["M"]); c.monitorOrderInConfigFile = true
        r.service.configuration = c
        let refused = h.handle(.monitorOrder([2, 1]))
        XCTAssertFalse(refused.ok)
        XCTAssertTrue(refused.message.contains("config.toml"), refused.message)
    }

    func testListMonitorsShowsNameUUIDAndOrderMode() {
        let r = Rig()
        r.disp.list = r.disp.list.map { var d = $0; d.name = "Screen \(d.id)"; return d }
        let lines = handler(r).handle(.list(.monitors)).message.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.first, "monitors  order: left-to-right")
        XCTAssertTrue(lines[1].hasPrefix("1  Screen L  L  "), lines[1])
        var c = ZonepadConfiguration.defaults
        c.monitorOrder = .uuids(["B"])
        r.service.configuration = c
        XCTAssertEqual(handler(r).handle(.list(.monitors)).message.split(separator: "\n").first, "monitors  order: custom (layouts.toml)")
        c.monitorOrderInConfigFile = true
        r.service.configuration = c
        XCTAssertEqual(handler(r).handle(.list(.monitors)).message.split(separator: "\n").first, "monitors  order: uuids (config.toml)")
    }

    // MARK: - ConfigurationStore watches layouts.toml

    func testStoreReloadsWhenLayoutsChange() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let config = dir.appendingPathComponent("config.toml")
        try "gap = 2\n".write(to: config, atomically: true, encoding: .utf8)
        let seen = expectation(description: "reloaded with the layouts.toml split")
        var fired = false
        let store = ConfigurationStore(url: config, onChange: { result, _ in
            if case .success(let c) = result, c.presets[.z] != nil, !fired { fired = true; seen.fulfill() }
        })
        _ = store.reload()
        store.startWatching()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            try? LayoutsFile.save(LayoutsFile.Contents(presets: [.z: try! PresetGrid(name: "custom-z", rows: ["1 2"])]),
                                  url: self.layouts)
        }
        wait(for: [seen], timeout: 3)
        XCTAssertEqual(store.current.gap, 2)
        store.stopWatching()
    }
}
