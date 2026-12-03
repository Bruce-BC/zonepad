import XCTest
@testable import ZonepadCore

private let specExample = """
prefix = "alt+tab"
modal_timeout_ms = 3000
merge_release_grace_ms = 80  # 손가락을 한꺼번에 뗄 때의 순서 차이 보정
overlay_delay_ms = 0
gap = 1
cursor_follows_focus = false
reserved = ["ctrl+a", "ctrl+space", "ctrl+alt+space", "cmd+space", "alt+space"]  # doctor가 prefix · [focus] 키와 대조

[focus]                      # 지우면 전역 점유 키는 prefix 하나
west = "alt+h"
south = "alt+j"
north = "alt+k"
east = "alt+l"

[monitors]
order = "left-to-right"      # 또는 display UUID 배열로 고정

[overlay]
dim = 0.25                   # 나머지 부분을 어둡게 하는 정도
label_white = 0.92           # 번호의 흰색 정도

[animation]
mode = "ghost"               # ghost · live · none
duration_ms = 250

[presets.q]
name = "sixths"
grid = ["1 2 5",
        "3 4 6"]

[presets.w]
name = "main-left"
grid = ["1 1 2",             # 같은 번호가 차지한 칸 전체가 그 구역
        "1 1 3"]
"""

final class ConfigurationTests: XCTestCase {
    func testEmptyFileGivesDefaults() throws { XCTAssertEqual(try ConfigurationLoader.parse("").0.prefix, ZonepadConfiguration.defaults.prefix) }
    func testDefaultsMatchSpec() {
        let d = ZonepadConfiguration.defaults
        XCTAssertEqual(d.prefix.text, "alt+tab"); XCTAssertEqual(d.modalTimeoutMs, 3000); XCTAssertEqual(d.mergeReleaseGraceMs, 80)
        XCTAssertEqual(d.gap, 1); XCTAssertEqual(d.overlayDim, 0.25); XCTAssertEqual(d.labelWhite, 0.92)
        XCTAssertEqual(d.animationMode, .ghost); XCTAssertEqual(d.animationDurationMs, 250); XCTAssertEqual(d.focus[.west]?.text, "alt+h")  // §20.3
        XCTAssertEqual(d.reserved.count, 5)
    }
    func testLabelAlphaOption() throws {
        XCTAssertEqual(ZonepadConfiguration.defaults.labelAlpha, 0.85)
        XCTAssertEqual(try ConfigurationLoader.parse("[overlay]\nlabel_alpha = 1\n").0.labelAlpha, 1)
        for bad in ["0.2", "1.1"] {
            XCTAssertThrowsError(try ConfigurationLoader.parse("[overlay]\nlabel_alpha = \(bad)\n")) { e in
                let ce = e as! ConfigError
                XCTAssertEqual(ce.line, 2); XCTAssertTrue(ce.message.contains("overlay.label_alpha"), ce.message)
            }
        }
    }
    func testOutlineWidthOption() throws {
        XCTAssertEqual(ZonepadConfiguration.defaults.outlineWidthPercent, 0.5)
        XCTAssertEqual(try ConfigurationLoader.parse("[overlay]\noutline_width = 2.5\n").0.outlineWidthPercent, 2.5)
        XCTAssertEqual(try ConfigurationLoader.parse("[overlay]\noutline_width = 0\n").0.outlineWidthPercent, 0)  // 0 = no outline
        for bad in ["-1", "10.5"] {
            XCTAssertThrowsError(try ConfigurationLoader.parse("[overlay]\noutline_width = \(bad)\n")) { e in
                let ce = e as! ConfigError
                XCTAssertEqual(ce.line, 2); XCTAssertTrue(ce.message.contains("overlay.outline_width"), ce.message)
            }
        }
    }
    func testFullSpecExampleParses() throws {
        let (c, w) = try ConfigurationLoader.parse(specExample)
        XCTAssertEqual(w, []); XCTAssertEqual(c.presets[.w]!.cells(of: 1)?.width, 2)
        // §20.3: the defaults are alt+h j k l again — the spec §5.8 example writes the same table itself
        XCTAssertEqual(c.focus, [.west: KeyChord(modifiers: .option, key: .h), .south: KeyChord(modifiers: .option, key: .j),
                                 .north: KeyChord(modifiers: .option, key: .k), .east: KeyChord(modifiers: .option, key: .l)])
        XCTAssertEqual(c.reserved, ZonepadConfiguration.defaults.reserved)
        XCTAssertEqual(c.monitorOrder, .leftToRight)
        XCTAssertEqual(c.mergeReleaseGraceMs, 80)
    }
    /// §24.2 ZP-86 bug fix: a file without `[focus]` (e.g. one the settings window created) keeps the default chords.
    func testFocusChordsStayDefaultWhenFileExists() throws {
        XCTAssertEqual(try ConfigurationLoader.parse("prefix = \"ctrl+;\"\n").0.focus, ZonepadConfiguration.defaults.focus)
        XCTAssertEqual(try ConfigurationLoader.parse("[overlay]\ndim = 0.3\n").0.focus, ZonepadConfiguration.defaults.focus)
    }
    /// A partial table changes only its directions; `""` turns one direction off.
    func testPartialFocusTable() throws {
        let c = try ConfigurationLoader.parse("[focus]\nwest = \"ctrl+alt+h\"\nnorth = \"\"\n").0
        XCTAssertEqual(c.focus[.west], KeyChord(modifiers: [.control, .option], key: .h))
        XCTAssertNil(c.focus[.north])
        XCTAssertEqual(c.focus[.south], ZonepadConfiguration.defaults.focus[.south])
        XCTAssertEqual(c.focus[.east], ZonepadConfiguration.defaults.focus[.east])
    }
    /// Task 11 fix round 1: a default-filled focus direction steps aside for a chord the user wrote (the Task 9 rule) —
    /// configs that loaded before the missing-key rule still load; only the clashing direction is off, with a warning.
    func testDefaultFocusDirectionStepsAsideForAUserChord() throws {
        let alt = { (k: PhysicalKey) in KeyChord(modifiers: .option, key: k) }
        // §20.3 ZP-100: the defaults are alt+h j k l
        var (c, w) = try ConfigurationLoader.parse("[focus_control]\nprefix = \"alt+j\"\n")
        XCTAssertEqual(c.focusControlPrefix, alt(.j))
        XCTAssertNil(c.focus[.south])
        XCTAssertEqual(c.focus[.west], alt(.h)); XCTAssertEqual(c.focus[.north], alt(.k)); XCTAssertEqual(c.focus[.east], alt(.l))
        XCTAssertEqual(w.count, 1); XCTAssertTrue(w[0].hasPrefix("focus.south:"), w[0]); XCTAssertTrue(w[0].contains("focus_control.prefix"))

        (c, w) = try ConfigurationLoader.parse("[keys]\nmode_cycle = \"alt+k\"\n")
        XCTAssertEqual(c.keys.modeCycle, alt(.k)); XCTAssertNil(c.focus[.north]); XCTAssertEqual(c.focus[.south], alt(.j))
        XCTAssertEqual(w.count, 1); XCTAssertTrue(w[0].hasPrefix("focus.north:"), w[0])

        (c, w) = try ConfigurationLoader.parse("[focus]\neast = \"alt+h\"\n")
        XCTAssertEqual(c.focus[.east], alt(.h)); XCTAssertNil(c.focus[.west], "the default west steps aside for the written east")
        XCTAssertEqual(c.focus[.south], alt(.j)); XCTAssertEqual(c.focus[.north], alt(.k))
        XCTAssertEqual(w.count, 1); XCTAssertTrue(w[0].hasPrefix("focus.west:"), w[0])

        (c, w) = try ConfigurationLoader.parse("reserved = [\"alt+h\"]\n")
        XCTAssertNil(c.focus[.west], "a reserved chord is left to the app"); XCTAssertEqual(w.count, 1)
    }
    /// Two focus directions the user wrote with one chord: the first (west → south → north → east) keeps it, the later
    /// one is off with a warning — such a config loaded before (fix round 2, N2).
    func testWrittenFocusDirectionsOnOneChordKeepTheFirst() throws {
        let (c, w) = try ConfigurationLoader.parse("[focus]\neast = \"ctrl+h\"\nwest = \"ctrl+h\"\n")
        XCTAssertEqual(c.focus[.west], KeyChord(modifiers: .control, key: .h)); XCTAssertNil(c.focus[.east])
        XCTAssertEqual(w.count, 1); XCTAssertTrue(w[0].hasPrefix("focus.east:"), w[0])
        // a written direction against another written chord is still ZE403
        XCTAssertThrowsError(try ConfigurationLoader.parse("[focus]\nsouth = \"alt+s\"\n[focus_control]\nprefix = \"alt+s\"\n"))
    }
    /// §24.3: `""` = off for the optional keys (the settings window's delete).
    func testEmptyStringTurnsOptionalKeysOff() throws {
        let c = try ConfigurationLoader.parse("[keys]\nnotice = \"\"\nunlock = \"\"\nmode_cycle = \"\"\n").0
        XCTAssertNil(c.keys.notice); XCTAssertNil(c.keys.unlock); XCTAssertNil(c.keys.modeCycle)
        XCTAssertThrowsError(try ConfigurationLoader.parse("[keys]\nconfirm = \"\"\n"), "confirm is never off")
    }
    func testMonitorOrderArray() throws { XCTAssertEqual(try ConfigurationLoader.parse("[monitors]\norder = [\"A\",\"B\"]\n").0.monitorOrder, .uuids(["A","B"])) }
    func testInvalidPresetRemovesOnlyThatKey() throws {
        let (c, w) = try ConfigurationLoader.parse("[presets.q]\ngrid = [\"1 2\", \"2 1\"]\n")
        XCTAssertNil(c.presets[.q]); XCTAssertNotNil(c.presets[.w]); XCTAssertEqual(w.count, 1); XCTAssertTrue(w[0].hasPrefix("presets.q:"))
    }
    func testUnknownPresetKeyIsWarning() throws { XCTAssertEqual(try ConfigurationLoader.parse("[presets.v]\ngrid = [\"1\"]\n").1.count, 1) }  // z x c are slots (§16.17)
    func testPresetWeights() throws {
        let c = try ConfigurationLoader.parse("[presets.a]\ngrid = [\"1 2\"]\ncols = [2, 1]\n").0
        XCTAssertEqual(c.presets[.a]?.columnWeights, [2, 1]); XCTAssertEqual(c.presets[.a]?.name, "thirds")
    }
    func testSyntaxErrorReportsLine() { XCTAssertThrowsError(try ConfigurationLoader.parse("gap = 1\nprefix = = 2\n")) { XCTAssertEqual(($0 as? ConfigError)?.line, 2) } }
    func testTypeErrorReportsLine() { XCTAssertThrowsError(try ConfigurationLoader.parse("gap = 1\nmodal_timeout_ms = \"x\"\n")) { XCTAssertEqual(($0 as? ConfigError)?.line, 2) } }
    func testBadPrefixIsError() { XCTAssertThrowsError(try ConfigurationLoader.parse("prefix = \"tab\"\n")) }
    func testOutOfRangeValues() { XCTAssertThrowsError(try ConfigurationLoader.parse("[overlay]\ndim = 1.5\n")); XCTAssertThrowsError(try ConfigurationLoader.parse("gap = -1\n")) }
    func testMissingFileGivesDefaults() throws {
        let (c, w) = try ConfigurationLoader.load(url: URL(fileURLWithPath: "/nonexistent/zonepad.toml"))
        XCTAssertEqual(c, .defaults); XCTAssertEqual(w, [])
    }
    func testSemanticErrorsCarryLine() {
        func line(_ t: String) -> Int? { do { _ = try ConfigurationLoader.parse(t); return nil } catch { return (error as ConfigError).line } }
        XCTAssertEqual(line("gap = 1\nprefix = \"tab\"\n"), 2)
        XCTAssertEqual(line("[overlay]\ndim = 1.5\n"), 2)
        XCTAssertEqual(line("[focus]\nwest = \"alt+h\"\neast = \"nope\"\n"), 3)
        XCTAssertEqual(line("[animation]\nmode = \"x\"\n"), 2)
        XCTAssertEqual(line("\n\n[monitors]\norder = \"x\"\n"), 4)
        XCTAssertEqual(line("gap = -1\n"), 1)
    }
    func testPrefixKeyUsedInsideModalStagesRejected() {
        for chord in ["alt+1", "ctrl+0", "alt+esc", "alt+delete", "alt+backspace", "alt+return", "ctrl+enter"] {
            XCTAssertThrowsError(try ConfigurationLoader.parse("gap = 1\nprefix = \"\(chord)\"\n"), chord) {
                XCTAssertEqual(($0 as? ConfigError)?.line, 2, chord)
            }
        }
        XCTAssertNoThrow(try ConfigurationLoader.parse("prefix = \"ctrl+;\"\n"))
    }
    func testNonPositiveModalTimeoutRejected() {
        for v in ["0", "-5"] {
            XCTAssertThrowsError(try ConfigurationLoader.parse("gap = 1\nmodal_timeout_ms = \(v)\n"), v) {
                XCTAssertEqual(($0 as? ConfigError)?.line, 2, v)
                XCTAssertTrue(($0 as? ConfigError)?.message.contains("modal_timeout_ms") == true, v)
            }
        }
        XCTAssertEqual(try ConfigurationLoader.parse("modal_timeout_ms = 1\n").0.modalTimeoutMs, 1)
    }
    func testChordWithoutCtrlAltCmdRejectedForPrefixAndFocus() {
        func line(_ t: String) -> Int? { do { _ = try ConfigurationLoader.parse(t); return nil } catch { return (error as ConfigError).line } }
        XCTAssertEqual(line("gap = 1\nprefix = \"shift+a\"\n"), 2)
        XCTAssertEqual(line("[focus]\nwest = \"alt+h\"\neast = \"shift+l\"\n"), 3)
        XCTAssertNoThrow(try ConfigurationLoader.parse("prefix = \"shift+cmd+b\"\n[focus]\nwest = \"ctrl+shift+h\"\n"))  // §20.1: `a` is session focus west
        // reserved chords are only compared by doctor; they never take keys
        XCTAssertNoThrow(try ConfigurationLoader.parse("reserved = [\"shift+a\"]\n"))
    }
    func testInfiniteGapRejected() { XCTAssertThrowsError(try ConfigurationLoader.parse("gap = inf\n")) }
    func testPresetMissingGridOrBadWeightsRemovesOnlyThatPreset() throws {
        let (c, w) = try ConfigurationLoader.parse("[presets.q]\nname = \"x\"\n\n[presets.w]\ngrid = [\"1 2\"]\ncols = \"bad\"\n")
        XCTAssertNil(c.presets[.q]); XCTAssertNil(c.presets[.w]); XCTAssertNotNil(c.presets[.a])
        XCTAssertEqual(w.count, 2); XCTAssertTrue(w[0].hasPrefix("presets.q:")); XCTAssertTrue(w[1].hasPrefix("presets.w:"))
    }

