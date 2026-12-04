import AppKit
import ImageIO
import XCTest
import ZonepadCore
@testable import ZonepadKit

/// spec §28 ZP-103: the README demo GIFs. The ordinary run (CI included) checks that every scene's keys still do
/// what its GIF shows — through the real `InputMachine` and `SessionController` — and that the committed GIFs meet
/// §28.2 (800 px, looping, ≤ 2 MB). `ZONEPAD_WRITE_DEMO=1` (`scripts/gen-demo.sh`) renders and writes them.
final class DemoGIFTests: XCTestCase {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    static let media = root.appendingPathComponent("docs/media", isDirectory: true)
    static let names = DemoScene.tour.map(\.name) + SettingsDemo.scripts.map(\.name)

    func target(_ address: String, _ scene: DemoScene) throws -> Rect {
        let ordered = MonitorOrdering.ordered(scene.displays, order: .leftToRight)
        return try PlacementPlanner.target(for: XCTUnwrap(ZoneAddress.parse(address)), displays: ordered, currentIndex: 1,
                                           configuration: .defaults).frame
    }

    /// The scene's keys fed to a bare `InputMachine` (no effect side): every effect, in order.
    func machineEffects(_ scene: DemoScene) -> [InputEffect] {
        var m = InputMachine(configuration: .defaults)
        let ctx = InputContext(monitorCount: scene.displays.count)
        var effects: [InputEffect] = []
        for e in scene.events { effects += m.handle(e, context: ctx).effects }
        return effects
    }

    // MARK: - scenes against the real key table (§28.3: a key change fails here and asks for new GIFs)

    func testSceneChordsAreTheDefaultChords() {
        let c = ZonepadConfiguration.defaults
        XCTAssertEqual(DemoScene.prefix, c.prefix, "place / merge open with the default prefix")
        XCTAssertEqual(DemoScene.focusWest, c.focus[.west])
        XCTAssertEqual(DemoScene.focusEast, c.focus[.east])
        XCTAssertEqual(c.presets[.three]?.name, "quarters", "preset key 3 is the 4-way split")
        XCTAssertEqual(c.presets[.three]?.zone(forKey: .q), 4, "q = bottom left of the 4-way split")
        // the feature tour
        XCTAssertEqual(DemoScene.pickerChord, c.focusControlPrefix, "picker.gif opens with alt+`")
        XCTAssertEqual(c.keys.multi, .g, "multi.gif: g on the monitor numbers")
        XCTAssertTrue(c.multi.enabled)
        XCTAssertEqual(c.keys.confirm, .space, "multi.gif: space ends the picking")
        XCTAssertEqual(c.keys.order, .r, "monitor-order.gif: r")
        XCTAssertEqual(c.keys.splitEditor, .t, "split-editor.gif: t")
        XCTAssertEqual(c.presets[.a]?.name, "thirds", "multi.gif: preset a = thirds")
        XCTAssertEqual(c.presets[.two]?.name, "halves", "picker.gif: preset 2 = halves")
        XCTAssertEqual(Array(c.focusControlLabels.prefix(3)), [.digit1, .digit2, .digit3], "labels 1 2 3 first")
        XCTAssertTrue(c.wildcardEnabled, "wildcard.gif: on by default")
        XCTAssertTrue(c.pinningEnabled, "swap.gif: placed zones are pinned by default")
        XCTAssertEqual(c.pinningOnOccupied, .swap, "swap.gif: swap is the default")
        XCTAssertNil(c.presets[.z], "split-editor.gif: slot z starts empty")
        XCTAssertEqual(c.monitorOrder, .leftToRight, "monitor-order.gif starts left to right")
    }

    func kinds(_ run: DemoRun) -> [String] {
        var out: [String] = []
        for s in run.timeline {
            let k: String
            switch s.overlay {
            case nil: k = "none"
            case .observation?: k = "monitors"
            case .presets?: k = "presets"
            case .zones?: k = "zones"
            case .hints?: k = "hints"
            case .windowPicker?: k = "picker"
            case .missionControl?: k = "mc"
            case .splitSlots?: k = "slots"
            case .splitEditor?: k = "editor"
            case .monitorOrder?: k = "order"
            case .hud?: k = "hud"
            }
            if out.last != k { out.append(k) }
        }
        return out
    }

