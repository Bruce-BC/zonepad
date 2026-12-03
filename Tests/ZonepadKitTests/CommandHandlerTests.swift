import XCTest
import ZonepadCore
@testable import ZonepadKit

final class CommandHandlerTests: XCTestCase {
    func testHandlerPlaceUsesSameEngine() {
        let r = Rig(); let w = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300))
        r.ax.focused = w
        let res = r.handler().handle(.place(address: "2.3.12", app: nil))
        XCTAssertTrue(res.ok, res.message)
        XCTAssertEqual(w.frame, r.expected("2.3.12"))
    }

    func testHandlerPlaceByAppName() {
        let r = Rig()
        let focused = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300))
        let app = FakeWindow(frame: Rect(x: 200, y: 200, width: 400, height: 300))
        r.ax.focused = focused; r.ax.apps["Safari"] = app
        XCTAssertTrue(r.handler().handle(.place(address: "2.1.1", app: "Safari")).ok)
        XCTAssertEqual(app.setFrameCalls.count, 1)
        XCTAssertFalse(focused.touched)
        XCTAssertFalse(r.handler().handle(.place(address: "2.1.1", app: "Nope")).ok)
    }

    func testHandlerPlaceAcceptsLettersAndPrintsGridLetters() {  // §16.20
        let r = Rig(); let w = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300))
        r.ax.focused = w
        let res = r.handler().handle(.place(address: "2.q.15", app: nil))
        XCTAssertEqual(res.message, "placed 2.q.12qw")
        XCTAssertEqual(w.frame, r.expected("2.q.1w"))
        XCTAssertEqual(r.handler().handle(.list(.presets)).message.split(separator: "\n").first { $0.hasPrefix("q ") },
                       "q  sixths  2 rows × 3 columns  zones 1 2 3 q w e")
    }

    /// §16.24 ZP-98: an old 4-way digit address (`3` · `4` on preset 3) is refused while preset 3 is the default
    /// `12/qw` grid — never placed in another zone — and the reply names the new letters.
    func testHandlerRefusesOldQuarterDigits() {
        let r = Rig(); let w = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300))
        r.ax.focused = w
        let res = r.handler().handle(.place(address: "2.3.4", app: nil))
        XCTAssertFalse(res.ok)
        XCTAssertEqual(res.message, "2.3.4: the 4-way split's zones are 1 2 q w since v1.1 — zone 4 is now w (try 2.3.w); nothing placed")
        XCTAssertFalse(w.touched)
        XCTAssertEqual(r.handler().handle(.place(address: "2.3.34", app: nil)).message,
                       "2.3.34: the 4-way split's zones are 1 2 q w since v1.1 — zones 3 4 are now q w (try 2.3.qw); nothing placed")
        let ok = r.handler().handle(.place(address: "2.3.2w", app: nil))
        XCTAssertEqual(ok.message, "placed 2.3.2w")
        XCTAssertEqual(w.frame, r.expected("2.3.2w"))
        XCTAssertEqual(r.handler().handle(.place(address: "2.3.qw", app: nil)).message, "placed 2.3.qw")
    }

    /// A user-written `[presets.3] grid = ["12","34"]` keeps the old digits exactly.
    func testHandlerPlacesOldDigitsWithTheUsersOwnGrid() throws {
        let r = Rig(); let w = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300))
        r.ax.focused = w
        var c = r.service.configuration
        c.presets[.three] = try PresetGrid(name: "quarters", rows: ["12", "34"])
        r.service.configuration = c
        let res = r.handler().handle(.place(address: "2.3.4", app: nil))
        XCTAssertEqual(res.message, "placed 2.3.4")
        let m = FakeDisplays.mid.visibleFrame
        XCTAssertEqual(w.frame?.minX ?? 0, m.minX + m.width / 2, accuracy: 20, "bottom right, as before")
        XCTAssertEqual(r.handler().handle(.list(.presets)).message.split(separator: "\n").first { $0.hasPrefix("3 ") },
                       "3  quarters  2 rows × 2 columns  zones 1 2 3 4")
    }

    // ZP-57 step 0: `debug mc-dump` replies when the probe finishes; other requests reply at once
    func testMissionControlDumpRepliesThroughTheProbe() {
        let r = Rig()
        var seen: MCDumpOptions?
        var finish: ((ZonepadResponse) -> Void)?
        let h = CommandHandler(service: r.service, reload: { ZonepadResponse(ok: true, message: "r") },
                               doctor: { ZonepadResponse(ok: true, message: "d") }, quit: {},
                               missionControlDump: { o, done in seen = o; finish = done })
        var replies: [ZonepadResponse] = []
        h.handle(.debugMissionControlDump(MCDumpOptions(overlay: true)), reply: { replies.append($0) })
        XCTAssertEqual(seen, MCDumpOptions(overlay: true))
        XCTAssertTrue(replies.isEmpty, "no reply until the probe is done")
        finish?(ZonepadResponse(ok: true, message: "summary"))
        XCTAssertEqual(replies.map(\.message), ["summary"])

        h.handle(.list(.presets), reply: { replies.append($0) })
        XCTAssertEqual(replies.count, 2, "ordinary requests reply synchronously")

        r.ax.trusted = false
        h.handle(.debugMissionControlDump(MCDumpOptions()), reply: { replies.append($0) })
        XCTAssertFalse(replies.last!.ok)
        XCTAssertTrue(replies.last!.message.contains("Accessibility"))
        XCTAssertFalse(r.handler().handle(.debugMissionControlDump(MCDumpOptions())).ok, "no probe wired → error, not a hang")
    }

    // §16.21 step 0: `zonepad debug window` — AX facts about the focused window, never its title
    func testDebugWindowOutputHasNoTitle() {
        let r = Rig()
        let w = FakeWindow(frame: Rect(x: 859, y: -1049, width: 958, height: 1048), pid: 7699)
        r.ax.add(id: 1, app: "ego lite", w)  // the window list knows a title ("t1"); `debug window` must not print it
        r.ax.focused = w
        r.ax.debugInfo = WindowDebugInfo(appName: "ego lite", pid: 7699, focusedWindow: .no, mainWindow: .yes,
                                         standardWindows: 1, sizeSettable: true, positionSettable: false,
                                         enhancedUserInterface: true, frame: w.frame, capture: "main")
        let res = r.handler().handle(.debugWindow)
        XCTAssertTrue(res.ok, res.message)
        XCTAssertEqual(res.message.split(separator: "\n").map(String.init), [
            "app: ego lite (pid 7699)",
            "AXFocusedWindow: no",
            "AXMainWindow: yes",
            "standard windows: 1",
            "size settable: yes",
            "position settable: no",
            "AXEnhancedUserInterface: true",
            "frame: 859,-1049,958x1048",
            "capture: main",
        ])
        XCTAssertFalse(res.message.contains("t1"))
        XCTAssertFalse(res.message.lowercased().contains("title"))
        r.ax.debugInfo?.enhancedUserInterface = nil
        r.ax.debugInfo?.frame = nil
        r.ax.debugInfo?.sizeSettable = nil
        let absent = r.handler().handle(.debugWindow).message
        XCTAssertTrue(absent.contains("AXEnhancedUserInterface: absent") && absent.contains("frame: none")
                      && absent.contains("size settable: unknown"), absent)
        r.ax.debugInfo = nil
        XCTAssertEqual(r.handler().handle(.debugWindow), ZonepadResponse(ok: false, message: "no focused app"))
        r.ax.trusted = false
        let untrusted = r.handler().handle(.debugWindow)
        XCTAssertFalse(untrusted.ok)
        XCTAssertTrue(untrusted.message.contains("Accessibility"))
    }

    func testHandlerBadAddress() {
        let r = Rig()
        let res = r.handler().handle(.place(address: "x", app: nil))
        XCTAssertFalse(res.ok)
        XCTAssertTrue(res.message.hasPrefix("invalid address: "), res.message)
    }

    func testHandlerListMonitorsJSON() throws {
        let r = Rig()
        let res = r.handler().handle(.list(.monitors))
        XCTAssertTrue(res.ok)
        let arr = try JSONSerialization.jsonObject(with: Data(res.json!.utf8)) as! [[String: Any]]
        XCTAssertEqual(arr.map { $0["index"] as! Int }, [1, 2, 3])
    }

    func testHandlerListTextHasOneLinePerItem() {
        let r = Rig()
        let mon = r.handler().handle(.list(.monitors))
        let lines = mon.message.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.first, "monitors  order: left-to-right")  // §16.18: the order mode
        XCTAssertEqual(lines.count, 1 + 3, mon.message)
        XCTAssertTrue(lines.dropFirst().first?.hasPrefix("1  ") ?? false, mon.message)
        let pre = r.handler().handle(.list(.presets)).message.split(separator: "\n").map(String.init)
        XCTAssertEqual(pre.first, "presets")
        XCTAssertEqual(pre.count, 1 + 9, pre.joined(separator: "\n"))
        XCTAssertTrue(pre.contains { $0.hasPrefix("q  ") && $0.contains("2 rows × 3 columns") }, pre.joined(separator: "\n"))
        r.ax.windows = []
        r.ax.add(id: 7, app: "Safari", FakeWindow(frame: Rect(x: 10, y: 20, width: 300, height: 200)))
        let win = r.handler().handle(.list(.windows)).message.split(separator: "\n").map(String.init)
        XCTAssertEqual(win, ["windows", "7  Safari — t7  300x200 at 10,20"])
    }

    func testHandlerListEncodeErrorIsReportedNotEmpty() {
        let r = Rig()
        let bad = Rect(x: .nan, y: 0, width: 100, height: 100)  // JSONEncoder refuses non-finite numbers
        r.disp.list = [DisplayInfo(id: "N", frame: bad, visibleFrame: bad)]
        let res = r.handler().handle(.list(.monitors))
        XCTAssertFalse(res.ok, "an encode failure is not an empty list")
        XCTAssertNil(res.json)
        XCTAssertTrue(res.message.contains("cannot encode"), res.message)
    }

    func testHandlerWithoutPermissionFailsClearly() {
        let r = Rig(); r.ax.trusted = false
        for req: ZonepadRequest in [.place(address: "1.1.1", app: nil), .focusDirection(.west), .focusMonitor(1), .list(.windows)] {
            let res = r.handler().handle(req)
            XCTAssertFalse(res.ok); XCTAssertTrue(res.message.contains("Accessibility"), res.message)
        }
        XCTAssertTrue(r.handler().handle(.list(.presets)).ok)
    }

    func testHandlerFocusAndReloadQuit() {
        let r = Rig()
        let m = FakeWindow(frame: Rect(x: 800, y: 300, width: 400, height: 300))
        let l = FakeWindow(frame: Rect(x: -1000, y: 300, width: 400, height: 300))
        r.ax.add(id: 1, m); r.ax.add(id: 2, l); r.ax.focused = m
        var quit = false
        let h = CommandHandler(service: r.service, reload: { ZonepadResponse(ok: true, message: "reloaded") },
                               doctor: { ZonepadResponse(ok: true, message: "d") }, quit: { quit = true })
        XCTAssertTrue(h.handle(.focusDirection(.west)).ok)
        XCTAssertTrue(h.handle(.focusMonitor(1)).ok)
        XCTAssertEqual(h.handle(.reload).message, "reloaded")
        XCTAssertTrue(h.handle(.quit).ok); XCTAssertTrue(quit)
        XCTAssertFalse(h.handle(.focusDirection(.north)).ok)
    }

    func testHandlerPinOnOffStatusClear() {
        var c = ZonepadConfiguration.defaults; c.pinningEnabled = false
        let r = Rig(config: c); let h = r.handler()
        XCTAssertEqual(h.handle(.pin(.status)).message, "pinning: off (config)\npinned: 0")
        XCTAssertEqual(h.handle(.pin(.on)).message, "pinning: on (menu/cli)\npinned: 0")
        let w = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300))
        r.ax.focused = w
        XCTAssertTrue(h.handle(.place(address: "2.3.1", app: nil)).ok)
        r.ax.add(id: 1, w)
        XCTAssertEqual(h.handle(.pin(.status)).message, "pinning: on (menu/cli)\npinned: 1")
        XCTAssertTrue(h.handle(.pin(.off)).message.hasPrefix("pinning: off (menu/cli)"))
        XCTAssertTrue(h.handle(.pin(.clear)).ok)
        XCTAssertEqual(h.handle(.pin(.status)).message, "pinning: off (menu/cli)\npinned: 0")
    }

    /// §16.23 ZP-69: `zonepad pin mode` sets the override (until restart) and reports the mode in force.
    func testHandlerPinMode() {
        var c = ZonepadConfiguration.defaults; c.pinningOnOccupied = .overlap
        let r = Rig(config: c); let h = r.handler()
        XCTAssertEqual(h.handle(.pinMode(nil)).message, "on_occupied: overlap (config)")
        let res = h.handle(.pinMode(.block))
        XCTAssertTrue(res.ok)
        XCTAssertEqual(res.message, "on_occupied: block (cli)")
        XCTAssertEqual(r.service.pins.occupiedPolicy(r.service.configuration), .block)
        XCTAssertEqual(h.handle(.pinMode(.swap)).message, "on_occupied: swap (cli)")
        XCTAssertEqual(h.handle(.pinMode(nil)).message, "on_occupied: swap (cli)")
        XCTAssertTrue(h.handle(.pin(.off)).ok)
        XCTAssertEqual(h.handle(.pinMode(nil)).message,
                       "on_occupied: swap (cli)\npinning is off: nothing is pinned, so the mode has no effect")
    }

    func testHandlerListFavoritesText() {
        var c = ZonepadConfiguration.defaults
        c.favorites = ["1.3.12", "2.q.1"].map { ZoneAddress.parse($0)! }
        let res = Rig(config: c).handler().handle(.list(.favorites))
        XCTAssertTrue(res.ok)
        XCTAssertEqual(res.message, "favorites\n★1  1.3.12\n★2  2.q.1")
        XCTAssertNotNil(res.json)
    }

    func testPlaceFullScreenReportsLeavingFullScreen() {
        let r = Rig(); let w = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300)); w.isFullScreen = true
        r.ax.focused = w
        let resp = r.handler().handle(.place(address: "2.3.12", app: nil))
        XCTAssertTrue(resp.ok)
        XCTAssertEqual(resp.message, "leaving full screen, then placing 2.3.12")
    }

    func testDoctorFirstLineIsBuild() {  // spec §16.6b: the installed commit heads the doctor output
        let r = Rig()
        let stamped = CommandHandler(service: r.service, reload: { ZonepadResponse(ok: true, message: "r") },
                                     doctor: { ZonepadResponse(ok: true, message: "zonepad doctor (app)\nconfig: ok") },
                                     quit: {}, buildCommit: "e48b17c-dirty")
        let lines = stamped.handle(.doctor).message.split(separator: "\n").map(String.init)
        // §26.2: the free build ends the doctor with the not-required line even without a license service
        XCTAssertEqual(lines, ["build: e48b17c-dirty", "zonepad doctor (app)", "config: ok"]
                       + (LicenseState.isRequired ? [] : ["license: not required (free build)"]))
        XCTAssertEqual(r.handler().handle(.doctor).message.split(separator: "\n").first, "build: unknown")  // swift run / tests
        XCTAssertEqual(BuildInfo.commit(["ZonepadBuildCommit": "abc1234"]), "abc1234")
        XCTAssertNil(BuildInfo.commit(["ZonepadBuildCommit": ""]))
        XCTAssertNil(BuildInfo.commit(nil))
        XCTAssertNil(BuildInfo.commit(["CFBundleName": "Zonepad"]))
        XCTAssertEqual(BuildInfo.line(nil), "build: unknown")
        XCTAssertEqual(BuildInfo.line("abc1234"), "build: abc1234")
    }

    func testDoctorPrefixLatencyLine() {  // spec §16.2
        XCTAssertEqual(CommandHandler.prefixLatencyLine(nil), "prefix → overlay: not measured yet")
        XCTAssertEqual(CommandHandler.prefixLatencyLine(12), "prefix → overlay: 12 ms")
        XCTAssertEqual(CommandHandler.prefixLatencyLine(12, delayedMs: 0), "prefix → overlay: 12 ms")
        XCTAssertEqual(CommandHandler.prefixLatencyLine(nil, delayedMs: 80), "prefix → overlay: not measured yet")
    }

    // MARK: - wildcard (spec §16.12)

    func testListMonitorsShowsOrientationAndEmpty() throws {
        let r = Rig()
        let portrait = DisplayInfo(id: "P", frame: Rect(x: 1920, y: 0, width: 1080, height: 1920),
                                   visibleFrame: Rect(x: 1920, y: 25, width: 1080, height: 1895))
        r.disp.list = [portrait, FakeDisplays.mid, FakeDisplays.left]
        r.ax.focused = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300))  // the window `place` would move, on mid
        r.ax.add(id: 5, FakeWindow(frame: Rect(x: -1900, y: -150, width: 1000, height: 800), pid: 200))  // fills left
        let res = r.handler().handle(.list(.monitors))
        let lines = res.message.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.count, 4, res.message)
        XCTAssertTrue(lines[1].hasPrefix("1  ") && lines[1].hasSuffix("  landscape"), lines[1])
        XCTAssertTrue(lines[2].hasPrefix("2  ") && lines[2].hasSuffix("  landscape  empty"), lines[2])
        XCTAssertTrue(lines[3].hasPrefix("3  ") && lines[3].hasSuffix("  portrait  empty"), lines[3])
        let arr = try JSONSerialization.jsonObject(with: Data(res.json!.utf8)) as! [[String: Any]]
        XCTAssertEqual(arr.map { $0["orientation"] as! String }, ["landscape", "landscape", "portrait"])
        XCTAssertEqual(arr.map { $0["empty"] as! Bool }, [false, true, true])
    }

    func testDoctorShowsWildcard() {
        XCTAssertEqual(CommandHandler.wildcardLine(.defaults), "wildcard: on")
        var c = ZonepadConfiguration.defaults
        c.wildcardEnabled = false
        XCTAssertEqual(CommandHandler.wildcardLine(c), "wildcard: off")
    }

    // MARK: - §20.1 ZP-56 special characters

    func testDoctorWarnsAltLetterChords() {
        XCTAssertEqual(CommandHandler.specialCharacterLine(.defaults),  // §20.3: alt+h j k l = ˙ ∆ ˚ ¬
                       "warning: alt+letter chords block typing macOS special characters (alt+h = ˙, alt+j = ∆): "
                       + "focus.west alt+h, focus.south alt+j, focus.north alt+k, focus.east alt+l — change or remove them in config.toml")
        var c = ZonepadConfiguration.defaults
        c.focus = [:]
        XCTAssertNil(CommandHandler.specialCharacterLine(c), "alt+tab and alt+grave are no letters")
        c.focus = [.west: KeyChord(modifiers: [.control, .option], key: .h), .east: KeyChord(modifiers: .command, key: .l)]
        XCTAssertNil(CommandHandler.specialCharacterLine(c), "with ctrl or cmd alt types nothing")
        c.focus = [.east: KeyChord(modifiers: [.option, .shift], key: .l)]
        c.prefix = KeyChord(modifiers: .option, key: .p)
        XCTAssertEqual(CommandHandler.specialCharacterLine(c),
                       "warning: alt+letter chords block typing macOS special characters (alt+h = ˙, alt+j = ∆): "
                       + "prefix alt+p, focus.east alt+shift+l — change or remove them in config.toml")
    }

    // MARK: - license gate (§18.8)

    private func licenseService(trialStartedDaysAgo days: Double) -> LicenseService {
        let now = Date()
        let store = InMemorySecretStore()
        store.items[LicenseService.trialAccount] = try! JSONEncoder().encode(
            TrialRecord(firstLaunch: now.addingTimeInterval(-days * 86_400), lastSeen: now))
        let s = LicenseService(provider: nil, store: store, deviceID: { "dev" }, now: { now })
        s.start()
        return s
    }

    func testExpiredTrialBlocksPlaceCLI() {
        let r = Rig(); let w = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300))
        r.ax.focused = w
        let h = CommandHandler(service: r.service, reload: { ZonepadResponse(ok: true, message: "reloaded") },
                               doctor: { ZonepadResponse(ok: true, message: "doctor") }, quit: {},
                               license: licenseService(trialStartedDaysAgo: 10))
        #if ZONEPAD_NO_LICENSE
        XCTAssertTrue(h.handle(.place(address: "2.3.12", app: nil)).ok)
        #else
        for request in [ZonepadRequest.place(address: "2.3.12", app: nil), .focusDirection(.west), .focusMonitor(1)] {
            let res = h.handle(request)
            XCTAssertFalse(res.ok, "\(request)")
            XCTAssertEqual(res.exitCode, 3)
            XCTAssertEqual(res.processExitCode, 3)
            XCTAssertTrue(res.message.hasPrefix("license required"), res.message)
        }
        XCTAssertFalse(w.touched, "no window moved")
        // what keeps working without a license
        XCTAssertTrue(h.handle(.list(.presets)).ok)
        XCTAssertTrue(h.handle(.list(.monitors)).ok)
        XCTAssertTrue(h.handle(.reload).ok)
        XCTAssertTrue(h.handle(.doctor).ok)
        let status = h.handle(.license(.status))
        XCTAssertTrue(status.ok)
        XCTAssertEqual(status.message, "license: expired — tiling off (zonepad license activate <key>)")
        #endif

        // inside the trial the gate is open
        let open = CommandHandler(service: r.service, reload: { ZonepadResponse(ok: true, message: "r") },
                                  doctor: { ZonepadResponse(ok: true, message: "d") }, quit: {},
                                  license: licenseService(trialStartedDaysAgo: 2))
        XCTAssertTrue(open.handle(.place(address: "2.3.12", app: nil)).ok)
        XCTAssertEqual(w.frame, r.expected("2.3.12"))
    }

    func testLicenseActivateRepliesLater() {
        XCTAssertTrue(CommandHandler.repliesLater(.license(.activate(key: "k"))))
        XCTAssertTrue(CommandHandler.repliesLater(.license(.deactivate)))
        XCTAssertFalse(CommandHandler.repliesLater(.license(.status)))
        let r = Rig()
        let h = CommandHandler(service: r.service, reload: { ZonepadResponse(ok: true, message: "r") },
                               doctor: { ZonepadResponse(ok: true, message: "d") }, quit: {},
                               license: licenseService(trialStartedDaysAgo: 0))
        let done = expectation(description: "reply")
        h.handle(.license(.activate(key: "ZP-1")), reply: { res in
            // §26.2: the free build answers every license command with the not-required line, exit 0
            XCTAssertEqual(res.ok, !LicenseState.isRequired)
            XCTAssertEqual(res.message, LicenseState.isRequired ? "No license server configured" : "license: not required (free build)")
            done.fulfill()
        })
        wait(for: [done], timeout: 2)
        #if ZONEPAD_NO_LICENSE
        XCTAssertEqual(r.handler().handle(.license(.status)), ZonepadResponse(ok: true, message: "license: not required (free build)"))
        #else
        XCTAssertFalse(r.handler().handle(.license(.status)).ok, "no license service wired")
        #endif
    }

    /// §26.2 ZP-66: the free build wires no license service; `license …` and doctor still answer, exit 0.
    func testFreeBuildLicenseCommandsWithoutService() {
        let r = Rig()
        let h = r.handler()
        let lines = h.handle(.doctor).message.split(separator: "\n").map(String.init)
        #if ZONEPAD_NO_LICENSE
        for command in [LicenseCommand.status, .activate(key: "ZP-1"), .deactivate] {
            let res = h.handle(.license(command))
            XCTAssertEqual(res, ZonepadResponse(ok: true, message: "license: not required (free build)"), "\(command)")
            XCTAssertEqual(res.processExitCode, 0)
            let done = expectation(description: "reply \(command)")
            h.handle(.license(command), reply: { XCTAssertEqual($0.message, "license: not required (free build)"); done.fulfill() })
            wait(for: [done], timeout: 2)
        }
        XCTAssertTrue(lines.contains("license: not required (free build)"), "\(lines)")
        #else
        XCTAssertFalse(lines.contains { $0.hasPrefix("license:") }, "no service wired → no line")
        #endif
    }

    // MARK: - support (§26.1 ZP-67)

    func testSupportOpensTheDonationLinkOnce() {
        let r = Rig()
        let url = URL(string: "https://example.org/donate")!
        var opened: [URL] = []
        let h = CommandHandler(service: r.service, reload: { ZonepadResponse(ok: true, message: "r") },
                               doctor: { ZonepadResponse(ok: true, message: "d") }, quit: {},
                               donationURL: url, openURL: { opened.append($0) })
        r.ax.trusted = false  // opening a link needs no Accessibility permission
        let res = h.handle(.support)
        XCTAssertEqual(res, ZonepadResponse(ok: true, message: "https://example.org/donate"))
        XCTAssertEqual(opened, [url], "opened exactly once, nothing else")
        XCTAssertFalse(CommandHandler.repliesLater(.support))
    }

    func testSupportWithoutLinkSaysNotSet() {
        let r = Rig()
        var opened: [URL] = []
        let h = CommandHandler(service: r.service, reload: { ZonepadResponse(ok: true, message: "r") },
                               doctor: { ZonepadResponse(ok: true, message: "d") }, quit: {},
                               donationURL: nil, openURL: { opened.append($0) })
        let res = h.handle(.support)
        XCTAssertEqual(res, ZonepadResponse(ok: false, message: "support link not set"))
        XCTAssertEqual(res.processExitCode, 1)
        XCTAssertTrue(opened.isEmpty)
    }

    /// Task 6d: `zonepad support ko-fi` opens the Ko-fi page once; empty = `ko-fi link not set`.
    func testSupportKoFi() {
        let r = Rig()
        var opened: [URL] = []
        let h = CommandHandler(service: r.service, reload: { ZonepadResponse(ok: true, message: "r") },
                               doctor: { ZonepadResponse(ok: true, message: "d") }, quit: {},
                               donationURL: URL(string: "https://github.com/sponsors/a"), openURL: { opened.append($0) })
        XCTAssertEqual(h.handle(.supportKoFi), ZonepadResponse(ok: false, message: "ko-fi link not set"))
        h.koFiURL = URL(string: "https://ko-fi.com/b")
        XCTAssertEqual(h.handle(.supportKoFi), ZonepadResponse(ok: true, message: "https://ko-fi.com/b"))
        XCTAssertEqual(opened, [URL(string: "https://ko-fi.com/b")!])
        XCTAssertFalse(CommandHandler.repliesLater(.supportKoFi))
    }

    func testDoctorLicenseLine() {
        let r = Rig()
        let h = CommandHandler(service: r.service, reload: { ZonepadResponse(ok: true, message: "r") },
                               doctor: { ZonepadResponse(ok: true, message: "zonepad doctor (app)") }, quit: {},
                               license: licenseService(trialStartedDaysAgo: 1))
        let lines = h.handle(.doctor).message.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.first, "build: unknown")
        #if ZONEPAD_NO_LICENSE
        XCTAssertTrue(lines.contains("license: not required (free build)"))
        #else
        XCTAssertTrue(lines.contains("license: trial, 6 days left"), "\(lines)")
        #endif
        #if !ZONEPAD_NO_LICENSE
        XCTAssertFalse(r.handler().handle(.doctor).message.contains("license:"), "no service wired → no line")
        #endif
    }

    // §21.3 ZP-72: doctor's `last_exit:` line, from the run marker
    func testDoctorShowsLastExit() {
        let r = Rig()
        let h = r.handler()
        XCTAssertFalse(h.handle(.doctor).message.contains("last_exit:"), "not wired: no line")
        h.lastExit = { .clean }
        XCTAssertTrue(h.handle(.doctor).message.split(separator: "\n").contains("last_exit: clean"))
        let started = Date(timeIntervalSince1970: 1_800_000_000)
        h.lastExit = { .abnormal(startedAt: started, build: "aaa", crashReports: [URL(fileURLWithPath: "/x/zonepad.ips")]) }
        let line = h.handle(.doctor).message.split(separator: "\n").first { $0.hasPrefix("last_exit:") }.map(String.init)
        XCTAssertEqual(line, "last_exit: abnormal \(PreviousRun.minuteFormatter.string(from: started)) (ZE901, crash report: found)")
        XCTAssertTrue(h.handle(.doctor).message.hasPrefix("build: "), "build stays the first line")
    }

    // §21.4 ZP-73: `zonepad report` goes to the wired builder; §21.1 codes on failures
    func testReportRequestAndResponseCodes() {
        let r = Rig()
        let h = r.handler()
        XCTAssertFalse(h.handle(.report(since: 60, out: nil)).ok, "not wired")
        var seen: (TimeInterval, URL?)?
        h.makeReport = { since, out in seen = (since, out); return ZonepadResponse(ok: true, message: "report: /x.zip") }
        XCTAssertEqual(h.handle(.report(since: 7_200, out: "/tmp/out")).message, "report: /x.zip")
        XCTAssertEqual(seen?.0, 7_200)
        XCTAssertEqual(seen?.1?.path, "/tmp/out")
        r.ax.trusted = false
        XCTAssertTrue(h.handle(.report(since: 60, out: nil)).ok, "a report needs no Accessibility permission")
        XCTAssertEqual(h.handle(.place(address: "2.3.12", app: nil)).code, "ZE101")
        r.ax.trusted = true
        r.ax.focused = nil
        XCTAssertEqual(h.handle(.place(address: "2.3.12", app: nil)).code, "ZE103")
        XCTAssertNil(h.handle(.list(.presets)).code, "success has no code")
    }

    // §21.4 「버그 보고…」 in the menu only when wired
    func testBugReportMenuItem() {
        func titles(_ bug: Bool) -> [String] {
            MenuBarController.items(status: nil, license: nil, pinsOn: false, loginOn: false, editSplit: false,
                                    monitorOrder: false, donationURL: nil, bugReport: bug, target: nil).map(\.title)
        }
        XCTAssertEqual(MenuBarController.bugReportMenuTitle, "Report a Bug…")
        XCTAssertFalse(titles(false).contains("Report a Bug…"))
        XCTAssertEqual(titles(true).suffix(2), ["Report a Bug…", "Quit zonepad"])
    }
}
