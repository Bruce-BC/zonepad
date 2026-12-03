import AppKit
import SwiftUI
import XCTest
import ZonepadCore
@testable import ZonepadKit

/// spec §24: the settings window drawn offscreen. `ZONEPAD_RENDER_SETTINGS=<folder>` writes every tab (light and
/// dark) and the editing states as PNGs for review; without it one tab is drawn as a smoke test.
final class SettingsRenderTests: XCTestCase {
    var dir: URL!

    override func setUp() {
        dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("zp-render-\(UUID().uuidString.prefix(8))")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    /// `language`: the `[general] language` line, so the picker and the text agree (Task 11b review M6).
    func makeModel(language: Language = .en) throws -> SettingsModel {
        let config = dir.appendingPathComponent("config.toml")
        let general = language == .en ? "" : "\n[general]\nlanguage = \"\(language.rawValue)\"\n"
        try """
        # rendered sample
        prefix = "alt+tab"
        \(general)

        [overlay]
        dim = 0.3

        [favorites]
        list = ["1.3.12", "2.q.1w"]

        [window_mode]
        default = "magnet"
        """.write(to: config, atomically: true, encoding: .utf8)
        var env = SettingsEnvironment()
        env.displays = { [FakeDisplays.left, FakeDisplays.mid, FakeDisplays.builtin] }
        env.overrideNote = { $0 == "pinning.enabled" ? SettingsText.pinsOverrideNote(on: false) : nil }
        env.sponsorsURL = URL(string: "https://github.com/sponsors/example")
        env.koFiURL = URL(string: "https://ko-fi.com/example")
        env.buildCommit = "abc1234"
        let m = SettingsModel(configURL: config, layoutsURL: dir.appendingPathComponent("layouts.toml"), environment: env)
        try LayoutsFile.save(LayoutsFile.Contents(presets: [.z: try PresetGrid(name: "main-left", rows: ["1 1 2", "1 1 3"])]),
                             url: dir.appendingPathComponent("layouts.toml"))
        m.refresh()
        return m
    }

    func testRendersATab() throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("no window server") }
        let m = try makeModel()
        let rep = try XCTUnwrap(SettingsWindowController.render(model: m, appearance: .aqua))
        XCTAssertEqual(rep.pixelsWide > 0, true)
        // not blank: some pixels differ from the corner's
        let corner = rep.colorAt(x: 1, y: 1)
        var differs = 0
        for x in stride(from: 0, to: rep.pixelsWide, by: 37) {
            for y in stride(from: 0, to: rep.pixelsHigh, by: 41) where rep.colorAt(x: x, y: y) != corner { differs += 1 }
        }
        XCTAssertGreaterThan(differs, 20)
    }

    func testWriteReviewPNGs() throws {
        guard let out = ProcessInfo.processInfo.environment["ZONEPAD_RENDER_SETTINGS"] else { throw XCTSkip("set ZONEPAD_RENDER_SETTINGS") }
        let folder = URL(fileURLWithPath: out, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let m = try makeModel()
        func save(_ name: String, _ appearance: NSAppearance.Name) throws {
            let rep = try XCTUnwrap(SettingsWindowController.render(model: m, appearance: appearance))
            try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent(name + ".png"))
        }
        for (i, tab) in SettingsTab.allCases.enumerated() {
            m.handle(PhysicalKey(name: String(i + 1))!, .command)
            m.handle(.tab)  // the second stop has focus (shows the focus ring)
            try save("\(i + 1)-\(tab.rawValue)-light", .aqua)
            try save("\(i + 1)-\(tab.rawValue)-dark", .darkAqua)
        }
        // states: recording a chord, typing a number, the split editor, the order list
        m.handle(.digit2, .command); m.handle(.space)
        try save("state-recording-dark", .darkAqua)
        m.handle(.escape)
        m.handle(.digit6, .command); m.handle(.tab); m.handle(.returnKey)
        try save("state-typing-light", .aqua)
        m.handle(.escape)
        m.handle(.digit3, .command); m.handle(.s); m.handle(.s); m.handle(.s); m.handle(.returnKey)
        m.handle(.space); m.handle(.d, .shift)
        try save("state-split-editor-dark", .darkAqua)
        m.handle(.space)
        try save("state-split-weights-light", .aqua)
        m.handle(.escape); m.handle(.escape); m.handle(.escape)
        m.handle(.digit5, .command); m.handle(.tab); m.handle(.down)
        try save("state-order-light", .aqua)
        // §16.24: the split editor on the default slot 3 (1 2 / q w)
        m.handle(.digit3, .command)
        for k in [PhysicalKey.w, .w, .w, .a, .a, .d, .d] { m.handle(k) }
        m.handle(.returnKey)
        try save("state-split-editor-slot3-light", .aqua)
        m.handle(.escape)
        // §20.3 ZP-100: the whole Keys tab (a tall window, so the session keys h j k l show under the global chords)
        m.handle(.digit2, .command)
        while m.focusedStop != .field("keys.session_focus") { m.handle(.tab) }
        let tall = NSSize(width: SettingsWindowController.size.width, height: SettingsWindowController.size.height * 2)
        let rep = try XCTUnwrap(SettingsWindowController.render(model: m, appearance: .aqua, size: tall))
        try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            .write(to: folder.appendingPathComponent("state-keys-tall-light.png"))
    }

    /// §24.5 ZP-89: every tab in English and Korean, light and dark, at the window's minimum width (700 pt) and tall
    /// enough to show every row — a longer Korean line must wrap inside, never widen the window.
    func testWriteLanguagePNGs() throws {
        guard let out = ProcessInfo.processInfo.environment["ZONEPAD_RENDER_SETTINGS"] else { throw XCTSkip("set ZONEPAD_RENDER_SETTINGS") }
        defer { L10n.language = .en }
        let folder = URL(fileURLWithPath: out, isDirectory: true).appendingPathComponent("language")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let size = NSSize(width: 700, height: 1_500)
        for language in Language.allCases {
            L10n.language = language
            let m = try makeModel(language: language)
            XCTAssertEqual(m.configuration.language, language, "the picker shows the language the text is in")
            for (i, tab) in SettingsTab.allCases.enumerated() {
                m.handle(PhysicalKey(name: String(i + 1))!, .command)
                m.handle(.tab)
                for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                    let rep = try XCTUnwrap(SettingsWindowController.render(model: m, appearance: appearance, size: size))
                    XCTAssertEqual(rep.pixelsWide, Int(size.width * (rep.size.width > 0 ? CGFloat(rep.pixelsWide) / rep.size.width : 1)))
                    try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                        .write(to: folder.appendingPathComponent("\(language.rawValue)-\(i + 1)-\(tab.rawValue)-\(name).png"))
                }
            }
            // a failure message on the status line (red) and the split editor's hints
            m.handle(.digit3, .command); m.handle(.returnKey)
            let rep = try XCTUnwrap(SettingsWindowController.render(model: m, appearance: .aqua, size: NSSize(width: 700, height: 640)))
            try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                .write(to: folder.appendingPathComponent("\(language.rawValue)-state-split-editor-light.png"))
        }
    }
}