    func testMultiLandsThreePickedWindowsTogether() throws {
        let scene = DemoScene.multi
        let run = DemoRecorder.run(scene)
        XCTAssertEqual(run.beeps, 0)
        XCTAssertEqual(kinds(run), ["none", "monitors", "picker", "monitors", "presets", "zones", "none"])
        for (id, address) in [(DemoScene.editor, "2.a.1"), (DemoScene.browser, "2.a.2"), (DemoScene.terminal, "2.a.3")] {
            XCTAssertEqual(run.finalFrames[id], try target(address, scene), address)
        }
        let decks = run.timeline.compactMap { s -> [Int]? in
            if case .zones(_, _, _, _, _, _, _, _, let deck?, _)? = s.overlay { return deck.cards.map(\.id) }
            return nil
        }
        XCTAssertEqual(decks.first, [DemoScene.editor, DemoScene.browser, DemoScene.terminal], "the deck, head first")
        XCTAssertTrue(decks.contains([DemoScene.terminal]), "one card left before the last zone")
        XCTAssertTrue((9_000...11_000).contains(run.duration))
        // §17.8 (2026-12-03): zone keys only set places — no window moves before the last one (8 800 ms) — then the
        // three ghost plates set off together
        let start = try XCTUnwrap(run.timeline.first?.frames)
        for snap in run.timeline where snap.at < 8_800 { XCTAssertEqual(snap.frames, start, "nothing moves at \(snap.at)") }
        XCTAssertEqual(run.extraPlates.count, 2, "one more plate per further window")
        let departures = ([run.plate] + run.extraPlates).compactMap { p in
            // the last move of each plate is its ghost travel (the main plate showed the zone preview before)
            p.events.compactMap { e -> Millis? in if case .move(let m) = e, m.from != nil, m.at >= 8_800 { return m.at }; return nil }.last
        }
        XCTAssertEqual(departures.count, 3)
        XCTAssertEqual(Set(departures).count, 1, "all three start at the same moment")
    }

    func testPickerPicksTheTerminalAndPlacesIt() throws {
        let scene = DemoScene.picker
        let run = DemoRecorder.run(scene)
        XCTAssertEqual(run.beeps, 0)
        XCTAssertEqual(kinds(run), ["none", "picker", "monitors", "presets", "zones", "none"])
        XCTAssertEqual(run.focusHistory.dropFirst().first, DemoScene.terminal, "label 3 = the Terminal, raised and focused")
        XCTAssertEqual(run.finalFrames[DemoScene.terminal], try target("1.2.2", scene))
        XCTAssertEqual(run.finalFrames[DemoScene.editor], scene.windows.first { $0.id == DemoScene.editor }?.frame)
    }

    func testHintsFocusTheTerminalAndMoveNothing() {
        let scene = DemoScene.hints
        let run = DemoRecorder.run(scene)
        XCTAssertEqual(run.beeps, 0)
        XCTAssertEqual(kinds(run), ["none", "monitors", "hints", "none"])
        XCTAssertEqual(run.focusHistory, [DemoScene.editor, DemoScene.terminal])
        for w in scene.windows { XCTAssertEqual(run.finalFrames[w.id], w.frame, w.title) }
    }

    func testFavoritesCycleToTheThirdAndPlaceIt() throws {
        let scene = DemoScene.favorites
        let run = DemoRecorder.run(scene)
        XCTAssertEqual(run.beeps, 0)
        let captions = run.timeline.compactMap { s -> String? in
            if case .zones(_, _, _, _, _, _, _, let caption?, _, _)? = s.overlay { return caption }
            return nil
        }
        XCTAssertEqual(Array(NSOrderedSet(array: captions)) as? [String], ["★1 1.2.1", "★2 2.3.1w", "★3 2.a.3"])
        XCTAssertEqual(run.finalFrames[DemoScene.editor], try target("2.a.3", scene))
    }

