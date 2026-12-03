import XCTest
@testable import ZonepadCore

/// spec §25.5 ZP-94 step 3: the config-file readers and the chord comparison (pure; fixtures inline).
final class ChordConflictTests: XCTestCase {
    private func c(_ s: String) -> KeyChord { try! KeyChord.parse(s) }

    func testSkhd() {
        let text = """
        # comment alt - tab : nothing
        .load "other"
        alt - tab : yabai -m window --focus recent
        alt + shift - h : yabai -m window --swap west
        ctrl - 0x32 : open -a Terminal
        resize < alt - r ; default
        hyper - k [ "Safari" : echo ]
        lalt - grave -> : echo
        h : echo no modifier
        nonsense line
        """
        XCTAssertEqual(ForeignHotkeys.skhd(text), [c("alt+tab"), c("alt+shift+h"), c("ctrl+grave"),
                                                    c("cmd+alt+ctrl+shift+k"), c("alt+grave"), c("alt+r")])
        // review M4: `resize < alt - r` is bound only inside the resize mode; `default <` is always on
        let b = ForeignHotkeys.skhdBindings("resize < alt - r : echo\ndefault < alt - z : echo\nalt - q : echo\n")
        XCTAssertEqual(b.main, [c("alt+z"), c("alt+q")])
        XCTAssertEqual(b.modal, [c("alt+r")])
    }

    /// Review M4: a chord bound only inside another mode clashes only while that mode is on — one step lower.
    func testModeOnlyBindingsAreRatedLower() {
        let b = ForeignHotkeys.aerospaceBindings("[mode.main.binding]\nalt-h = 'focus left'\n[mode.service.binding]\nalt-tab = 'x'\n")
        XCTAssertEqual(b.main, [c("alt+h")])
        XCTAssertEqual(b.modal, [c("alt+tab")])
        var inputs = ConflictInputs()
        inputs.running = [tool("AeroSpace")]
        inputs.fileChords = [.aerospace: b.main]
        inputs.modalFileChords = [.aerospace: b.modal]
        let f = ConflictCheck.findings(configuration: .defaults, inputs: inputs).filter { $0.chord != nil }
        XCTAssertEqual(f, [
            ConflictFinding(source: ".aerospace.toml", kind: .k1, risk: .high, chord: c("alt+h"), binding: "focus.west",
                            advice: .changeChord),
            ConflictFinding(source: ".aerospace.toml", kind: .k1, risk: .medium, chord: c("alt+tab"), binding: "prefix",
                            advice: .modalOnly),
        ])
        inputs.running = []  // left behind: info either way
        XCTAssertTrue(ConflictCheck.findings(configuration: .defaults, inputs: inputs).allSatisfy { $0.risk == .info })
    }

    func testAerospaceReadsOnlyBindingTables() {
        let text = """
        [gaps]
        alt-q = 1
        [mode.main.binding]
        alt-tab = 'workspace-back-and-forth'
        alt-shift-h = "move left"
        "cmd-ctrl-space" = 'layout floating'
        # alt-z = 'commented'
        [mode.service.binding]
        esc = 'mode main'
        backspace = 'close-all-windows-but-current'
        alt-backtick = 'focus-back-and-forth'
        """
        XCTAssertEqual(ForeignHotkeys.aerospace(text), [c("alt+tab"), c("alt+shift+h"), c("cmd+ctrl+space"), c("alt+grave")])
    }

    func testHammerspoonLiteralBindsOnly() {
        let text = """
        hs.hotkey.bind({"cmd", "alt"}, "h", function() end)
        hs.hotkey.bind({'alt'}, 'tab', f)
        hs.hotkey.new({"ctrl","shift"}, "l", f):enable()
        hs.hotkey.bind(mods, "x", f)
        -- hs.hotkey.bind({"alt"}, "j", f)
        hs.hotkey.bind({}, "f13", f)
        """
        XCTAssertEqual(ForeignHotkeys.hammerspoon(text), [c("cmd+alt+h"), c("alt+tab"), c("ctrl+shift+l")])
    }

    func testKarabinerSelectedProfileChordsAndRemaps() throws {
        let json = """
        {"profiles": [
          {"name": "other", "selected": false,
           "simple_modifications": [{"from": {"key_code": "a"}, "to": [{"key_code": "b"}]}]},
          {"name": "mine", "selected": true,
           "simple_modifications": [{"from": {"key_code": "caps_lock"}, "to": [{"key_code": "escape"}]},
                                    {"from": {"key_code": "left_option"}, "to": [{"key_code": "left_command"}]}],
           "complex_modifications": {"rules": [{"manipulators": [
             {"from": {"key_code": "tab", "modifiers": {"mandatory": ["left_option"]}}, "to": [{"key_code": "f1"}]},
             {"from": {"key_code": "grave_accent_and_tilde"}, "to": [{"key_code": "escape"}]},
             {"from": {"pointing_button": "button4"}}
           ]}]}}
        ]}
        """
        let r = ForeignHotkeys.karabiner(Data(json.utf8))
        XCTAssertEqual(r.chords, [c("alt+tab")])
        XCTAssertEqual(r.remapped, ["caps_lock", "left_option", "grave_accent_and_tilde"])
        XCTAssertEqual(ForeignHotkeys.karabiner(Data("not json".utf8)).chords, [])
    }

