import XCTest
@testable import ZonepadCore

/// spec §23 ZP-80–83: window modes — the table, the magnet geometry, the fight guard, `[window_mode]` / `[keys]
/// unlock` / `[keys] mode_cycle`, the machine's keys and the CLI.
final class WindowModeTests: XCTestCase {
    static let mid = DisplayInfo(id: "M", frame: Rect(x: 0, y: 0, width: 1920, height: 1080),
                                 visibleFrame: Rect(x: 0, y: 25, width: 1920, height: 1055))
    static let left = DisplayInfo(id: "L", frame: Rect(x: -1920, y: -200, width: 1920, height: 1080),
                                  visibleFrame: Rect(x: -1920, y: -175, width: 1920, height: 1055))
    let quarters = DefaultPresets.all[.three]!  // 1 2 / 3 4
    let halves = DefaultPresets.all[.two]!

    // MARK: - table (§23.1)

    func testTablePerMonitorBeatsDefault() {
        var t = WindowModeTable(default: .normal, perMonitor: ["M": .magnet])
        XCTAssertEqual(t.mode(for: "M"), .magnet)
        XCTAssertEqual(t.mode(for: "L"), .normal)
        XCTAssertEqual(t.modes(for: ["L", "M"]), [.normal, .magnet])
        XCTAssertTrue(t.needsMouse(displayUUIDs: ["L", "M"]))
        XCTAssertFalse(t.needsMouse(displayUUIDs: ["L"]), "only a magnet / locked monitor needs the mouse (§23.4)")
        t.set(.locked, display: nil)
        XCTAssertEqual(t, WindowModeTable(default: .locked), "every monitor: per-monitor entries go")
        t.set(.locked, display: "M")
        XCTAssertEqual(t.perMonitor, [:], "equal to the default: no entry of its own")
        t.set(.normal, display: "M")
        XCTAssertEqual(t.mode(for: "M"), .normal)
    }

    func testCycleOrderAndMixedLineUp() {
        XCTAssertEqual(WindowMode.normal.next, .magnet)
        XCTAssertEqual(WindowMode.magnet.next, .locked)
        XCTAssertEqual(WindowMode.locked.next, .normal)
        let mixed = WindowModeTable(default: .normal, perMonitor: ["M": .locked])
        XCTAssertEqual(mixed.cycled(), WindowModeTable(default: .magnet), "after the default's mode, every monitor")
    }

    // MARK: - magnet (§23.2)

    func testMagnetZoneUnderCursor() {
        let hit = MagnetMath.hit(cursor: Point(x: 480, y: 300), displays: [Self.mid], basePresets: ["M": quarters])
        XCTAssertEqual(hit?.zones, [1])
        XCTAssertEqual(hit?.displayIndex, 1)
        XCTAssertEqual(hit?.frame, Rect(x: 0, y: 25, width: 960, height: 528))
        XCTAssertEqual(MagnetMath.target(cursor: Point(x: 1500, y: 900), displays: [Self.mid], basePresets: ["M": quarters]),
                       Rect(x: 960, y: 553, width: 960, height: 527), "zone 4")
        // with a gap the frame is the keyboard placement's (gap included)
        let gapped = MagnetMath.hit(cursor: Point(x: 480, y: 300), displays: [Self.mid], basePresets: ["M": quarters], gap: 8)
        XCTAssertEqual(gapped?.frame, Rect(x: 8, y: 33, width: 948, height: 516))
    }

    func testMagnetMenuBarStripCountsAsTopRow() {
        XCTAssertEqual(MagnetMath.hit(cursor: Point(x: 1400, y: 5), displays: [Self.mid], basePresets: ["M": quarters])?.zones, [2])
    }

    func testMagnetCrossMonitorUsesThatMonitorsSplit() {
        let displays = [Self.left, Self.mid]
        let grids = ["M": quarters, "L": halves]
        let hit = MagnetMath.hit(cursor: Point(x: -500, y: 300), displays: displays, basePresets: grids)
        XCTAssertEqual(hit?.displayIndex, 1)
        XCTAssertEqual(hit?.displayID, "L")
        XCTAssertEqual(hit?.zones, [2], "the left monitor's halves, right half")
        XCTAssertEqual(hit?.frame, Rect(x: -960, y: -175, width: 960, height: 1055))
    }

    func testMagnetNoBasePresetIsFree() {
        XCTAssertNil(MagnetMath.hit(cursor: Point(x: -500, y: 300), displays: [Self.left, Self.mid], basePresets: ["M": quarters]))
        XCTAssertNil(MagnetMath.hit(cursor: Point(x: 5000, y: 300), displays: [Self.mid], basePresets: ["M": quarters]),
                     "off every display")
    }