    // MARK: - v1.1 keys (spec §16)

    func testV11DefaultsMatchSpec() throws {
        let d = ZonepadConfiguration.defaults
        XCTAssertTrue(d.showOnPrefix); XCTAssertEqual(d.favorites, []); XCTAssertTrue(d.pinningEnabled)
        let empty = try ConfigurationLoader.parse("").0
        XCTAssertEqual(empty.showOnPrefix, d.showOnPrefix); XCTAssertEqual(empty.favorites, d.favorites)
        XCTAssertEqual(empty.pinningEnabled, d.pinningEnabled)
        // the existing spec example has none of the new keys: defaults apply
        let c = try ConfigurationLoader.parse(specExample).0
        XCTAssertTrue(c.showOnPrefix); XCTAssertEqual(c.favorites, []); XCTAssertTrue(c.pinningEnabled)
    }
    func testParsesV11Keys() throws {
        let text = """
        [overlay]
        show_on_prefix = false

        [favorites]
        list = ["1.3.12", "2.q.1234", "0.1.1"]

        [pinning]
        enabled = false
        """
        let (c, w) = try ConfigurationLoader.parse(text)
        XCTAssertEqual(w, ["favorites: q zones follow 123/qwe since v1.1"])  // §16.20: a 6-split favourite
        XCTAssertFalse(c.showOnPrefix)
        XCTAssertEqual(c.favorites, [ZoneAddress.parse("1.3.12")!, ZoneAddress.parse("2.q.1234")!,
                                     ZoneAddress(monitor: .current, preset: .one, zones: [1])])
        XCTAssertFalse(c.pinningEnabled)
    }
    func testFavoritesInvalidAddressErrorHasLine() {
        XCTAssertThrowsError(try ConfigurationLoader.parse("gap = 1\n[favorites]\nlist = [\"1.3.12\", \"bad\"]\n")) {
            XCTAssertEqual(($0 as? ConfigError)?.line, 3)
            XCTAssertTrue(($0 as? ConfigError)?.message.contains("bad") == true)
        }
    }
    /// §16.3: automatic favourites are dropped; `auto` / `auto_count` are now unknown keys, which the loader
    /// ignores like any other unknown key (no error, no warning).
    func testConfigNoLongerHasAutoFavorites() throws {
        let (c, w) = try ConfigurationLoader.parse("[favorites]\nlist = [\"1.3.12\"]\nauto = true\nauto_count = 0\n")
        XCTAssertEqual(w, [])
        XCTAssertEqual(c.favorites, [ZoneAddress.parse("1.3.12")!])
        XCTAssertEqual(c, try ConfigurationLoader.parse("[favorites]\nlist = [\"1.3.12\"]\n").0, "the keys change nothing")
        // the same handling as an unrelated unknown key in the same table
        let (other, ow) = try ConfigurationLoader.parse("[favorites]\nlist = [\"1.3.12\"]\nbogus = 1\n")
        XCTAssertEqual(ow, w)
        XCTAssertEqual(other, c)
    }
    func testV11TypeErrorsCarryLine() {
        func line(_ t: String) -> Int? { do { _ = try ConfigurationLoader.parse(t); return nil } catch { return (error as ConfigError).line } }
        XCTAssertEqual(line("gap = 1\n[overlay]\nshow_on_prefix = \"yes\"\n"), 3)
        XCTAssertEqual(line("[pinning]\nenabled = 1\n"), 2)
    }