    func testWildcardFindsTheEmptyMonitorAndTheRecentSplit() throws {
        let scene = DemoScene.wildcard
        let run = DemoRecorder.run(scene)
        XCTAssertEqual(run.beeps, 0)
        XCTAssertTrue(run.timeline.contains { s in
            if case .observation(_, let wildcard, let cursor, _)? = s.overlay { return wildcard == 2 && cursor == 2 }
            return false
        }, "the second tab puts the cursor on the empty monitor 2")
        XCTAssertTrue(run.timeline.contains { s in
            if case .presets(let d, _, let recent, _)? = s.overlay { return d.id == "B" && recent == .two }
            return false
        }, "letting go of alt opens monitor 2's splits, halves marked ⇥ tab (landscape, no history)")
        XCTAssertEqual(run.finalFrames[DemoScene.editor], try target("2.2.1", scene))
    }

    func testSwapTradesThePinnedBrowserForTheEditor() throws {
        let scene = DemoScene.swap
        let run = DemoRecorder.run(scene)
        XCTAssertEqual(run.beeps, 0)
        XCTAssertEqual(run.timeline.first?.frames[DemoScene.browser], try target("1.3.1", scene), "pinned before the scene")
        XCTAssertTrue(run.timeline.contains { s in
            if case .zones(_, _, _, _, _, _, let locked, _, _, let mark)? = s.overlay { return locked == [1] && mark == .swap }
            return false
        }, "zone 1 carries ⇄")
        XCTAssertEqual(run.finalFrames[DemoScene.editor], try target("1.3.1", scene))
        XCTAssertEqual(run.finalFrames[DemoScene.browser], scene.windows.first { $0.id == DemoScene.editor }?.frame,
                       "the Browser takes the Editor's old place")
    }

    func testHotswapTradesTheTwoMonitorsWindows() throws {
        let scene = DemoScene.hotswap
        let run = DemoRecorder.run(scene)
        XCTAssertEqual(run.beeps, 0)
        XCTAssertTrue(run.timeline.contains { s in
            if case .observation(_, _, _, let swap)? = s.overlay { return swap == [1, 2] }
            return false
        }, "⇄ under 1 and 2 while both keys are held")
        XCTAssertEqual(run.finalFrames[DemoScene.editor], try target("2.2.1", scene), "the Editor keeps its zone")
        XCTAssertEqual(run.finalFrames[DemoScene.browser], try target("1.3.2", scene), "so does the Browser")
        let terminal = try XCTUnwrap(scene.windows.first { $0.id == DemoScene.terminal }?.frame)
        XCTAssertEqual(run.finalFrames[DemoScene.terminal],
                       terminal.projected(from: scene.displays[1].visibleFrame, to: scene.displays[0].visibleFrame),
                       "the Terminal keeps its place in proportion")
    }

    func testEscStepsBackOneScreenAtATime() {
        let scene = DemoScene.esc
        let run = DemoRecorder.run(scene)
        XCTAssertEqual(run.beeps, 0)
        XCTAssertEqual(kinds(run), ["none", "monitors", "presets", "zones", "presets", "monitors", "none"])
        for w in scene.windows { XCTAssertEqual(run.finalFrames[w.id], w.frame, w.title) }
    }

    func testSplitEditorMakesATwoOneOneSplitAndPlaces() throws {
        let scene = DemoScene.splitEditor
        let run = DemoRecorder.run(scene)
        XCTAssertEqual(run.beeps, 0)
        XCTAssertEqual(kinds(run), ["none", "monitors", "presets", "slots", "editor", "zones", "none"])
        let grid = try XCTUnwrap(run.timeline.lazy.compactMap { s -> PresetGrid? in
            if case .zones(_, let g, _, _, _, _, _, _, _, _)? = s.overlay { return g }
            return nil
        }.first)
        XCTAssertEqual(grid.rowSpecs, ["1 2 3"])
        let d = scene.displays[0]
        let wide = LayoutEngine.frame(for: grid.cells(of: 1)!, in: grid, usable: d.visibleFrame, gap: scene.configuration.gap)
        XCTAssertEqual(run.finalFrames[DemoScene.editor], wide)
        XCTAssertEqual(wide.width / d.visibleFrame.width, 0.5, accuracy: 0.02, "the first column is twice as wide")
    }