    func testMagnetMergeNearBorderWithin15Percent() {
        // zone 1 is 960 × 528: 15 % = 144 pt from its right edge (x 960), 79.2 pt from its bottom edge (y 553)
        let grids = ["M": quarters]
        XCTAssertEqual(MagnetMath.hit(cursor: Point(x: 900, y: 300), displays: [Self.mid], basePresets: grids)?.zones, [1, 2])
        XCTAssertEqual(MagnetMath.hit(cursor: Point(x: 900, y: 300), displays: [Self.mid], basePresets: grids)?.frame,
                       Rect(x: 0, y: 25, width: 1920, height: 528), "the rectangle around both (§16.11)")
        XCTAssertEqual(MagnetMath.hit(cursor: Point(x: 800, y: 300), displays: [Self.mid], basePresets: grids)?.zones, [1],
                       "160 pt from the border: outside 15 %")
        XCTAssertEqual(MagnetMath.hit(cursor: Point(x: 480, y: 500), displays: [Self.mid], basePresets: grids)?.zones, [1, 3])
        XCTAssertEqual(MagnetMath.hit(cursor: Point(x: 900, y: 500), displays: [Self.mid], basePresets: grids)?.zones,
                       [1, 2, 3, 4], "near the corner: all four")
        XCTAssertEqual(MagnetMath.hit(cursor: Point(x: 30, y: 300), displays: [Self.mid], basePresets: grids)?.zones, [1],
                       "a monitor edge has no neighbour")
    }

    func testMagnetEdgeSnapWithin20Points() {
        let usable = Self.mid.visibleFrame
        // every edge within 20 pt of zone 1's edges → zone 1
        XCTAssertEqual(MagnetMath.snapEdges(frame: Rect(x: 10, y: 40, width: 930, height: 500), grid: quarters, usable: usable),
                       Rect(x: 0, y: 25, width: 960, height: 528))
        // the left edge 100 pt away stays; the right edge snaps to 960
        XCTAssertEqual(MagnetMath.snapEdges(frame: Rect(x: 100, y: 25, width: 845, height: 528), grid: quarters, usable: usable),
                       Rect(x: 100, y: 25, width: 860, height: 528))
        // 21 pt off: unchanged
        let off = Rect(x: 21, y: 46, width: 918, height: 486)
        XCTAssertEqual(MagnetMath.snapEdges(frame: off, grid: quarters, usable: usable), off)
    }

    // MARK: - fight guard (§23.3)

    func testRevertBudgetFiveInTenSeconds() {
        var b = RevertBudget()
        for t in [0, 1000, 2000, 3000, 4000] { XCTAssertTrue(b.allow(at: t), "revert at \(t)") }
        XCTAssertFalse(b.allow(at: 5000), "the 6th within 10 s releases the lock")
        var c = RevertBudget()
        for t in [0, 1000, 2000, 3000, 4000] { c.allow(at: t) }
        XCTAssertTrue(c.allow(at: 10_000), "the first revert left the window")
    }

    // MARK: - configuration

    func testConfigWindowModeAndKeys() throws {
        let (c, _) = try ConfigurationLoader.parse("""
        [window_mode]
        default = "magnet"
        per_monitor = { "UUID-A" = "locked", "UUID-B" = "normal" }
        [keys]
        unlock = "v"
        mode_cycle = "ctrl+alt+m"
        """)
        XCTAssertEqual(c.windowModes, WindowModeTable(default: .magnet, perMonitor: ["UUID-A": .locked, "UUID-B": .normal]))
        XCTAssertEqual(c.keys.unlock, .v)
        XCTAssertEqual(c.keys.modeCycle, KeyChord(modifiers: [.control, .option], key: .m))
    }

    func testConfigDefaultsHaveNoModeKeys() throws {
        let c = try ConfigurationLoader.parse("").0
        XCTAssertEqual(c.windowModes, WindowModeTable(default: .normal))
        XCTAssertNil(c.keys.unlock, "§20.1: no right-hand default `u`")
        XCTAssertNil(c.keys.modeCycle)
    }

    func testConfigWindowModeErrors() {
        XCTAssertThrowsError(try ConfigurationLoader.parse("[window_mode]\ndefault = \"sticky\"\n")) { e in
            XCTAssertEqual((e as? ConfigError)?.line, 2)
        }
        XCTAssertThrowsError(try ConfigurationLoader.parse("[window_mode]\nper_monitor = { \"X\" = \"glue\" }\n"))
        XCTAssertThrowsError(try ConfigurationLoader.parse("[keys]\nmode_cycle = \"m\"\n"), "needs ctrl, alt or cmd")
    }

    func testConfigModeCycleClashIsZE403() {
        XCTAssertThrowsError(try ConfigurationLoader.parse("[keys]\nmode_cycle = \"alt+tab\"\n")) { e in
            XCTAssertEqual((e as? ConfigError)?.code, .ze403)
            XCTAssertEqual((e as? ConfigError)?.line, 2)
        }
        XCTAssertThrowsError(try ConfigurationLoader.parse("[focus]\nwest = \"alt+a\"\n[keys]\nmode_cycle = \"alt+a\"\n")) { e in
            XCTAssertEqual((e as? ConfigError)?.code, .ze403, "a focus chord")
        }
        XCTAssertThrowsError(try ConfigurationLoader.parse("[keys]\nmode_cycle = \"alt+grave\"\n")) { e in
            XCTAssertEqual((e as? ConfigError)?.code, .ze403, "the window picker chord")
        }
    }