    // MARK: - [focus_control] labels (spec §17.3, §17.6)

    func testFocusControlLabelsDefaultAndParse() throws {
        let d = ZonepadConfiguration.defaults.focusControlLabels
        XCTAssertEqual(d.map(\.name).joined(), "12345qwertasdfgzxcvb")
        XCTAssertEqual(try ConfigurationLoader.parse("").0.focusControlLabels, d)
        let c = try ConfigurationLoader.parse("[focus_control]\nlabels = \"JKl;`\"\n").0
        XCTAssertEqual(c.focusControlLabels, [.j, .k, .l, .semicolon, .grave])
    }

    func testFocusControlLabelsInvalidCarryLine() {
        func error(_ labels: String) -> ConfigError? {
            do { _ = try ConfigurationLoader.parse("gap = 1\n[focus_control]\nlabels = \"\(labels)\"\n"); return nil }
            catch { return error as ConfigError }
        }
        for bad in ["", "abca", "aA", "12345qwertasdfgzxcvbn", "ab c", "a+"] {
            let e = error(bad)
            XCTAssertNotNil(e, "'\(bad)' must be rejected")
            XCTAssertEqual(e?.line, 3, bad)
            XCTAssertTrue(e?.message.contains("focus_control.labels") == true, bad)
        }
    }