    func testMonitorOrderSwapsTheNumbers() {
        let scene = DemoScene.monitorOrder
        let run = DemoRecorder.run(scene)
        XCTAssertEqual(run.beeps, 0)
        XCTAssertEqual(kinds(run), ["none", "monitors", "order", "monitors", "none"])
        let orders = run.timeline.compactMap { s -> [String]? in
            if case .observation(let d, _, _, _)? = s.overlay { return d.map(\.id) }
            return nil
        }
        XCTAssertEqual(orders.first, ["A", "B"])
        XCTAssertEqual(orders.last, ["B", "A"], "the right monitor is number 1 after the save")
    }

    func testPlaceLandsBottomLeftOfMonitorTwo() throws {
        let scene = DemoScene.place
        XCTAssertEqual(machineEffects(scene).filter { if case .place = $0 { return true }; return false },
                       [.place(ZoneAddress(monitor: .index(2), preset: .three, zones: [4]))])
        let run = DemoRecorder.run(scene)
        XCTAssertEqual(run.finalFrames[DemoScene.editor], try target("2.3.q", scene))
        XCTAssertEqual(run.beeps, 0)
        XCTAssertTrue((4_000...6_000).contains(run.duration), "\(run.duration) ms")
    }

    func testMergeHoldsOneAndWForTheWholeScreen() throws {
        let scene = DemoScene.merge
        XCTAssertEqual(machineEffects(scene).filter { if case .place = $0 { return true }; return false },
                       [.place(ZoneAddress(monitor: .index(1), preset: .three, zones: [1, 2, 4, 5]))])
        let run = DemoRecorder.run(scene)
        XCTAssertEqual(run.finalFrames[DemoScene.editor], try target("1.3.1w", scene))
        XCTAssertEqual(run.beeps, 0)
        XCTAssertTrue(run.timeline.contains { s in
            if case .zones(_, _, _, let lit, _, _, _, _, _, _)? = s.overlay { return lit == [1, 2, 4, 5] }
            return false
        }, "the whole-screen preview is shown while both keys are down")
        XCTAssertTrue((4_000...6_000).contains(run.duration), "\(run.duration) ms")
    }

    func testFocusMovesEditorBrowserTerminal() {
        let scene = DemoScene.focus
        XCTAssertEqual(machineEffects(scene).filter { if case .focus = $0 { return true }; return false },
                       [.focus(.west), .focus(.east), .focus(.east)])
        let run = DemoRecorder.run(scene)
        XCTAssertEqual(run.focusHistory, [DemoScene.browser, DemoScene.editor, DemoScene.browser, DemoScene.terminal])
        XCTAssertEqual(run.beeps, 0)
        XCTAssertTrue((3_000...5_000).contains(run.duration), "\(run.duration) ms")
    }

    func testSettingsSceneChangesOneValueByKeyboardAndCloses() throws {
        let run = try SettingsDemo.run(render: false)
        XCTAssertEqual(run.changed, [SettingsDemo.field], "one value changed, by keys only")
        XCTAssertTrue(run.closed, "esc closes the window")
        XCTAssertTrue((5_000...7_000).contains(run.duration), "\(run.duration) ms")
    }

    func testModesAndLanguageScriptsChangeOneValueEach() throws {
        let before = L10n.language
        let modes = try SettingsDemo.run(SettingsDemo.modes, render: false)
        XCTAssertEqual(modes.changed, ["window_mode.default"])
        XCTAssertEqual(modes.states.map(\.mode).reduce(into: [WindowMode]()) { if $0.last != $1 { $0.append($1) } },
                       [.normal, .magnet, .locked], "the menu bar icon goes normal → magnet → locked")
        XCTAssertTrue(modes.closed)
        let language = try SettingsDemo.run(SettingsDemo.language, render: false)
        XCTAssertEqual(language.changed, ["general.language"])
        XCTAssertEqual(language.states.last?.title, L10n.t("settings.windowTitle", in: .ko), "the window speaks Korean")
        XCTAssertTrue(language.closed)
        XCTAssertEqual(L10n.language, before, "the demo puts the language back")
    }

