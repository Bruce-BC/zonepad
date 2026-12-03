import XCTest
import ZonepadCore
@testable import ZonepadKit

/// spec §24 ZP-85–88: the settings window's model, driven by keys only. Temp directories — never `~/.config/zonepad`.
final class SettingsModelTests: XCTestCase {
    var dir: URL!
    var config: URL { dir.appendingPathComponent("config.toml") }
    var layouts: URL { dir.appendingPathComponent("layouts.toml") }
    var recording: [Bool] = []
    var cleared: [String] = []
    var reloads = 0
    var displays = [FakeDisplays.left, FakeDisplays.mid, FakeDisplays.builtin]

    override func setUp() {
        dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("zp-settings-\(UUID().uuidString.prefix(8))")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        recording = []; cleared = []; reloads = 0
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func makeModel() -> SettingsModel {
        var env = SettingsEnvironment()
        env.displays = { [unowned self] in self.displays }
        env.setRecording = { [unowned self] in self.recording.append($0) }
        env.clearOverride = { [unowned self] id, _, _ in self.cleared.append(id); return nil }
        env.reload = { [unowned self] in self.reloads += 1 }
        env.sponsorsURL = URL(string: "https://github.com/sponsors/example")
        env.koFiURL = URL(string: "https://ko-fi.com/example")
        return SettingsModel(configURL: config, layoutsURL: layouts, environment: env)
    }

    func fileText() -> String { (try? String(contentsOf: config, encoding: .utf8)) ?? "" }
    func parsed() throws -> ZonepadConfiguration { try ConfigurationLoader.load(url: config, layoutsURL: layouts).0 }

    /// Tab until `stop` has focus (fails after a full round).
    func focus(_ m: SettingsModel, _ stop: SettingsStop, file: StaticString = #filePath, line: UInt = #line) {
        if let tab = SettingsTab.allCases.first(where: { m.stops($0).contains(stop) }), tab != m.tab {
            m.handle(PhysicalKey(name: String(SettingsTab.allCases.firstIndex(of: tab)! + 1))!, .command)
        }
        for _ in 0...m.currentStops.count {
            if m.focusedStop == stop { return }
            m.handle(.tab)
        }
        XCTFail("\(stop) not reached by tab", file: file, line: line)
    }

    func type(_ m: SettingsModel, _ text: String) { m.text = text }

    /// The chord / key(s) recorded per field (each alone must be valid and differ from the default).
    static let recorded: [String: [(PhysicalKey, Modifiers)]] = [
        "prefix": [(.z, [.control, .option])],
        "focus_control.prefix": [(.p, [.control, .option])],
        "focus.west": [(.h, [.control, .option])],
        "focus.south": [(.j, [.control, .option])],
        "focus.north": [(.k, [.control, .option])],
        "focus.east": [(.l, [.control, .option])],
        "keys.mode_cycle": [(.m, [.control, .option])],
        "keys.confirm": [(.y, [])],
        "keys.multi": [(.m, [])],
        "keys.order": [(.u, [])],
        "keys.split_editor": [(.v, [])],
        "keys.session_focus": [(.y, []), (.u, []), (.i, []), (.p, [])],
        "keys.notice": [(.n, [])],
        "keys.unlock": [(.u, [])],
        "multi.skip_key": [(.v, [])],
        "multi.finish_key": [(.b, [])],
    ]
    /// Typed values for the text fields.
    static let typed: [String: String] = [
        "focus_control.labels": "asdf",
        "reserved": "ctrl+b, cmd+alt+space",
        "report.issues_repo": "someone/zonepad-issues",
    ]

    // MARK: - fields

    /// Every field of every tab: a keyboard edit → config.toml → parser → the same value as the window shows, not the
    /// default; cmd+delete → the line goes and the default is back.
    func testEachTabsFieldsRoundTripByKeyboard() throws {
        let m = makeModel()
        var visited = 0
        for tab in SettingsTab.allCases {
            for stop in m.stops(tab) {
                guard case .field(let id) = stop, let e = SettingsRegistry.entry(id) else { continue }
                focus(m, stop)
                switch e.kind {
                case .bool:
                    m.handle(.space)
                case .choice, .monitorOrder:
                    m.handle(.right)
                case .int, .double:
                    m.handle(.right)
                    if m.value(id) == e.defaultValue { m.handle(.left); m.handle(.left) }  // at the top of the range
                case .chord, .key, .keyList:
                    m.handle(.space)
                    XCTAssertEqual(recording.last, true, id)
                    for (k, mods) in try XCTUnwrap(Self.recorded[id], "no keys for \(id)") { m.handle(k, mods) }
                    XCTAssertEqual(recording.last, false, id)
                case .text, .chordList:
                    m.handle(.returnKey)
                    type(m, try XCTUnwrap(Self.typed[id], "no text for \(id)"))
                    m.handle(.returnKey)
                case .addressList, .presetTables, .alias:
                    continue  // their own tests below
                }
                XCTAssertNil(m.fieldErrors[stop], "\(id): \(m.fieldErrors[stop]?.message ?? "")")
                XCTAssertNotEqual(m.value(id), e.defaultValue, id)
                XCTAssertNotNil(ConfigEditor.value(in: fileText(), table: e.table, key: e.key), "\(id) written")
                XCTAssertEqual(e.value(in: try parsed()), m.value(id), "\(id): file → parser → window")
                XCTAssertTrue(m.isSet(id), id)
                XCTAssertEqual(cleared.last, id, "\(id): the menu / CLI override is dropped")
                m.handle(.delete, .command)
                XCTAssertNil(ConfigEditor.value(in: fileText(), table: e.table, key: e.key), "\(id) reset removes the line")
                XCTAssertEqual(m.value(id), e.defaultValue, id)
                visited += 1
            }
        }
        XCTAssertGreaterThan(visited, 35)
        XCTAssertGreaterThan(reloads, visited, "the app reads the file after each write")
    }

    func testKeyConflictSurfacesZE403AndWritesNothing() {
        let m = makeModel()
        focus(m, .field("keys.multi"))
        m.handle(.space)
        m.handle(.f)  // window hints
        XCTAssertEqual(m.fieldErrors[.field("keys.multi")]?.code, .ze403)
        XCTAssertTrue(m.message?.contains("ZE403") == true, m.message ?? "")
        XCTAssertFalse(FileManager.default.fileExists(atPath: config.path), "invalid result → nothing written")
        // a chord without ctrl / alt / cmd is not taken: recording goes on
        focus(m, .field("prefix"))
        m.handle(.space)
        m.handle(.p, .shift)
        XCTAssertEqual(m.interaction, .recording(id: "prefix", keys: []))
        m.handle(.escape)
        XCTAssertEqual(m.interaction, .browsing)
        XCTAssertEqual(m.value("prefix"), .text("alt+tab"))
    }

    func testDeleteTurnsOptionalKeysOffAndRequiredKeysToDefault() throws {
        let m = makeModel()
        focus(m, .field("focus.west"))
        m.handle(.delete)
        XCTAssertEqual(m.value("focus.west"), .text(""))
        XCTAssertNil(try parsed().focus[.west])
        XCTAssertTrue(fileText().contains("west = \"\""))
        focus(m, .field("keys.confirm"))
        m.handle(.space); m.handle(.y)
        XCTAssertEqual(m.value("keys.confirm"), .text("y"))
        m.handle(.delete)
        XCTAssertEqual(m.value("keys.confirm"), .text("space"))
        XCTAssertFalse(fileText().contains("confirm"))
    }

    func testCommentsAndUnknownKeysSurvive() throws {
        try "# my settings\nprefix = \"alt+tab\"  # keep me\n\n[overlay]\ndim = 0.25  # darker\nmystery = 1\n"
            .write(to: config, atomically: true, encoding: .utf8)
        let m = makeModel()
        focus(m, .field("overlay.dim"))
        m.handle(.right)
        XCTAssertEqual(fileText(), "# my settings\nprefix = \"alt+tab\"  # keep me\n\n[overlay]\ndim = 0.3  # darker\nmystery = 1\n")
        focus(m, .field("overlay.label_alpha"))
        m.handle(.left)
        XCTAssertTrue(fileText().hasSuffix("mystery = 1\nlabel_alpha = 0.8\n"), fileText())
    }

    func testTypedNumberAndCancel() throws {
        let m = makeModel()
        focus(m, .field("animation.duration_ms"))
        m.handle(.returnKey)
        XCTAssertEqual(m.interaction, .editingText(.field("animation.duration_ms")))
        XCTAssertFalse(m.handle(.digit4), "typing goes to the text field")
        type(m, "400")
        m.handle(.escape)
        XCTAssertEqual(m.interaction, .browsing)
        XCTAssertEqual(m.value("animation.duration_ms"), .int(250), "esc = nothing saved")
        m.handle(.returnKey); type(m, "400")
        m.handle(.tab)  // leaving the field saves (§24.2: no save button)
        XCTAssertEqual(try parsed().animationDurationMs, 400)
        XCTAssertEqual(m.focusedStop, .field("overlay.dim"))
        // a value the parser refuses shows on the field
        focus(m, .field("modal_timeout_ms"))
        m.handle(.returnKey); type(m, "0"); m.handle(.returnKey)
        XCTAssertEqual(m.fieldErrors[.field("modal_timeout_ms")]?.code, .ze402)
        XCTAssertEqual(try parsed().modalTimeoutMs, 3000)
    }

    func testUndoRestoresTheFile() throws {
        let m = makeModel()
        focus(m, .field("animation.mode"))
        m.handle(.right)  // ghost → live
        XCTAssertEqual(try parsed().animationMode, .live)
        m.handle(.right)  // → none
        m.handle(.z, .command)
        XCTAssertEqual(try parsed().animationMode, .live)
        m.handle(.z, .command)
        XCTAssertFalse(FileManager.default.fileExists(atPath: config.path), "the file did not exist before")
        m.handle(.z, .command)
        XCTAssertEqual(m.message, SettingsText.nothingToUndo)
    }

    // MARK: - keyboard traversal (§24.3)

    /// The window's stops = every registry key with a field (registry ⇔ parser is checked in Core) plus the
    /// non-config stops; tab visits each once per tab and wraps.
    func testEverySettingHasAField() {
        let m = makeModel()
        let fields = Set(SettingsTab.allCases.flatMap { m.stops($0) }.compactMap { s -> String? in
            if case .field(let id) = s { return id }; return nil
        })
        let expected = Set(SettingsRegistry.entries.filter { if case .alias = $0.kind { return false }; return true }.map(\.id))
        XCTAssertEqual(fields, expected, "missing: \(expected.subtracting(fields).sorted()) extra: \(fields.subtracting(expected).sorted())")
        // every field appears in exactly one tab
        let all = SettingsTab.allCases.flatMap { m.stops($0) }
        XCTAssertEqual(all.count, Set(all).count)
    }

    func testKeyboardTraversalVisitsEveryField() {
        let m = makeModel()
        for (i, tab) in SettingsTab.allCases.enumerated() {
            m.handle(PhysicalKey(name: String(i + 1))!, .command)
            XCTAssertEqual(m.tab, tab)
            let stops = m.stops(tab)
            XCTAssertFalse(stops.isEmpty, "\(tab)")
            var seen: [SettingsStop] = []
            for _ in stops { seen.append(m.focusedStop!); m.handle(.tab) }
            XCTAssertEqual(seen, stops, "\(tab) order")
            XCTAssertEqual(m.focusedStop, stops.first, "\(tab) wraps")
            m.handle(.tab, .shift)
            XCTAssertEqual(m.focusedStop, stops.last, "\(tab) shift+tab back")
        }
        XCTAssertEqual(m.stops(.general).prefix(3), [.field("prefix"), .field("overlay.show_on_prefix"), .loginItem])
        XCTAssertEqual(m.stops(.monitors), [.field("monitors.order"), .orderList, .button(.previewNumbers)])
        XCTAssertEqual(m.stops(.support), [.button(.sponsors), .button(.koFi), .button(.copyrightLink)])
    }

    func testSupportButtonsHiddenWithoutLinks() {
        var env = SettingsEnvironment()
        env.sponsorsURL = nil; env.koFiURL = URL(string: "https://ko-fi.com/x")
        var opened: [URL] = []
        env.openURL = { opened.append($0) }
        let m = SettingsModel(configURL: config, layoutsURL: layouts, environment: env)
        XCTAssertEqual(m.stops(.support), [.button(.koFi), .button(.copyrightLink)])
        m.handle(.digit8, .command)
        m.handle(.returnKey)
        XCTAssertEqual(opened, [URL(string: "https://ko-fi.com/x")!])
    }

    func testEscAndCmdWClose() {
        let m = makeModel()
        var closed = 0
        m.onClose = { closed += 1 }
        m.handle(.escape)
        m.handle(.w, .command)
        XCTAssertEqual(closed, 2)
        // esc inside a text field or a recording only leaves it
        focus(m, .field("gap")); m.handle(.returnKey); m.handle(.escape)
        focus(m, .field("prefix")); m.handle(.space); m.handle(.escape)
        XCTAssertEqual(closed, 2)
    }

    func testLoginItemAndButtons() {
        var env = SettingsEnvironment()
        var login = false
        var pressed: [String] = []
        env.loginItemEnabled = { login }
        env.setLoginItem = { login = $0; return nil }
        env.previewNumbers = { pressed.append("numbers") }
        env.makeReport = { pressed.append("report") }
        env.revealConfig = { pressed.append("reveal") }
        let m = SettingsModel(configURL: config, layoutsURL: layouts, environment: env)
        focus(m, .loginItem); m.handle(.space)
        XCTAssertTrue(login)
        focus(m, .button(.previewNumbers)); m.handle(.space)
        focus(m, .button(.makeReport)); m.handle(.returnKey)
        focus(m, .button(.revealConfig)); m.handle(.space)
        XCTAssertEqual(pressed, ["numbers", "report", "reveal"])
    }

    // MARK: - lists

    /// §16.24 ZP-98: typing an old 4-way digit address is refused with the new letters, not saved as another zone.
    func testOldQuarterDigitFavouriteIsRefused() throws {
        let m = makeModel()
        focus(m, .field("favorites.list"))
        m.handle(.returnKey); type(m, "1.3.24"); m.handle(.returnKey)
        XCTAssertEqual(m.fieldErrors[.field("favorites.list")]?.message, SettingsText.oldQuarterAddress("1.3.24", "zone 4 is now w", "1.3.2w"))
        XCTAssertTrue(try parsed().favorites.isEmpty, "nothing saved")
        m.handle(.returnKey); type(m, "1.3.2w"); m.handle(.returnKey)
        XCTAssertTrue(fileText().contains("list = [\"1.3.2w\"]"), fileText())
    }

    /// §16.24 (Task 3j review I1): entries the user did not touch are written back as the file has them — an old
    /// digit address is never redrawn in the grid's letters (`1.3.24` → `1.3.2q`), and its warning stays.
    func testUntouchedOldFavouritesStayVerbatimWhenOneIsAdded() throws {
        try "[favorites]\nlist = [\"1.3.24\", \"1.3.4\"]\n".write(to: config, atomically: true, encoding: .utf8)
        let m = makeModel()
        XCTAssertEqual(m.favorites, ["1.3.24", "1.3.4"], "shown as written")
        XCTAssertEqual(m.warnings, [QuarterKeys.favouritesWarning])
        focus(m, .field("favorites.list"))
        m.handle(.down); m.handle(.down)  // 「Add…」
        m.handle(.returnKey); type(m, "1.1.1"); m.handle(.returnKey)
        XCTAssertTrue(fileText().contains("list = [\"1.3.24\", \"1.3.4\", \"1.1.1\"]"), fileText())
        XCTAssertEqual(try ConfigurationLoader.load(url: config, layoutsURL: layouts).warnings, [QuarterKeys.favouritesWarning])
        XCTAssertEqual(m.warnings, [QuarterKeys.favouritesWarning])
    }

    func testUntouchedOldFavouritesStayVerbatimWhenMovedOrDeleted() throws {
        try "[favorites]\nlist = [\"1.3.24\", \"1.3.4\", \"1.3.12\"]\n".write(to: config, atomically: true, encoding: .utf8)
        let m = makeModel()
        focus(m, .field("favorites.list"))
        XCTAssertEqual(m.favoriteIndex, 0)
        m.handle(.down, .option)  // move 1.3.24 down
        XCTAssertTrue(fileText().contains("list = [\"1.3.4\", \"1.3.24\", \"1.3.12\"]"), fileText())
        XCTAssertEqual(m.favoriteIndex, 1)
        m.handle(.delete)  // 1.3.24 goes
        XCTAssertTrue(fileText().contains("list = [\"1.3.4\", \"1.3.12\"]"), fileText())
        XCTAssertEqual(try ConfigurationLoader.load(url: config, layoutsURL: layouts).warnings, [QuarterKeys.favouritesWarning])
    }

    /// The same for an old 6-way address (§16.20): `2.q.15` is not redrawn as `2.q.1w`.
    func testUntouchedOldSixWayFavouriteStaysVerbatim() throws {
        try "[favorites]\nlist = [\"2.q.15\", \"1.3.12\"]\n".write(to: config, atomically: true, encoding: .utf8)
        let m = makeModel()
        focus(m, .field("favorites.list"))
        m.handle(.down); m.handle(.down)
        m.handle(.returnKey); type(m, "1.1.1"); m.handle(.returnKey)
        XCTAssertTrue(fileText().contains("list = [\"2.q.15\", \"1.3.12\", \"1.1.1\"]"), fileText())
        XCTAssertEqual(try ConfigurationLoader.load(url: config, layoutsURL: layouts).warnings,
                       ["favorites: q zones follow 123/qwe since v1.1"])
    }

    /// Only the entry the user edited is rebuilt (in the grid's letters); the others stay as written.
    func testOnlyTheEditedFavouriteIsRebuilt() throws {
        try "[favorites]\nlist = [\"1.3.24\", \"2.q.15\"]\n".write(to: config, atomically: true, encoding: .utf8)
        let m = makeModel()
        focus(m, .field("favorites.list"))
        m.handle(.returnKey); XCTAssertEqual(m.text, "1.3.24", "the field opens with the written text")
        type(m, "1.3.2w"); m.handle(.returnKey)
        XCTAssertTrue(fileText().contains("list = [\"1.3.2w\", \"2.q.15\"]"), fileText())
        XCTAssertEqual(try ConfigurationLoader.load(url: config, layoutsURL: layouts).warnings,
                       ["favorites: q zones follow 123/qwe since v1.1"], "no old 4-way digit left")
    }

    /// M1: the window's warnings are judged after the layouts.toml merge too.
    func testWindowFavouriteWarningAfterTheLayoutsMerge() throws {
        try "[favorites]\nlist = [\"1.3.4\"]\n".write(to: config, atomically: true, encoding: .utf8)
        var c = LayoutsFile.Contents()
        c.presets[.three] = try PresetGrid(name: "quarters", rows: ["12", "34"])
        try LayoutsFile.save(c, url: layouts)
        XCTAssertEqual(makeModel().warnings, [])
    }

    func testFavouritesByKeyboard() throws {
        let m = makeModel()
        focus(m, .field("favorites.list"))
        m.handle(.returnKey); type(m, "1.3.12"); m.handle(.returnKey)  // 「Add…」 row
        m.handle(.down); m.handle(.returnKey); type(m, "2.q.1w"); m.handle(.returnKey)
        XCTAssertEqual(try parsed().favorites.map(\.text), ["1.3.12", "2.q.15"])
        XCTAssertTrue(fileText().contains("list = [\"1.3.12\", \"2.q.1w\"]"), "written in the grid's letters: \(fileText())")
        m.handle(.down); m.handle(.returnKey); type(m, "nope"); m.handle(.returnKey)
        XCTAssertNotNil(m.fieldErrors[.field("favorites.list")])
        m.handle(.up)  // 「Add…」 → the second
        XCTAssertEqual(m.favoriteIndex, 1)
        m.handle(.up, .option)  // move it up
        XCTAssertEqual(try parsed().favorites.map(\.text), ["2.q.15", "1.3.12"])
        XCTAssertEqual(m.favoriteIndex, 0)
        m.handle(.s)  // w / s while the list has focus
        XCTAssertEqual(m.favoriteIndex, 1)
        m.handle(.delete)
        XCTAssertEqual(try parsed().favorites.map(\.text), ["2.q.15"])
        m.handle(.up); m.handle(.x)
        XCTAssertTrue(try parsed().favorites.isEmpty)
        XCTAssertFalse(fileText().contains("list"), "an empty list is the default: the line goes")
    }

    /// §23.6 ZP-99: the Window modes tab is one mode picker (every monitor) and the pinned-zone policy — no per-monitor
    /// list; the picker writes `[window_mode] default` only.
    func testWindowModesTabIsOnePicker() throws {
        let m = makeModel()
        XCTAssertEqual(m.stops(.windowModes), [.field("window_mode.default"), .field("pinning.on_occupied")])
        XCTAssertNil(SettingsRegistry.entry("window_mode.per_monitor"))
        focus(m, .field("window_mode.default"))
        m.handle(.right); m.handle(.right)  // normal → magnet → locked
        XCTAssertEqual(try parsed().windowMode, .locked)
        XCTAssertEqual(fileText(), "[window_mode]\ndefault = \"locked\"\n")
        m.handle(.delete, .command)
        XCTAssertEqual(try parsed().windowMode, .normal)
        XCTAssertFalse(fileText().contains("default"), fileText())
    }

    func testMonitorOrderListByKeyboard() throws {
        let m = makeModel()
        focus(m, .orderList)
        XCTAssertEqual(m.orderedDisplays.map(\.id), ["L", "M", "B"])
        m.handle(.down)  // M
        m.handle(.up, .option)
        XCTAssertEqual(try LayoutsFile.load(url: layouts).order, .uuids(["M", "L", "B"]))
        XCTAssertEqual(m.orderedDisplays.map(\.id), ["M", "L", "B"])
        XCTAssertEqual(m.orderIndex, 0, "the selection moves with the monitor")
        m.handle(.x)
        XCTAssertNil(try LayoutsFile.load(url: layouts).order)
        // a fixed rule locks the list; choosing custom again unlocks it
        focus(m, .field("monitors.order"))
        m.handle(.right)  // custom → left-to-right
        XCTAssertTrue(m.orderLocked)
        focus(m, .orderList)
        m.handle(.down, .option)
        XCTAssertEqual(m.message, SettingsText.orderLocked)
        XCTAssertNil(try LayoutsFile.load(url: layouts).order)
        focus(m, .field("monitors.order"))
        m.handle(.left)
        XCTAssertFalse(m.orderLocked)
        XCTAssertFalse(fileText().contains("order"))
    }

    // MARK: - splits (§24.4: the in-window editor on the overlay editor's Core rules)

    /// The same keys in the overlay split editor and in the window's editor write the same `layouts.toml`.
    func testWindowAndOverlayEditorsWriteTheSameLayouts() throws {
        // overlay: prefix → monitor 2 → t → z → one more column → paint → weights → save
        let overlayDir = dir.appendingPathComponent("overlay")
        let r = Rig(); let o = FakeOverlay()
        var now: Millis = 1_000
        let s = SessionController(service: r.service, overlay: o, feedback: r.fb, clock: { now }, configuration: .defaults)
        s.layoutsURL = overlayDir.appendingPathComponent("layouts.toml")
        r.ax.focused = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300))
        func tap(_ k: PhysicalKey, _ mods: Modifiers = []) {
            now += 10; s.handle(.keyDown(KeyStroke(key: k, modifiers: mods), at: now))
            now += 10; s.handle(.keyUp(k, at: now))
        }
        let editKeys: [(PhysicalKey, Modifiers)] = [(.d, []), (.d, []), (.s, []), (.space, []), (.d, []), (.d, [.shift]),
                                                    (.digit2, []), (.space, []), (.e, []), (.space, [])]
        tap(.tab, .option); tap(.digit2); tap(.t); tap(.z)
        for (k, mods) in editKeys { tap(k, mods) }
        let overlayText = try String(contentsOf: overlayDir.appendingPathComponent("layouts.toml"), encoding: .utf8)

