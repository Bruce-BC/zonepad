import AppKit
import XCTest
import ZonepadCore
@testable import ZonepadKit

/// Task 11 fix round 1 (review I2–I4 and minors): the recording ends when the window loses the keyboard, the keyboard
/// goes back to the app it came from, key forms the line editor cannot change are refused (never a false 「Saved」),
/// a broken file is blamed on the file, undo puts back one key, overrides drop only for what changed, repeats never
/// write, the left-hand aliases, system chords are not recorded.
final class SettingsFixRound1Tests: XCTestCase {
    var dir: URL!
    var config: URL { dir.appendingPathComponent("config.toml") }
    var layouts: URL { dir.appendingPathComponent("layouts.toml") }
    var recording: [Bool] = []
    var cleared: [(id: String, old: SettingValue, new: SettingValue)] = []
    var restored: [String] = []
    var beeps = 0

    override func setUp() {
        dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("zp-fix1-\(UUID().uuidString.prefix(8))")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        recording = []; cleared = []; restored = []; beeps = 0
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func makeModel(_ text: String? = nil) throws -> SettingsModel {
        if let text { try text.write(to: config, atomically: true, encoding: .utf8) }
        var env = SettingsEnvironment()
        env.displays = { [FakeDisplays.left, FakeDisplays.mid, FakeDisplays.builtin] }
        env.setRecording = { [unowned self] in self.recording.append($0) }
        env.beep = { [unowned self] in self.beeps += 1 }
        env.clearOverride = { [unowned self] id, old, new in
            self.cleared.append((id, old, new))
            return { [unowned self] in self.restored.append(id) }
        }
        return SettingsModel(configURL: config, layoutsURL: layouts, environment: env)
    }

    func fileText() -> String { (try? String(contentsOf: config, encoding: .utf8)) ?? "" }
    func parsed() throws -> ZonepadConfiguration { try ConfigurationLoader.load(url: config, layoutsURL: layouts).0 }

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

    // MARK: - Important 2: the recording ends when the window loses the keyboard

    func testResignKeyEndsARecording() throws {
        let m = try makeModel()
        let c = SettingsWindowController(model: m)
        focus(m, .field("prefix"))
        m.handle(.space)
        XCTAssertEqual(recording, [true])
        c.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
        XCTAssertEqual(recording, [true, false], "zonepad's chords are its own again")
        XCTAssertEqual(m.interaction, .browsing)
        // not recording: nothing to stop, a text being typed stays
        c.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
        XCTAssertEqual(recording, [true, false])
        focus(m, .field("report.issues_repo"))
        m.handle(.returnKey)
        c.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
        XCTAssertEqual(m.interaction, .editingText(.field("report.issues_repo")))
        m.handle(.escape)
        // closing ends a recording too
        focus(m, .field("prefix"))
        m.handle(.space)
        c.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        XCTAssertEqual(recording.last, false)
    }

    // MARK: - Important 4: the keyboard goes back to the app it came from

    func testClosingGivesTheKeyboardBack() throws {
        let m = try makeModel()
        let c = SettingsWindowController(model: m)
        var log: [String] = []
        var frontmost: String? = "Terminal"
        c.keyboardReturn = .init(capture: { frontmost.map { app in { log.append("activate \(app)") } } },
                                 hideApp: { log.append("hide") })
        c.willShow()
        frontmost = "zonepad"  // a second show while open does not take zonepad as the app to go back to
        c.willShow()
        c.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        XCTAssertEqual(log, ["activate Terminal"])
        c.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        XCTAssertEqual(log, ["activate Terminal"], "once per opening")
        // nobody to go back to (zonepad itself was frontmost): the app hides
        frontmost = nil
        c.willShow()
        c.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        XCTAssertEqual(log, ["activate Terminal", "hide"])
    }

    // MARK: - Important 3: forms the line editor cannot change

    func testSubTableInlineAndDottedFormsAreRefusedNotSaved() throws {
        let sub = "[window_mode.per_monitor]\n\"M\" = \"magnet\"\n"
        var m = try makeModel(sub)
        XCTAssertTrue(m.isSet("window_mode.per_monitor"), "a value in a form the editor does not see still counts as set")
        focus(m, .field("window_mode.per_monitor"))
        m.handle(.down)  // M
        m.handle(.right)
        XCTAssertEqual(m.message, SettingsText.formNotEditable("window_mode.per_monitor"))
        XCTAssertNotNil(m.fieldErrors[.field("window_mode.per_monitor")])
        XCTAssertEqual(fileText(), sub)
        m.handle(.delete, .command)
        XCTAssertEqual(m.message, SettingsText.formNotEditable("window_mode.per_monitor"), "never 「Saved」 for nothing")
        XCTAssertEqual(fileText(), sub)
        XCTAssertTrue(cleared.isEmpty)

        let inline = "overlay = { dim = 0.3 }\n"
        m = try makeModel(inline)
        focus(m, .field("overlay.dim"))
        m.handle(.right)
        XCTAssertEqual(m.message, SettingsText.formNotEditable("overlay.dim"))
        XCTAssertEqual(fileText(), inline)
        m.handle(.delete, .command)
        XCTAssertEqual(m.message, SettingsText.formNotEditable("overlay.dim"))
        XCTAssertEqual(fileText(), inline)

        let dotted = "overlay.dim = 0.3\n"
        m = try makeModel(dotted)
        focus(m, .field("overlay.label_alpha"))
        m.handle(.left)
        XCTAssertEqual(m.message, SettingsText.formNotEditable("overlay.label_alpha"))
        XCTAssertEqual(fileText(), dotted)
        // the dotted key itself is a line the editor sees: it changes in place
        focus(m, .field("overlay.dim"))
        m.handle(.right)
        XCTAssertEqual(fileText(), "overlay.dim = 0.35\n")
        XCTAssertEqual(m.message, SettingsText.saved("overlay.dim"))
    }

    // MARK: - Minor 2 · 9: the file's own error · no change

    func testBrokenFileIsBlamedOnTheFile() throws {
        let broken = "gap = 1\n[overlay\n"
        let m = try makeModel(broken)
        focus(m, .field("gap"))
        m.handle(.right)
        let e = try XCTUnwrap(m.fileError)
        XCTAssertEqual(m.message, SettingsText.fileBroken(e))
        XCTAssertTrue(m.message!.contains("config.toml itself") && m.message!.contains(e.code.rawValue), m.message!)
        XCTAssertTrue(m.message!.contains("line 2"), m.message!)
        XCTAssertNil(m.fieldErrors[.field("gap")], "not the field's fault")
        XCTAssertEqual(fileText(), broken)
    }

    func testNoChangeIsNotSaved() throws {
        let m = try makeModel()
        focus(m, .field("gap"))
        m.handle(.delete, .command)  // already the default
        XCTAssertEqual(m.message, SettingsText.noChange)
        XCTAssertFalse(FileManager.default.fileExists(atPath: config.path))
        XCTAssertTrue(cleared.isEmpty, "no change, no override dropped")
        m.handle(.z, .command)
        XCTAssertEqual(m.message, SettingsText.nothingToUndo, "nothing written, nothing to undo")
    }

    // MARK: - Minor 3: undo puts back one key

    func testUndoKeepsEditsMadeOutsideTheWindow() throws {
        let m = try makeModel("# mine\n")
        focus(m, .field("gap"))
        m.handle(.right)
        XCTAssertTrue(fileText().contains("gap = "))
        try (fileText() + "cursor_follows_focus = true\n").write(to: config, atomically: true, encoding: .utf8)  // by hand
        m.handle(.z, .command)
        XCTAssertEqual(m.message, SettingsText.undone)
        XCTAssertEqual(fileText(), "# mine\ncursor_follows_focus = true\n", "only gap went back")
        // a layouts.toml write changed outside the window since: undo refuses (the file stays)
        focus(m, .field("presets.*"))
        m.handle(.down); m.handle(.down); m.handle(.down)  // z
        m.handle(.returnKey)
        m.handle(.space); m.handle(.space); m.handle(.space)  // size → zones → weights → save
        XCTAssertNotNil(try parsed().presets[.z])
        let edited = (try String(contentsOf: layouts, encoding: .utf8)) + "# hand edit\n"
        try edited.write(to: layouts, atomically: true, encoding: .utf8)
        m.handle(.z, .command)
        XCTAssertEqual(m.message, SettingsText.undoChangedOutside("layouts.toml"))
        XCTAssertEqual(try String(contentsOf: layouts, encoding: .utf8), edited)
    }

    // MARK: - Minor 4: overrides drop only for what changed and come back with undo

    func testOverrideDropsOnlyOnChangeAndUndoRestoresIt() throws {
        let m = try makeModel()
        focus(m, .field("pinning.enabled"))
        m.handle(.space)
        XCTAssertEqual(cleared.map(\.id), ["pinning.enabled"])
        XCTAssertEqual(cleared[0].old, .bool(true)); XCTAssertEqual(cleared[0].new, .bool(false))
        m.handle(.z, .command)
        XCTAssertEqual(restored, ["pinning.enabled"])
        // the per-monitor map: old and new say which monitor changed
        focus(m, .field("window_mode.per_monitor"))
        m.handle(.down); m.handle(.right)  // M → normal
        XCTAssertEqual(cleared.last?.old, .map([:])); XCTAssertEqual(cleared.last?.new, .map(["M": "normal"]))
    }

    func testOnlyTheChangedModeKeyLeavesTheSavedModes() {
        let config = WindowModeTable(default: .normal, perMonitor: ["L": .locked])
        let saved = WindowModeTable(default: .magnet, perMonitor: ["M": .locked, "B": .magnet])
        XCTAssertEqual(saved.returning(defaultMode: true, monitors: [], to: config),
                       WindowModeTable(default: .normal, perMonitor: ["M": .locked, "B": .magnet]))
        XCTAssertEqual(saved.returning(defaultMode: false, monitors: ["M", "L"], to: config),
                       WindowModeTable(default: .magnet, perMonitor: ["L": .locked, "B": .magnet]))
        // the service: one monitor's saved mode goes, the rest stay; the returned closure puts them back
        let r = Rig()
        let modes = r.service.modes
        modes.modeStore = WindowModeStore(url: dir.appendingPathComponent("modes.json"))
        modes.setMode(.locked, monitor: 1)
        modes.setMode(.magnet, monitor: 2)
        XCTAssertNil(modes.dropSaved(defaultMode: true, monitors: []), "the default was not saved over")
        let back = modes.dropSaved(defaultMode: false, monitors: ["L"])
        XCTAssertEqual(modes.modes(), [.normal, .magnet, .normal])
        XCTAssertEqual(modes.source, "saved")
        back?()
        XCTAssertEqual(modes.modes(), [.locked, .magnet, .normal])
        // the app's wiring: pins come back as they were
        r.service.pins.enabledOverride = false
        let undo = AppController.clearOverride("pinning.enabled", old: .bool(true), new: .bool(false), service: r.service)
        XCTAssertNil(r.service.pins.enabledOverride)
        undo?()
        XCTAssertEqual(r.service.pins.enabledOverride, false)
        XCTAssertNil(AppController.clearOverride("pinning.on_occupied", old: .text("swap"), new: .text("block"), service: r.service))
    }

    // MARK: - Minor 5: reset takes the alias too

    func testResetRemovesTheAlias() throws {
        var m = try makeModel("[multi]\nkey = \"m\"\n")
        XCTAssertEqual(m.value("keys.multi"), .text("m"))
        focus(m, .field("keys.multi"))
        m.handle(.delete, .command)
        XCTAssertEqual(m.value("keys.multi"), .text("g"))
        XCTAssertFalse(fileText().contains("key ="), fileText())
        XCTAssertEqual(m.message, SettingsText.saved("keys.multi"))
        // shift+x (the left-hand reset) does the same
        m = try makeModel("[multi]\nkey = \"m\"\n")
        focus(m, .field("keys.multi"))
        m.handle(.x, .shift)
        XCTAssertEqual(m.value("keys.multi"), .text("g"))
    }

    // MARK: - Minor 6: repeats never write

    func testHeldKeyRepeatsDoNotWrite() throws {
        let m = try makeModel()
        focus(m, .field("animation.duration_ms"))
        m.handle(.right)
        XCTAssertEqual(try parsed().animationDurationMs, 275)
        for _ in 0..<20 { m.handle(.right, isRepeat: true) }
        XCTAssertEqual(try parsed().animationDurationMs, 275, "a held arrow steps once")
        m.handle(.z, .command)
        XCTAssertFalse(fileText().contains("duration_ms"), "one undo step")
        // repeats still move the focus and list selections
        let before = m.focusIndex
        m.handle(.tab, isRepeat: true)
        XCTAssertEqual(m.focusIndex, before + 1)
        // a held key is not recorded twice
        focus(m, .field("keys.session_focus"))
        m.handle(.space)
        m.handle(.y); m.handle(.y, isRepeat: true)
        XCTAssertEqual(m.interaction, .recording(id: "keys.session_focus", keys: ["y"]))
        m.handle(.escape)
    }

    // MARK: - Minor 7: left-hand aliases

    func testLeftHandAliases() throws {
        let m = try makeModel()
        focus(m, .field("focus.west"))
        m.handle(.x)  // = delete: an optional chord goes off
        XCTAssertNil(try parsed().focus[.west])
        m.handle(.x, .shift)  // = cmd+delete: back to the default
        XCTAssertEqual(try parsed().focus[.west], KeyChord(modifiers: .option, key: .a))
        focus(m, .field("report.issues_repo"))
        m.handle(.returnKey); m.text = "someone/x"; m.handle(.returnKey)
        m.handle(.x)
        XCTAssertEqual(m.value("report.issues_repo"), .text(""))
        XCTAssertTrue(SettingsText.hintBrowse.contains("⇧X"))
        XCTAssertTrue(SettingsText.hint(for: .chord(optional: true)).contains("x"))
    }

    // MARK: - Minor 8: system chords

    func testSystemChordsAreNotRecorded() throws {
        let m = try makeModel()
        focus(m, .field("prefix"))
        m.handle(.space)
        for (k, mods): (PhysicalKey, Modifiers) in [(.w, .command), (.q, .command), (.tab, .command), (.space, .command),
                                                    (.h, .command), (.m, .command), (.grave, .command), (.v, .command),
                                                    (.escape, [.command, .option]), (.space, .control)] {
            m.handle(k, mods)
            XCTAssertEqual(m.interaction, .recording(id: "prefix", keys: []), "\(k.name) refused, still recording")
            XCTAssertEqual(m.message, SettingsText.systemChord(KeyChord(modifiers: mods, key: k).text))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: config.path))
        m.handle(.z, [.control, .option])
        XCTAssertEqual(try parsed().prefix, KeyChord(modifiers: [.control, .option], key: .z))
    }
}