    func testConfigUnlockKeyClashOnMonitorNumbersIsZE403() {
        XCTAssertThrowsError(try ConfigurationLoader.parse("[keys]\nunlock = \"g\"\n")) { e in
            XCTAssertEqual((e as? ConfigError)?.code, .ze403, "g is the multi picker on the monitor numbers")
        }
        XCTAssertThrowsError(try ConfigurationLoader.parse("[keys]\nunlock = \"1\"\n")) { e in
            XCTAssertEqual((e as? ConfigError)?.code, .ze403)
        }
    }

    func testModeCycleIsAuditedForSystemShortcuts() {
        var c = ZonepadConfiguration.defaults
        c.keys.modeCycle = KeyChord(modifiers: .option, key: .m)
        XCTAssertTrue(ShortcutAudit.specialCharacterChords(configuration: c).contains { $0.binding == "keys.mode_cycle" })
    }

    // MARK: - machine

    func testModeCycleChordIdle() {
        var c = ZonepadConfiguration.defaults
        c.keys.modeCycle = KeyChord(modifiers: [.control, .option], key: .m)
        var m = InputMachine(configuration: c)
        let r = m.handle(.keyDown(KeyStroke(key: .m, modifiers: [.control, .option]), at: 0), context: InputContext(monitorCount: 2))
        XCTAssertTrue(r.swallow)
        XCTAssertEqual(r.effects, [.cycleWindowMode])
        XCTAssertEqual(m.stage, .idle, "no session")
        XCTAssertTrue(m.handle(.keyUp(.m, at: 5), context: InputContext(monitorCount: 2)).swallow)
        XCTAssertTrue(m.isIdleChord(KeyStroke(key: .m, modifiers: [.control, .option])), "the license gate knows it")
        var plain = InputMachine(configuration: .defaults)
        XCTAssertFalse(plain.handle(.keyDown(KeyStroke(key: .m, modifiers: [.control, .option]), at: 0),
                                    context: InputContext(monitorCount: 2)).swallow, "unset: passes through")
    }

    func testUnlockKeyOnMonitorNumbers() {
        var c = ZonepadConfiguration.defaults
        c.keys.unlock = .v
        var m = InputMachine(configuration: c)
        let ctx = InputContext(monitorCount: 2)
        m.handle(.keyDown(KeyStroke(key: .tab, modifiers: .option), at: 0), context: ctx)
        m.handle(.keyUp(.tab, at: 1), context: ctx)
        m.handle(.modifiers([], at: 2), context: ctx)
        let effects = m.handle(.keyDown(KeyStroke(key: .v, modifiers: []), at: 10), context: ctx).effects
        XCTAssertEqual(effects.first, .unlockTarget)
        XCTAssertTrue(effects.contains(.endSession(.unlocked)))
        XCTAssertEqual(m.stage, .idle)
        // unset: v is just an unexpected key on the numbers
        var plain = InputMachine(configuration: .defaults)
        plain.handle(.keyDown(KeyStroke(key: .tab, modifiers: .option), at: 0), context: ctx)
        XCTAssertFalse(plain.handle(.keyDown(KeyStroke(key: .v, modifiers: []), at: 10), context: ctx).effects.contains(.unlockTarget))
    }

    // MARK: - CLI

    func testCLIModeAndUnlock() throws {
        XCTAssertEqual(try CLIParser.parse(["mode", "magnet"]).get(), .request(.mode(.magnet, monitor: nil), json: false))
        XCTAssertEqual(try CLIParser.parse(["mode", "locked", "--monitor", "2"]).get(),
                       .request(.mode(.locked, monitor: 2), json: false))
        XCTAssertEqual(try CLIParser.parse(["mode", "status"]).get(), .request(.mode(nil, monitor: nil), json: false))
        XCTAssertEqual(try CLIParser.parse(["unlock"]).get(), .request(.unlock, json: false))
        XCTAssertThrowsError(try CLIParser.parse(["mode"]).get())
        XCTAssertThrowsError(try CLIParser.parse(["mode", "sticky"]).get())
        XCTAssertThrowsError(try CLIParser.parse(["mode", "magnet", "--monitor", "0"]).get())
        XCTAssertThrowsError(try CLIParser.parse(["unlock", "now"]).get())
        XCTAssertTrue(CLIParser.helpText.contains("mode <normal|magnet|locked|status>"))
        // fix round 1 (I1): the saved modes can be forgotten
        XCTAssertEqual(try CLIParser.parse(["mode", "--reset"]).get(), .request(.modeReset, json: false))
        XCTAssertEqual(try CLIParser.parse(["mode", "reset"]).get(), .request(.modeReset, json: false))
        XCTAssertThrowsError(try CLIParser.parse(["mode", "--reset", "--monitor", "2"]).get())
        XCTAssertTrue(CLIParser.helpText.contains("mode --reset"))
    }
}