/// spec §24.3: real key events through the window (`sendEvent`) reach the model; typing reaches the text field.
final class SettingsWindowKeyTests: XCTestCase {
    func key(_ code: UInt16, _ chars: String, _ flags: NSEvent.ModifierFlags = [], window: NSWindow) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber,
                         context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
    }

    func testWindowRoutesKeysToTheModel() throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("no window server") }
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("zp-win-\(UUID().uuidString.prefix(8))")
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = SettingsModel(configURL: dir.appendingPathComponent("config.toml"))
        let w = SettingsWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 700, height: 560), styleMask: [.titled],
                               backing: .buffered, defer: false)
        w.model = model
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: SettingsRootView(model: model))
        w.sendEvent(key(18, "1", .command, window: w))  // cmd+1
        w.sendEvent(key(48, "\t", window: w))  // tab
        XCTAssertEqual(model.focusedStop, .field("overlay.show_on_prefix"))
        w.sendEvent(key(49, " ", window: w))  // space toggles
        XCTAssertEqual(model.value("overlay.show_on_prefix"), .bool(false))
        // a text field: digits are not the model's, return is
        w.sendEvent(key(22, "6", .command, window: w))
        w.sendEvent(key(48, "\t", window: w))
        w.sendEvent(key(36, "\r", window: w))
        XCTAssertEqual(model.interaction, .editingText(.field("animation.duration_ms")))
        XCTAssertFalse(SettingsWindow.route(key(21, "4", window: w), to: model), "typing goes to the field")
        model.text = "300"
        w.sendEvent(key(36, "\r", window: w))
        XCTAssertEqual(model.value("animation.duration_ms"), .int(300))
        w.close()
    }
}