        // window: Layouts tab → slot z (three rows down) → return → the same keys
        let m = makeModel()
        focus(m, .field("presets.*"))
        m.handle(.s); m.handle(.s); m.handle(.s)
        XCTAssertEqual(m.slot, .z)
        m.handle(.returnKey)
        guard case .splitEditor(.z, let editor) = m.interaction else { return XCTFail("editor: \(m.interaction)") }
        XCTAssertEqual(editor.stage, .size)
        for (k, mods) in editKeys { XCTAssertTrue(m.handle(k, mods)) }
        XCTAssertEqual(m.interaction, .browsing, "saved")
        let windowText = try String(contentsOf: layouts, encoding: .utf8)
        XCTAssertEqual(windowText, overlayText)
        XCTAssertNotNil(try parsed().presets[.z])
    }

    func testSlotActions() throws {
        let m = makeModel()
        focus(m, .field("presets.*"))
        m.handle(.d)  // slot 2
        m.handle(.v)  // copy into z
        XCTAssertEqual(m.slot, .z)
        XCTAssertEqual(try parsed().presets[.z]?.rowSpecs, DefaultPresets.all[.two]?.rowSpecs)
        m.handle(.r); type(m, "halves"); m.handle(.returnKey)
        XCTAssertEqual(try parsed().presets[.z]?.name, "halves")
        m.handle(.x)
        XCTAssertNil(try parsed().presets[.z])
        // esc inside the editor goes back a stage, then closes the editor — never the window
        var closed = false
        m.onClose = { closed = true }
        m.handle(.returnKey); m.handle(.space)
        guard case .splitEditor(_, let e) = m.interaction else { return XCTFail() }
        XCTAssertEqual(e.stage, .paint)
        m.handle(.escape); m.handle(.escape)
        XCTAssertEqual(m.interaction, .browsing)
        XCTAssertFalse(closed)
        // a slot config.toml sets: locked; x removes the table
        try "[presets.x]\nname = \"mine\"\ngrid = [\"1 2\"]\n".write(to: config, atomically: true, encoding: .utf8)
        m.refresh()
        m.handle(.right)  // z → x
        XCTAssertTrue(m.slotInConfig(.x))
        m.handle(.returnKey)
        XCTAssertEqual(m.interaction, .browsing)
        XCTAssertEqual(m.message, SettingsText.slotLocked(.x))
        m.handle(.x)
        XCTAssertFalse(fileText().contains("presets.x"))
        XCTAssertFalse(m.slotInConfig(.x))
    }

    // MARK: - the event tap while recording

    func testSessionLetsChordsThroughWhileRecording() {
        let r = Rig(); let o = FakeOverlay()
        let s = SessionController(service: r.service, overlay: o, feedback: r.fb, clock: { 1_000 }, configuration: .defaults)
        var recordingNow = true
        s.passThrough = { recordingNow }
        XCTAssertFalse(s.handle(.keyDown(KeyStroke(key: .tab, modifiers: .option), at: 1_000)), "the prefix reaches the window")
        XCTAssertTrue(s.isIdle)
        recordingNow = false
        XCTAssertTrue(s.handle(.keyDown(KeyStroke(key: .tab, modifiers: .option), at: 1_010)))
        XCTAssertFalse(s.isIdle)
    }
}