    // MARK: - [focus_control] prefix (spec §17.3, Task 5)

    func testFocusControlPrefixParsesAndRejectsClash() throws {
        XCTAssertEqual(ZonepadConfiguration.defaults.focusControlPrefix, KeyChord(modifiers: .option, key: .grave))
        XCTAssertEqual(try ConfigurationLoader.parse("").0.focusControlPrefix, KeyChord(modifiers: .option, key: .grave))
        XCTAssertEqual(try ConfigurationLoader.parse("[focus_control]\nprefix = \"ctrl+alt+w\"\n").0.focusControlPrefix,
                       KeyChord(modifiers: [.control, .option], key: .w))
        XCTAssertEqual(PhysicalKey(name: "grave"), .grave)
        func error(_ text: String) -> ConfigError? {
            do { _ = try ConfigurationLoader.parse(text); return nil } catch { return error as ConfigError }
        }
        // same chord as the prefix, or as a focus chord → error at the focus_control.prefix line
        for (text, line) in [("gap = 1\n[focus_control]\nprefix = \"alt+tab\"\n", 3),
                             ("[focus]\nwest = \"alt+h\"\n[focus_control]\nprefix = \"alt+h\"\n", 4),
                             ("gap = 1\n[focus_control]\nprefix = \"grave\"\n", 3),   // shift-free global chord needs a modifier
                             ("gap = 1\n[focus_control]\nprefix = \"alt+nope\"\n", 3)] {
            let e = error(text)
            XCTAssertNotNil(e, text)
            XCTAssertEqual(e?.line, line, text)
            XCTAssertTrue(e?.message.contains("focus_control.prefix") == true, e?.message ?? text)
        }
        // a prefix moved onto the default focus-control chord clashes too
        let moved = error("prefix = \"alt+grave\"\n")
        XCTAssertNotNil(moved)
        XCTAssertTrue(moved?.message.contains("focus_control.prefix") == true, moved?.message ?? "")
        // …unless focus control moves away
        XCTAssertNoThrow(try ConfigurationLoader.parse("prefix = \"alt+grave\"\n[focus_control]\nprefix = \"cmd+alt+grave\"\n"))
    }

    // MARK: - [wildcard] enabled (spec §16.12)

    func testConfigWildcardEnabled() throws {
        XCTAssertTrue(ZonepadConfiguration.defaults.wildcardEnabled)
        XCTAssertTrue(try ConfigurationLoader.parse("").0.wildcardEnabled)
        XCTAssertFalse(try ConfigurationLoader.parse("[wildcard]\nenabled = false\n").0.wildcardEnabled)
        XCTAssertThrowsError(try ConfigurationLoader.parse("gap = 1\n[wildcard]\nenabled = \"no\"\n")) {
            XCTAssertEqual(($0 as? ConfigError)?.line, 3)
        }
    }