    /// Task 13 review I1: the preview plate, once its spring has settled, is drawn exactly where the window then lands
    /// (within 1 px of the GIF) — one display and two; a frame inside the 250 ms spring is the spring, not an offset.
    func testSettledPreviewIsDrawnWhereTheWindowLands() throws {
        let cases: [(DemoScene, String, keyDown: Millis, release: Millis)] = [
            (.merge, "1.3.1w", 3_800, 4_600), (.place, "2.3.q", 3_400, 4_000),
        ]
        for (scene, address, down, release) in cases {
            let run = DemoRecorder.run(scene)
            let target = try target(address, scene)
            let settled = try XCTUnwrap(run.plate.state(at: release - 1), scene.name).frame
            for (a, b) in [(settled.x, target.x), (settled.y, target.y), (settled.width, target.width),
                           (settled.height, target.height)] {
                XCTAssertEqual(a, b, accuracy: 0.5, "\(scene.name): preview = placement target")
            }
            let canvas = DemoRenderer.Canvas(viewport: DemoRenderer.viewport(scene))
            let drawn = canvas.rect(settled), landed = canvas.rect(try XCTUnwrap(run.finalFrames[DemoScene.editor]))
            for (a, b) in [(drawn.minX, landed.minX), (drawn.minY, landed.minY), (drawn.maxX, landed.maxX),
                           (drawn.maxY, landed.maxY)] {
                XCTAssertEqual(a, b, accuracy: 1, "\(scene.name): drawn preview = drawn window, in GIF pixels")
            }
            // 116 ms into the spring (the 12 fps frame at 3 916 ms in merge.gif) the plate is on the curve between
            // where it started (zone 1 / the window) and the target — about 93 % there, not at a wrong place
            let move = try XCTUnwrap(run.plate.events.lazy.compactMap { e -> DemoPlate.Move? in
                if case .move(let m) = e, m.at == down { return m }; return nil
            }.first, scene.name)
            let from = try XCTUnwrap(move.from, scene.name)
            let p = SpringTuning.progress(at: 0.116, settling: move.settling)
            XCTAssertEqual(p, 0.927, accuracy: 0.001)
            XCTAssertEqual(move.settling, Double(ZonepadConfiguration.defaults.animationDurationMs) / 1000)
            let mid = try XCTUnwrap(run.plate.state(at: down + 116), scene.name).frame
            XCTAssertEqual(mid, DemoPlate.mix(from, target, p), scene.name)
            XCTAssertNotEqual(mid, target, scene.name)
        }
    }

    // MARK: - curve and writer

    func testSpringProgressFollowsTheGhostSpring() {
        let s = 0.25
        XCTAssertEqual(SpringTuning.progress(at: 0, settling: s), 0, accuracy: 1e-9)
        XCTAssertGreaterThan(SpringTuning.progress(at: s - 0.001, settling: s), 0.998, "within 0.1 % at the settling time")
        XCTAssertEqual(SpringTuning.progress(at: 10, settling: s), 1, "Core Animation ends at the duration")
        var last = -1.0
        for i in 0...25 {
            let p = SpringTuning.progress(at: Double(i) * 0.01, settling: s)
            XCTAssertGreaterThan(p, last, "critically damped: no overshoot, always forward")
            last = p
        }
    }

    func testWriterLoopsAtTwelveFramesASecondAndMergesHeldFrames() throws {
        let a = Self.solid(800, 60, 0.2), b = Self.solid(800, 60, 0.6), c = Self.solid(800, 60, 0.9)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("zp-demo-\(UUID().uuidString.prefix(8)).gif")
        defer { try? FileManager.default.removeItem(at: url) }
        let result = try GIFWriter.write([a, a, b, c, c, c], fps: 12, to: url)
        XCTAssertEqual(result.fps, 12)
        let info = try XCTUnwrap(GIFInfo(url: url))
        XCTAssertEqual(info.width, 800)
        XCTAssertEqual(info.loopCount, 0, "loops forever")
        XCTAssertEqual(info.frameCount, 3, "a held picture is one frame with a longer delay")
        XCTAssertEqual(info.delays.count, 3)
        for (d, n) in zip(info.delays, [2.0, 1, 3]) { XCTAssertEqual(d, n / 12, accuracy: 0.006) }
    }

