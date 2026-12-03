import AppKit
import XCTest
import ZonepadCore
@testable import ZonepadKit

/// Task 11 fix round 2 (re-review 1): an unreadable config.toml is never written over or deleted (N1), written
/// focus directions on one chord step aside (N2), the stepped-aside field's reset (N3), undo and read-back never
/// overwrite an edit made outside the window (N4 · N5), footer and list reset (N6), the keyboard goes to the app
/// used last (N7), override notes (N9).
final class SettingsFixRound2Tests: XCTestCase {
    var dir: URL!
    var config: URL { dir.appendingPathComponent("config.toml") }
    var layouts: URL { dir.appendingPathComponent("layouts.toml") }
    var beeps = 0

    override func setUp() {
        dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("zp-fix2-\(UUID().uuidString.prefix(8))")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        beeps = 0
    }
    override func tearDown() {
        try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: config.path)
        try? FileManager.default.removeItem(at: dir)
    }

    func makeModel() -> SettingsModel {
        var env = SettingsEnvironment()
        env.displays = { [FakeDisplays.left, FakeDisplays.mid, FakeDisplays.builtin] }
        env.beep = { [unowned self] in self.beeps += 1 }
        return SettingsModel(configURL: config, layoutsURL: layouts, environment: env)
    }

    func fileText() -> String { (try? String(contentsOf: config, encoding: .utf8)) ?? "" }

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

    // MARK: - N1

    /// A Latin-1 byte and a file without read permission: the window shows the loader's error, refuses every save,
    /// reset and undo, and the bytes stay.
    func testUnreadableFileIsNeverWrittenOrDeleted() throws {
        let latin1 = Data("# caf".utf8) + Data([0xE9]) + Data("\ngap = 2\ncursor_follows_focus = true\n".utf8)
        for permissions in [0o644, 0o000] {
            try latin1.write(to: config)
            try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: config.path)
            let m = makeModel()
            let e = try XCTUnwrap(m.fileError, "\(permissions)")
            XCTAssertTrue(e.message.hasPrefix("cannot read "), e.message)
            XCTAssertThrowsError(try ConfigurationLoader.load(url: config, layoutsURL: nil)) { le in
                XCTAssertEqual((le as! ConfigError).code, e.code); XCTAssertEqual((le as! ConfigError).message, e.message)
            }
            focus(m, .field("overlay.dim"))
            m.handle(.right)
            XCTAssertEqual(m.message, SettingsText.fileBroken(e))
            focus(m, .field("gap"))
            m.handle(.delete, .command)
            XCTAssertEqual(m.message, SettingsText.fileBroken(e))
            m.handle(.x, .shift)
            m.handle(.z, .command)
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: config.path)
            XCTAssertEqual(try Data(contentsOf: config), latin1, "bytes untouched (\(permissions))")
        }
    }

    /// Undo after the file became unreadable (it was readable when the window wrote): refused, bytes stay.
    func testUndoRefusedWhenTheFileBecameUnreadable() throws {
        let m = makeModel()
        focus(m, .field("gap"))
        m.handle(.right)
        XCTAssertTrue(FileManager.default.fileExists(atPath: config.path))
        let bytes = Data("gap = ".utf8) + Data([0xE9]) + Data("\n".utf8)
        try bytes.write(to: config)
        m.handle(.z, .command)
        XCTAssertEqual(try Data(contentsOf: config), bytes, "not deleted, not rewritten")
        XCTAssertTrue(m.message?.hasPrefix("Cannot undo") == true, m.message ?? "")
    }

    /// M2: a refused undo keeps its step — once the file can be read again, the same undo goes through.
    func testRefusedUndoKeepsItsStep() throws {
        try "gap = 2\n".write(to: config, atomically: true, encoding: .utf8)
        let m = makeModel()
        focus(m, .field("gap"))
        m.handle(.right)  // 2 → 3
        let saved = try Data(contentsOf: config)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: config.path)
        m.handle(.z, .command)
        XCTAssertTrue(m.message?.hasPrefix("Cannot undo") == true, m.message ?? "")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: config.path)
        XCTAssertEqual(try Data(contentsOf: config), saved)
        m.handle(.z, .command)
        XCTAssertEqual(m.message, SettingsText.undone)
        XCTAssertEqual(fileText(), "gap = 2\n")
    }

    // MARK: - N4 · N5

    func testUndoLeavesAKeyChangedOutsideTheWindow() throws {
        try "gap = 2\n".write(to: config, atomically: true, encoding: .utf8)
        let m = makeModel()
        focus(m, .field("gap"))
        m.handle(.right)  // 2 → 3
        XCTAssertEqual(fileText(), "gap = 3\n")
        try "gap = 9\n".write(to: config, atomically: true, encoding: .utf8)  // by hand, the same key
        m.handle(.z, .command)
        XCTAssertEqual(m.message, SettingsText.undoChangedOutside("config.toml"))
        XCTAssertEqual(fileText(), "gap = 9\n")
    }

    func testReadBackMismatchNeverRestores() throws {
        try "gap = 2\n".write(to: config, atomically: true, encoding: .utf8)
        let m = makeModel()
        m.afterWrite = { url in try? "gap = 7\n".write(to: url, atomically: true, encoding: .utf8) }  // saved in between
        focus(m, .field("gap"))
        m.handle(.right)
        XCTAssertEqual(fileText(), "gap = 7\n", "the other save stays")
        XCTAssertEqual(m.message, SettingsText.readBackDiffers(config.path))
        XCTAssertFalse(m.message!.contains("original is back"), "M1: nothing is put back")
        m.afterWrite = nil
        m.handle(.z, .command)
        XCTAssertEqual(m.message, SettingsText.nothingToUndo, "no undo step for a write that did not hold")
    }

    // MARK: - N2 · N3

    func testWrittenFocusDirectionsOnOneChordStepAside() throws {
        let (c, w) = try ConfigurationLoader.parse("[focus]\neast = \"ctrl+h\"\nwest = \"ctrl+h\"\nnorth = \"ctrl+h\"\n")
        XCTAssertEqual(c.focus[.west], KeyChord(modifiers: .control, key: .h), "west comes first (west → south → north → east)")
        XCTAssertNil(c.focus[.north]); XCTAssertNil(c.focus[.east])
        XCTAssertEqual(c.focus[.south], KeyChord(modifiers: .option, key: .j))  // §20.3 default
        XCTAssertEqual(w.filter { $0.hasPrefix("focus.north:") || $0.hasPrefix("focus.east:") }.count, 2, "\(w)")
    }

    func testResetOnASteppedAsideFieldSaysWhy() throws {
        try "[focus_control]\nprefix = \"alt+h\"\n".write(to: config, atomically: true, encoding: .utf8)  // §20.3
        let m = makeModel()
        XCTAssertEqual(m.value("focus.west"), .text(""))
        XCTAssertNotNil(m.stepAsideNote("focus.west"))
        focus(m, .field("focus.west"))
        m.handle(.delete, .command)
        XCTAssertEqual(m.message, m.stepAsideNote("focus.west"))
        XCTAssertFalse(m.message!.contains("sub-table"))
        XCTAssertEqual(fileText(), "[focus_control]\nprefix = \"alt+h\"\n")
    }

    // MARK: - N6

    func testShiftXOnAListRefusesTheWholeListReset() throws {
        try "[favorites]\nlist = [\"1.3.12\", \"2.1.1\"]\n".write(to: config, atomically: true, encoding: .utf8)
        let m = makeModel()
        focus(m, .field("favorites.list"))
        m.handle(.x, .shift)
        XCTAssertEqual(m.favorites.count, 2, "shift+x is one shift from x (one item): refused")
        XCTAssertEqual(beeps, 1)
        XCTAssertEqual(m.message, SettingsText.listResetNeedsCommand)
        m.handle(.delete, .command)
        XCTAssertTrue(m.favorites.isEmpty, "cmd+delete still resets the list")
        for kind: SettingKind in [.addressList] { XCTAssertTrue(SettingsText.hint(for: kind).contains("x"), "\(kind)") }
    }

    func testFooterFitsTheWindow() {
        let m = makeModel()
        for stage in [SplitEditorStage.size, .paint, .weights] { XCTAssertTrue(HintBar.fits(SettingsText.hintSplit(stage))) }
        XCTAssertTrue(HintBar.fits(SettingsText.hintEditing)); XCTAssertTrue(HintBar.fits(SettingsText.hintRecording))
        for tab in SettingsTab.allCases {
            m.select(tab: tab)
            for _ in m.currentStops {
                let hint = HintBar.text(for: m)
                XCTAssertTrue(HintBar.fits(hint), "\(tab) \(String(describing: m.focusedStop)): \(hint)")
                m.handle(.tab)
            }
        }
    }

    // MARK: - N7

    func testKeyboardGoesToTheAppUsedLast() throws {
        let m = makeModel()
        let c = SettingsWindowController(model: m)
        var log: [String] = []
        var running: Set<pid_t> = [101, 102]
        var observing = 0
        c.keyboardReturn = .init(
            frontmost: { 101 },
            isZonepad: { $0 == 1 },
            isRunning: { running.contains($0) },
            activate: { log.append("activate \($0)") },
            hideApp: { log.append("hide") },
            observe: { _ in observing += 1; return { observing -= 1 } })
        c.willShow()
        XCTAssertEqual(observing, 1)
        c.appActivated(102)  // the user went to B …
        c.appActivated(1)  // … and came back to the window
        c.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        XCTAssertEqual(log, ["activate 102"])
        XCTAssertEqual(observing, 0, "activations are followed only while the window is open")
        // the app quit since: hide
        c.willShow()
        running.remove(101)
        c.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        XCTAssertEqual(log, ["activate 102", "hide"])
        // activations while closed are not followed
        c.appActivated(103)
        c.willShow()
        c.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        XCTAssertEqual(log, ["activate 102", "hide", "hide"], "101 is gone; 103 came while the window was closed")
    }

    // MARK: - N9

    func testOverrideNotesSayWhatGoes() {
        XCTAssertTrue(SettingsText.modeOverrideNote.contains("drops the menu mode"))
        XCTAssertFalse(SettingsText.modeOverrideNote.contains("monitor "), "§23.6: one mode, no per-monitor wording")
        XCTAssertFalse(SettingsText.modeOverrideNote.contains("saving here drops it"))
    }
}