    // MARK: - [look] native (spec §20.2 ZP-57)

    func testConfigLookNative() throws {
        XCTAssertTrue(ZonepadConfiguration.defaults.lookNative, "the real Mission Control by default")
        XCTAssertTrue(try ConfigurationLoader.parse("").0.lookNative)
        XCTAssertFalse(try ConfigurationLoader.parse("[look]\nnative = false\n").0.lookNative)
        XCTAssertThrowsError(try ConfigurationLoader.parse("gap = 1\n[look]\nnative = \"no\"\n")) {
            XCTAssertEqual(($0 as? ConfigError)?.line, 3)
        }
    }

    // MARK: - [multi] (spec §17.8 ZP-55)

    func testMultiKeyClashIsConfigError() throws {
        let d = ZonepadConfiguration.defaults.multi
        XCTAssertEqual(d, MultiSettings(enabled: true, skipKey: .x, allowSameZone: false, visibleCards: 5))
        XCTAssertEqual(ZonepadConfiguration.defaults.keys.multi, .g)
        XCTAssertEqual(try ConfigurationLoader.parse("").0.multi, d)
        let parsed = try ConfigurationLoader.parse(
            "[multi]\nenabled = false\nkey = \"n\"\nskip_key = \"z\"\nallow_same_zone = true\nvisible_cards = 8\n").0
        XCTAssertEqual(parsed.multi, MultiSettings(enabled: false, skipKey: .z, allowSameZone: true, visibleCards: 8))
        XCTAssertEqual(parsed.keys.multi, .n, "[multi] key is the old name of [keys] multi")
        func error(_ text: String) -> ConfigError? {
            do { _ = try ConfigurationLoader.parse(text); return nil } catch { return error as ConfigError }
        }
        // keys the monitor numbers already use (digits, tab, arrows, grave, return, esc, delete, f, o)
        for k in ["1", "0", "tab", "left", "grave", "return", "esc", "delete", "f", "o"] {
            let e = error("gap = 1\n[multi]\nkey = \"\(k)\"\n")
            XCTAssertEqual(e?.line, 3, k)
            XCTAssertTrue(e?.message.contains("multi.key") == true, e?.message ?? k)
        }
        // §20.3: a session_focus alias (a s w d) and default (h j k l) step aside for the written key — a warning, no error
        let a = try ConfigurationLoader.parse("[multi]\nkey = \"a\"\n")
        XCTAssertEqual(a.0.keys.multi, .a); XCTAssertEqual(a.0.keys.offAliases, [.west])
        XCTAssertTrue(a.warnings.contains { $0.hasPrefix("keys.session_focus:") }, a.warnings.description)
        let h = try ConfigurationLoader.parse("[multi]\nkey = \"h\"\n")
        XCTAssertEqual(h.0.keys.multi, .h)
        XCTAssertEqual(h.0.keys.sessionFocus, [.a, .j, .k, .l])
        XCTAssertTrue(h.warnings.contains { $0.hasPrefix("keys.session_focus:") }, h.warnings.description)
        // the prefix key is a monitor-screen key too
        XCTAssertEqual(error("prefix = \"alt+p\"\n[multi]\nkey = \"p\"\n")?.line, 3)
        // keys the zone screen uses (grid characters 1 2 3 q w e a s d 4–9, tab, arrows, return, esc, delete)
        for k in ["q", "d", "7", "tab", "down", "return", "esc"] {
            let e = error("[multi]\nkey = \"m\"\nskip_key = \"\(k)\"\n")
            XCTAssertEqual(e?.line, 3, k)
            XCTAssertTrue(e?.message.contains("multi.skip_key") == true, e?.message ?? k)
        }
        // unknown key names and visible_cards outside 1…8
        XCTAssertEqual(error("[multi]\nkey = \"mm\"\n")?.line, 2)
        XCTAssertEqual(error("[multi]\nskip_key = \"\"\n")?.line, 2)
        XCTAssertEqual(error("[multi]\nvisible_cards = 0\n")?.line, 2)
        XCTAssertEqual(error("[multi]\nvisible_cards = 9\n")?.line, 2)
        XCTAssertNil(error("[multi]\nkey = \"x\"\nskip_key = \"m\"\n"), "each key only has to be free on its own screen")
    }

    // MARK: - [debug] placement_trace (spec §16.19 ZP-48 step 0)

    func testConfigPlacementTrace() throws {
        XCTAssertFalse(ZonepadConfiguration.defaults.placementTrace)
        XCTAssertFalse(try ConfigurationLoader.parse("").0.placementTrace)
        XCTAssertTrue(try ConfigurationLoader.parse("[debug]\nplacement_trace = true\n").0.placementTrace)
        XCTAssertFalse(try ConfigurationLoader.parse("[debug]\nplacement_trace = false\n").0.placementTrace)
        for bad in ["\"yes\"", "1"] {
            XCTAssertThrowsError(try ConfigurationLoader.parse("gap = 1\n[debug]\nplacement_trace = \(bad)\n"), bad) {
                XCTAssertEqual(($0 as? ConfigError)?.line, 3, bad)
            }
        }
    }

    // MARK: - §16.20 ZP-49 6-split 123/qwe

    func testDefaultSixSplitGrid() throws {
        let q = try ConfigurationLoader.parse("").0.presets[.q]!
        XCTAssertEqual(q.zones.map { q.label(for: $0) }, ["1", "2", "3", "q", "w", "e"])
        // a user-written grid stays as written (digits keep working)
        let old = try ConfigurationLoader.parse("[presets.q]\ngrid = [\"1 2 5\", \"3 4 6\"]\n").0.presets[.q]!
        XCTAssertEqual(old.cells(of: 5), CellRect(col: 2, row: 0, width: 1, height: 1))
        XCTAssertEqual(old.label(for: 5), "5")
    }