    func testRemapTouchesKeyOrModifier() {
        XCTAssertTrue(ForeignHotkeys.remaps("left_option", c("alt+tab")))
        XCTAssertTrue(ForeignHotkeys.remaps("tab", c("alt+tab")))
        XCTAssertTrue(ForeignHotkeys.remaps("grave_accent_and_tilde", c("alt+grave")))
        XCTAssertFalse(ForeignHotkeys.remaps("caps_lock", c("alt+tab")))
        XCTAssertFalse(ForeignHotkeys.remaps("a", c("alt+tab")))
    }

    private func tool(_ name: String) -> KnownConflict { KnownConflicts.all.first { $0.name == name }! }

    func testOnlyOverlappingFileChordsAreKept() {
        var inputs = ConflictInputs()
        inputs.running = [tool("skhd"), tool("Hammerspoon")]
        inputs.fileChords = [.skhd: [c("alt+tab"), c("alt+r"), c("ctrl+shift+9")], .hammerspoon: [c("alt+h")],
                             .aerospace: []]
        let f = ConflictCheck.findings(configuration: .defaults, inputs: inputs).filter { $0.chord != nil }
        XCTAssertEqual(f, [
            ConflictFinding(source: ".skhdrc", kind: .k1, risk: .high, chord: c("alt+tab"), binding: "prefix", advice: .changeChord),
            ConflictFinding(source: "init.lua", kind: .k1, risk: .high, chord: c("alt+h"), binding: "focus.west",
                            advice: .changeChord),
        ])
    }

    /// A file counts by the tool that reads it: running = high, installed only = medium, neither (left behind) = info.
    func testFileRiskFollowsItsTool() {
        var inputs = ConflictInputs()
        inputs.fileChords = [.aerospace: [c("alt+tab")]]
        let left = ConflictCheck.findings(configuration: .defaults, inputs: inputs)
        XCTAssertEqual(left, [ConflictFinding(source: ".aerospace.toml", kind: .k1, risk: .info, chord: c("alt+tab"),
                                              binding: "prefix", advice: .notRunning)])
        XCTAssertTrue(ConflictCheck.line(left[0]).contains("The tool that reads .aerospace.toml is not running"))
        inputs.installed = [tool("AeroSpace")]
        XCTAssertEqual(ConflictCheck.findings(configuration: .defaults, inputs: inputs).first?.risk, .medium)
        inputs.installed = []; inputs.running = [tool("AeroSpace")]
        let running = ConflictCheck.findings(configuration: .defaults, inputs: inputs)
        XCTAssertEqual(running.first, ConflictFinding(source: ".aerospace.toml", kind: .k1, risk: .high, chord: c("alt+tab"),
                                                      binding: "prefix", advice: .changeChord))
    }

    func testReadFileReplacesTheToolsDefaultChords() {
        // AeroSpace's file was read and has no alt+tab: its default alt+tab is not assumed
        var inputs = ConflictInputs()
        inputs.running = [KnownConflicts.all.first { $0.name == "AeroSpace" }!]
        inputs.fileChords = [.aerospace: [c("alt+shift+h")]]
        let f = ConflictCheck.findings(configuration: .defaults, inputs: inputs)
        XCTAssertFalse(f.contains { $0.kind == .k1 })
        XCTAssertEqual(f, [ConflictFinding(source: "AeroSpace", kind: .k3, risk: .high, advice: .oneWindowTool)])
    }

    func testKarabinerRemapIsMediumK2() {
        var inputs = ConflictInputs()
        inputs.fileChords = [.karabiner: []]
        inputs.remappedKeys = ["left_option", "left_option", "caps_lock"]
        XCTAssertTrue(ConflictCheck.findings(configuration: .defaults, inputs: inputs).allSatisfy { $0.risk == .info },
                      "Karabiner not running: info")
        inputs.running = [tool("Karabiner-Elements")]
        let f = ConflictCheck.findings(configuration: .defaults, inputs: inputs).filter { $0.chord != nil }
        // left_option touches every alt chord zonepad has by default: prefix, focus ×4, focus_control.prefix
        XCTAssertEqual(f.count, 6)
        XCTAssertTrue(f.allSatisfy { $0.source == "karabiner.json" && $0.kind == .k2 && $0.risk == .medium
            && $0.advice == .checkRemap })
    }

    func testSystemShortcutAndEdgeTiling() {
        var inputs = ConflictInputs()
        inputs.systemShortcuts = [SystemShortcut(id: 64, chord: c("cmd+space")), SystemShortcut(id: 99, chord: c("alt+tab"))]
        inputs.edgeTiling = true
        XCTAssertEqual(ConflictCheck.findings(configuration: .defaults, inputs: inputs), [
            ConflictFinding(source: "macOS shortcut #99", kind: .k6, risk: .high, chord: c("alt+tab"), binding: "prefix",
                            advice: .systemShortcut),
        ])
        inputs.windowMode = .magnet  // edge tiling only clashes with the magnet mode
        XCTAssertEqual(ConflictCheck.findings(configuration: .defaults, inputs: inputs).last,
                       ConflictFinding(source: "macOS window tiling", kind: .k3, risk: .medium, advice: .edgeTiling))
        inputs.edgeTiling = false
        XCTAssertEqual(ConflictCheck.findings(configuration: .defaults, inputs: inputs).count, 1)
    }
}