    func testWriterLowersColoursThenFpsWhenOverTheLimit() throws {
        let frames = (0..<6).map { Self.solid(800, 60, Double($0) / 6) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("zp-demo-\(UUID().uuidString.prefix(8)).gif")
        defer { try? FileManager.default.removeItem(at: url) }
        let result = try GIFWriter.write(frames, fps: 12, to: url, limitBytes: 10)
        XCTAssertFalse(result.fits)
        XCTAssertEqual(result.attempts, GIFWriter.attempts.count, "every step tried")
        XCTAssertEqual(result.fps, GIFWriter.attempts.last?.fps)
    }

    // MARK: - committed files (§28.2)

    func testGenDemoScriptChecksEveryGIF() throws {
        let script = try String(contentsOf: Self.root.appendingPathComponent("scripts/gen-demo.sh"), encoding: .utf8)
        let line = try XCTUnwrap(script.split(separator: "\n").first { $0.hasPrefix("NAMES=") })
        let names = line.dropFirst("NAMES=".count).trimmingCharacters(in: CharacterSet(charactersIn: "\"")).split(separator: " ")
        XCTAssertEqual(names.map(String.init), Self.names, "scripts/gen-demo.sh NAMES = DemoScene.tour + SettingsDemo.scripts")
    }

    func testCommittedGIFsMeetTheLimits() throws {
        for name in Self.names {
            let gif = Self.media.appendingPathComponent("\(name).gif")
            let info = try XCTUnwrap(GIFInfo(url: gif), "\(name).gif missing — run scripts/gen-demo.sh")
            XCTAssertEqual(info.width, 800, name)
            XCTAssertEqual(info.loopCount, 0, name)
            XCTAssertGreaterThan(info.frameCount, 3, name)
            XCTAssertLessThanOrEqual(info.bytes, GIFWriter.limitBytes, name)
            let still = try XCTUnwrap(NSImage(contentsOf: Self.media.appendingPathComponent("\(name)-still.png")), name)
            XCTAssertEqual(still.representations.first?.pixelsWide, 800, name)
        }
    }

    // MARK: - writing (ZONEPAD_WRITE_DEMO=1 only)

    func testWriteDemoGIFs() throws {
        guard ProcessInfo.processInfo.environment["ZONEPAD_WRITE_DEMO"] == "1" else {
            throw XCTSkip("set ZONEPAD_WRITE_DEMO=1 (scripts/gen-demo.sh)")
        }
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("no window server") }
        try FileManager.default.createDirectory(at: Self.media, withIntermediateDirectories: true)
        let only = ProcessInfo.processInfo.environment["ZONEPAD_DEMO_ONLY"].map { Set($0.split(separator: ",").map(String.init)) }
        let movies: [(String, () throws -> [CGImage])] =
            DemoScene.tour.map { scene in (scene.name, { DemoRenderer.frames(DemoRecorder.run(scene), fps: 12) }) }
            + SettingsDemo.scripts.map { script in (script.name, { try SettingsDemo.frames(script, fps: 12) }) }
        for (name, make) in movies where only?.contains(name) ?? true {
            let frames = try make()
            let first = try XCTUnwrap(frames.first, name)
            XCTAssertEqual(first.width, 800, name)
            let result = try GIFWriter.write(frames, fps: 12, to: Self.media.appendingPathComponent("\(name).gif"))
            XCTAssertTrue(result.fits, "\(name).gif is \(result.bytes) bytes")
            try GIFWriter.writePNG(first, to: Self.media.appendingPathComponent("\(name)-still.png"))
            print("demo: \(name).gif \(result.bytes) bytes · \(frames.count) frames at \(result.fps) fps · \(result.frameCount) stored")
        }
    }

    static func solid(_ w: Int, _ h: Int, _ grey: Double) -> CGImage {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(CGColor(gray: grey, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()!
    }
}