    func testGridDuplicateSlotError() {
        XCTAssertThrowsError(try ConfigurationLoader.parse("gap = 1\n[presets.q]\nname = \"x\"\ngrid = [\"12q\", \"4we\"]\n")) {
            let e = $0 as? ConfigError
            XCTAssertEqual(e?.line, 4)
            XCTAssertTrue(e?.message.contains("presets.q") == true && e?.message.contains("'q'") == true
                          && e?.message.contains("'4'") == true, e?.message ?? "")
        }
    }

    func testSixSplitFavouriteWarning() throws {
        let line = "favorites: q zones follow 123/qwe since v1.1"
        XCTAssertEqual(try ConfigurationLoader.parse("[favorites]\nlist = [\"1.3.12\", \"2.q.1234\"]\n").warnings, [line])
        XCTAssertEqual(try ConfigurationLoader.parse("[favorites]\nlist = [\"1.3.12\"]\n").warnings, [], "no 6-split favourite")
        XCTAssertEqual(try ConfigurationLoader.parse(
            "[favorites]\nlist = [\"2.q.1234\"]\n[presets.q]\ngrid = [\"1 2 5\", \"3 4 6\"]\n").warnings, [],
            "the user wrote their own q grid")
        // the favourite itself is not converted
        XCTAssertEqual(try ConfigurationLoader.parse("[favorites]\nlist = [\"2.q.1234\"]\n").0.favorites.first?.zones, [1, 2, 3, 4])
    }

    // MARK: - [keys] left-hand key map (spec §20.1 ZP-56)

    private func keysError(_ text: String) -> ConfigError? {
        do { _ = try ConfigurationLoader.parse(text); return nil } catch { return error as ConfigError }
    }

    func testKeysTableParses() throws {
        XCTAssertEqual(ZonepadConfiguration.defaults.keys,
                       KeyMap(confirm: .space, multi: .g, order: .r, splitEditor: .t, sessionFocus: [.h, .j, .k, .l]))
        XCTAssertEqual(try ConfigurationLoader.parse("").0.keys, ZonepadConfiguration.defaults.keys)
        let k = try ConfigurationLoader.parse("""
            [keys]
            confirm = "m"
            multi = "v"
            order = "n"
            split_editor = "b"
            session_focus = ["y", "u", "i", "p"]
            """).0.keys  // §16.17: c is a custom preset slot since Task 8, so the split editor key moved to b here
        XCTAssertEqual(k, KeyMap(confirm: .m, multi: .v, order: .n, splitEditor: .b, sessionFocus: [.y, .u, .i, .p]))
        XCTAssertEqual(k.sessionDirection(for: .y), .west)
        XCTAssertEqual(k.sessionDirection(for: .p), .east)
        XCTAssertEqual(try ConfigurationLoader.parse("[keys]\nsplit_editor = \"=\"\n").0.keys.splitEditor, .equal)
        // unknown names and a session_focus that is not four keys (west, south, north, east)
        for (text, name) in [("gap = 1\n[keys]\nconfirm = \"spacebar\"\n", "keys.confirm"),
                             ("gap = 1\n[keys]\nmulti = \"\"\n", "keys.multi"),
                             ("gap = 1\n[keys]\nsession_focus = [\"a\", \"s\", \"w\"]\n", "keys.session_focus"),
                             ("gap = 1\n[keys]\nsession_focus = [\"a\", \"s\", \"w\", \"zz\"]\n", "keys.session_focus")] {
            let e = keysError(text)
            XCTAssertEqual(e?.line, 3, text)
            XCTAssertTrue(e?.message.contains(name) == true, e?.message ?? text)
        }
    }

    func testKeysClashIsConfigError() {
        // one key, two actions on the same screen → error at the line of the key written in the file
        let cases: [(String, Int, String)] = [
            ("gap = 1\n[keys]\nconfirm = \"1\"\n", 3, "keys.confirm"),          // monitor number
            ("gap = 1\n[keys]\nconfirm = \"f\"\n", 3, "keys.confirm"),          // window hints
            ("gap = 1\n[keys]\norder = \"o\"\nmulti = \"o\"\n", 4, "keys.multi"),
            ("gap = 1\n[keys]\nsession_focus = [\"a\", \"s\", \"w\", \"g\"]\n", 3, "keys.session_focus"),  // multi
            ("gap = 1\n[keys]\nsession_focus = [\"a\", \"a\", \"w\", \"d\"]\n", 3, "keys.session_focus"),
            ("gap = 1\n[keys]\nsplit_editor = \"q\"\n", 3, "keys.split_editor"),  // preset q
            ("gap = 1\n[keys]\nsplit_editor = \"tab\"\n", 3, "keys.split_editor"),  // recent split
            ("gap = 1\n[keys]\nconfirm = \"e\"\n", 3, "keys.confirm"),          // preset / zone e
            ("gap = 1\n[keys]\nconfirm = \"x\"\n", 3, "keys.confirm"),          // multi skip on the zone screen
            ("gap = 1\n[keys]\nconfirm = \"b\"\n", 3, "keys.confirm"),          // a window picker label
            ("prefix = \"alt+p\"\n[keys]\nsession_focus = [\"p\", \"j\", \"k\", \"l\"]\n", 3, "keys.session_focus"),
            ("prefix = \"alt+p\"\n[keys]\nconfirm = \"p\"\n", 3, "keys.confirm"),
        ]
        for (text, line, name) in cases {
            let e = keysError(text)
            XCTAssertNotNil(e, text)
            XCTAssertEqual(e?.line, line, text)
            XCTAssertTrue(e?.message.contains(name) == true, e?.message ?? text)
        }
        // the same action twice is no clash: a key equal to its own alias, or the a s w d aliases as session_focus
        for ok in ["[keys]\nconfirm = \"return\"\n", "[keys]\nsession_focus = [\"a\", \"s\", \"w\", \"d\"]\n",
                   "[keys]\nmulti = \"a\"\n",  // §20.3: the alias a steps aside (a warning)
                   "[keys]\norder = \"o\"\nsplit_editor = \"=\"\n",
                   "[keys]\nconfirm = \"b\"\n[focus_control]\nlabels = \"12345qwe\"\n",  // b is no label then
                   "[keys]\nmulti = \"n\"\nsession_focus = [\"a\", \"s\", \"w\", \"g\"]\n"] {
            XCTAssertNil(keysError(ok), ok)
        }
    }

    func testOldMultiKeyNameStillRead() throws {
        let old = try ConfigurationLoader.parse("[multi]\nkey = \"n\"\n")
        XCTAssertEqual(old.0.keys.multi, .n)
        XCTAssertEqual(old.warnings, [])
        // both written: [keys] wins with a warning
        let both = try ConfigurationLoader.parse("[multi]\nkey = \"n\"\n[keys]\nmulti = \"v\"\n")
        XCTAssertEqual(both.0.keys.multi, .v)
        XCTAssertEqual(both.warnings, ["multi.key is the old name of keys.multi; keys.multi = \"v\" is used"])
        // the old name still gets the clash check, under its own name
        let e = keysError("gap = 1\n[multi]\nkey = \"f\"\n")  // window hints
        XCTAssertEqual(e?.line, 3)
        XCTAssertTrue(e?.message.contains("multi.key") == true, e?.message ?? "")
    }

    /// §20.3 ZP-100: focus keys h j k l — global alt+h/j/k/l, in a session h j k l with a s w d as aliases.
    func testDefaultFocusKeysAreHJKL() throws {
        let d = ZonepadConfiguration.defaults.focus
        XCTAssertEqual(d[.west], KeyChord(modifiers: .option, key: .h))
        XCTAssertEqual(d[.south], KeyChord(modifiers: .option, key: .j))
        XCTAssertEqual(d[.north], KeyChord(modifiers: .option, key: .k))
        XCTAssertEqual(d[.east], KeyChord(modifiers: .option, key: .l))
        let k = ZonepadConfiguration.defaults.keys
        XCTAssertEqual(k.sessionFocus, [.h, .j, .k, .l])
        XCTAssertEqual(KeyMap.sessionFocusAliases, [.a, .s, .w, .d])
        for (key, dir) in [(PhysicalKey.h, Direction.west), (.j, .south), (.k, .north), (.l, .east),
                           (.a, .west), (.s, .south), (.w, .north), (.d, .east)] {
            XCTAssertEqual(k.sessionDirection(for: key), dir, key.name)
        }
        // a user's own [focus] table and session_focus keep their keys (the old a s w d too)
        let own = try ConfigurationLoader.parse("[focus]\nwest = \"alt+a\"\neast = \"alt+d\"\n"
                                                + "[keys]\nsession_focus = [\"a\", \"s\", \"w\", \"d\"]\n")
        XCTAssertEqual(own.0.focus[.west]?.text, "alt+a")
        XCTAssertEqual(own.0.focus[.east]?.text, "alt+d")
        XCTAssertEqual(own.0.focus[.south]?.text, "alt+j", "a direction not written is its default")
        XCTAssertEqual(own.0.keys.sessionFocus, [.a, .s, .w, .d])
        XCTAssertEqual(own.warnings, [])
        let spec = try ConfigurationLoader.parse(specExample).0.focus
        XCTAssertEqual(spec[.west]?.text, "alt+h")
        XCTAssertEqual(spec[.east]?.text, "alt+l")
    }

    /// §20.3 (Task 11d review I1): the fixed aliases a s w d step aside for a key the user wrote on the monitor numbers —
    /// only that direction's alias goes off, with a warning; the written value wins; configs that loaded before load.
    func testSessionAliasesStepAsideForWrittenKeys() throws {
        // (가) vim keys written + a left-hand key on an alias
        var (c, w) = try ConfigurationLoader.parse("[keys]\nsession_focus = [\"h\", \"j\", \"k\", \"l\"]\nmulti = \"a\"\n")
        XCTAssertEqual(c.keys.multi, .a)
        XCTAssertEqual(c.keys.offAliases, [.west])
        XCTAssertNil(c.keys.sessionDirection(for: .a), "a is the multi key")
        XCTAssertEqual(c.keys.sessionDirection(for: .h), .west)
        XCTAssertEqual(c.keys.sessionDirection(for: .s), .south, "the other aliases stay")
        XCTAssertEqual(w.filter { $0.hasPrefix("keys.session_focus:") }.count, 1, w.description)
        XCTAssertTrue(w.contains { $0.contains("'a'") && $0.contains("multi-mapping") }, w.description)

        (c, w) = try ConfigurationLoader.parse("[keys]\nsession_focus = [\"h\", \"j\", \"k\", \"l\"]\nnotice = \"s\"\norder = \"d\"\n")
        XCTAssertEqual(c.keys.offAliases, [.south, .east])
        XCTAssertEqual(c.keys.notice, .s); XCTAssertEqual(c.keys.order, .d)
        XCTAssertEqual(w.filter { $0.hasPrefix("keys.session_focus:") }.count, 2, w.description)

        // (나) a s w d written in other directions
        (c, w) = try ConfigurationLoader.parse("[keys]\nsession_focus = [\"s\", \"a\", \"w\", \"d\"]\n")
        XCTAssertEqual(c.keys.sessionDirection(for: .s), .west, "the written key wins")
        XCTAssertEqual(c.keys.sessionDirection(for: .a), .south)
        XCTAssertEqual(c.keys.sessionDirection(for: .w), .north)
        XCTAssertEqual(c.keys.offAliases, [.west, .south])
        XCTAssertEqual(w.filter { $0.hasPrefix("keys.session_focus:") }.count, 2, w.description)

        (c, w) = try ConfigurationLoader.parse("[keys]\nsession_focus = [\"x\", \"c\", \"v\", \"a\"]\nmulti = \"d\"\n")
        XCTAssertEqual(c.keys.sessionDirection(for: .a), .east)
        XCTAssertEqual(c.keys.sessionDirection(for: .x), .west)
        XCTAssertEqual(c.keys.sessionDirection(for: .s), .south, "an alias nobody took stays")
        XCTAssertEqual(c.keys.offAliases, [.west, .east])
        XCTAssertEqual(c.keys.multi, .d)
    }

    /// §20.3 (review M1): a prefix on an alias letter — that key repeats the prefix; the alias is off, with a warning.
    func testPrefixOnAnAliasLetterTurnsTheAliasOff() throws {
        let (c, w) = try ConfigurationLoader.parse("prefix = \"alt+a\"\n")
        XCTAssertEqual(c.keys.offAliases, [.west])
        XCTAssertNil(c.keys.sessionDirection(for: .a))
        XCTAssertEqual(c.keys.sessionDirection(for: .h), .west)
        XCTAssertTrue(w.contains { $0.hasPrefix("keys.session_focus:") && $0.contains("'a'") && $0.contains("prefix") }, w.description)
    }

    /// §20.3: a session_focus default (h j k l) a key the user wrote on the monitor numbers already has steps aside —
    /// that direction keeps its alias only (a s w d), with a warning; never an error for a config that loaded before.
    func testDefaultSessionFocusKeyStepsAside() throws {
        var (c, w) = try ConfigurationLoader.parse("prefix = \"alt+h\"\n")  // loaded before: h was a fixed alias
        XCTAssertEqual(c.keys.sessionFocus, [.a, .j, .k, .l])
        XCTAssertEqual(c.keys.sessionDirection(for: .a), .west)
        XCTAssertNil(c.focus[.west], "the global default alt+h steps aside too")
        XCTAssertEqual(w.count, 2, w.description)
        XCTAssertTrue(w.contains { $0.hasPrefix("keys.session_focus:") && $0.contains("'h'") && $0.contains("'a'") }, w.description)

        (c, w) = try ConfigurationLoader.parse("[keys]\nmulti = \"k\"\norder = \"l\"\n")
        XCTAssertEqual(c.keys.sessionFocus, [.h, .j, .w, .d])
        XCTAssertEqual(c.keys.multi, .k); XCTAssertEqual(c.keys.order, .l)
        XCTAssertEqual(w.filter { $0.hasPrefix("keys.session_focus:") }.count, 2, w.description)
        // a written session_focus is checked like any written key
        XCTAssertNotNil(keysError("gap = 1\n[keys]\nmulti = \"k\"\nsession_focus = [\"h\", \"j\", \"k\", \"l\"]\n"))
    }

    /// §16.22 ZP-59: `[placement] target_fullscreen` — `exit` (default) pops a full-screen app out of the target
    /// monitor, `refuse` refuses the placement; any other value is an error on its line.
    func testTargetFullScreenOption() throws {
        XCTAssertEqual(ZonepadConfiguration.defaults.targetFullScreen, .exit)
        XCTAssertEqual(try ConfigurationLoader.parse("[placement]\ntarget_fullscreen = \"exit\"\n").0.targetFullScreen, .exit)
        XCTAssertEqual(try ConfigurationLoader.parse("[placement]\ntarget_fullscreen = \"refuse\"\n").0.targetFullScreen, .refuse)
        for bad in ["\"leave\"", "\"Exit\"", "\"\""] {
            XCTAssertThrowsError(try ConfigurationLoader.parse("gap = 1\n[placement]\ntarget_fullscreen = \(bad)\n")) { e in
                let ce = e as! ConfigError
                XCTAssertEqual(ce.line, 3, bad)
                XCTAssertTrue(ce.message.contains("placement.target_fullscreen"), ce.message)
            }
        }
    }

    /// §16.23 ZP-69: `[pinning] on_occupied` — `swap` (default) | `overlap` | `block`; any other value is an error on
    /// its line, like the other keys.
    func testPinningOnOccupiedOption() throws {
        XCTAssertEqual(ZonepadConfiguration.defaults.pinningOnOccupied, .swap)
        XCTAssertEqual(try ConfigurationLoader.parse("[pinning]\nenabled = true\n").0.pinningOnOccupied, .swap)
        for v in OccupiedPolicy.allCases {
            XCTAssertEqual(try ConfigurationLoader.parse("[pinning]\non_occupied = \"\(v.rawValue)\"\n").0.pinningOnOccupied, v)
        }
        for bad in ["\"swapp\"", "\"Swap\"", "\"\""] {
            XCTAssertThrowsError(try ConfigurationLoader.parse("gap = 1\n[pinning]\nenabled = true\non_occupied = \(bad)\n")) { e in
                let ce = e as! ConfigError
                XCTAssertEqual(ce.line, 4, bad)
                XCTAssertTrue(ce.message.contains("pinning.on_occupied"), ce.message)
            }
        }
    }
}
