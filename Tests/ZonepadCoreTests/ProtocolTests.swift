import XCTest
@testable import ZonepadCore

final class ProtocolTests: XCTestCase {
    func testParseCommands() throws {
        XCTAssertEqual(try CLIParser.parse(["place", "1.3.12"]).get(), .request(.place(address: "1.3.12", app: nil), json: false))
        XCTAssertEqual(try CLIParser.parse(["place", "0.q.1234", "--app", "Ghostty"]).get(), .request(.place(address: "0.q.1234", app: "Ghostty"), json: false))
        XCTAssertEqual(try CLIParser.parse(["focus", "west"]).get(), .request(.focusDirection(.west), json: false))
        XCTAssertEqual(try CLIParser.parse(["focus", "monitor", "2"]).get(), .request(.focusMonitor(2), json: false))
        XCTAssertEqual(try CLIParser.parse(["list", "windows", "--json"]).get(), .request(.list(.windows), json: true))
        for c in ["reload", "doctor", "quit"] { XCTAssertNoThrow(try CLIParser.parse([c]).get()) }
        XCTAssertEqual(try CLIParser.parse(["--help"]).get(), .help)
        XCTAssertEqual(try CLIParser.parse([]).get(), .help)
        XCTAssertEqual(try CLIParser.parse(["--version"]).get(), .version)
        XCTAssertEqual(try CLIParser.parse(["app"]).get(), .runApp)
        for bad in [["place"], ["place", "9.v.1"], ["focus", "up"], ["list", "apps"], ["nope"],
                    ["focus", "monitor", "x"], ["place", "1.1.1", "--app"], ["reload", "extra"]] {
            XCTAssertThrowsError(try CLIParser.parse(bad).get(), "\(bad)")
        }
    }

    func testSupportCommandParses() throws {  // §26.1 ZP-67
        XCTAssertEqual(try CLIParser.parse(["support"]).get(), .request(.support, json: false))
        XCTAssertEqual(try CLIParser.parse(["support", "ko-fi"]).get(), .request(.supportKoFi, json: false))  // Task 6d
        XCTAssertThrowsError(try CLIParser.parse(["support", "paypal"]).get())
        XCTAssertTrue(CLIParser.helpText.contains("support [ko-fi]"))
        XCTAssertThrowsError(try CLIParser.parse(["support", "now"]).get())
        XCTAssertTrue(CLIParser.helpText.contains("support "))
        let data = try JSONEncoder().encode(ZonepadRequest.support)
        XCTAssertEqual(try JSONDecoder().decode(ZonepadRequest.self, from: data), .support)
    }

    func testLicenseCommandsParse() throws {  // §18.3 · §18.10
        XCTAssertEqual(try CLIParser.parse(["license", "activate", "ZP-1234"]).get(), .request(.license(.activate(key: "ZP-1234")), json: false))
        XCTAssertEqual(try CLIParser.parse(["license", "status"]).get(), .request(.license(.status), json: false))
        XCTAssertEqual(try CLIParser.parse(["license", "deactivate"]).get(), .request(.license(.deactivate), json: false))
        for bad in [["license"], ["license", "activate"], ["license", "activate", "a", "b"], ["license", "status", "x"],
                    ["license", "renew"]] {
            XCTAssertThrowsError(try CLIParser.parse(bad).get(), "\(bad)")
        }
        XCTAssertTrue(CLIParser.helpText.contains("license <activate <key>|status|deactivate>"))
        let data = try JSONEncoder().encode(ZonepadRequest.license(.activate(key: "k")))
        XCTAssertEqual(try JSONDecoder().decode(ZonepadRequest.self, from: data), .license(.activate(key: "k")))
        // exit 3 = license required (§18.8); responses from older apps (no exit code) keep 0 / 1
        XCTAssertEqual(ZonepadResponse(ok: false, message: "license required", exitCode: 3).processExitCode, 3)
        XCTAssertEqual(ZonepadResponse(ok: false, message: "x").processExitCode, 1)
        XCTAssertEqual(ZonepadResponse(ok: true, message: "x").processExitCode, 0)
        let old = try JSONDecoder().decode(ZonepadResponse.self, from: Data(#"{"ok":true,"message":"m"}"#.utf8))
        XCTAssertNil(old.exitCode)
    }

    func testParsesPinAndListFavorites() throws {
        XCTAssertEqual(try CLIParser.parse(["pin", "on"]).get(), .request(.pin(.on), json: false))
        XCTAssertEqual(try CLIParser.parse(["pin", "status"]).get(), .request(.pin(.status), json: false))
        XCTAssertEqual(try CLIParser.parse(["list", "favorites", "--json"]).get(), .request(.list(.favorites), json: true))
        XCTAssertThrowsError(try CLIParser.parse(["pin", "maybe"]).get())
        XCTAssertThrowsError(try CLIParser.parse(["pin"]).get())
        XCTAssertTrue(CLIParser.helpText.contains("pin <on|off|status|clear>"))
    }

    /// §16.23 ZP-69: `zonepad pin mode swap|overlap|block|status`.
    func testParsesPinMode() throws {
        XCTAssertEqual(try CLIParser.parse(["pin", "mode", "swap"]).get(), .request(.pinMode(.swap), json: false))
        XCTAssertEqual(try CLIParser.parse(["pin", "mode", "overlap"]).get(), .request(.pinMode(.overlap), json: false))
        XCTAssertEqual(try CLIParser.parse(["pin", "mode", "block"]).get(), .request(.pinMode(.block), json: false))
        XCTAssertEqual(try CLIParser.parse(["pin", "mode", "status"]).get(), .request(.pinMode(nil), json: false))
        XCTAssertThrowsError(try CLIParser.parse(["pin", "mode"]).get())
        XCTAssertThrowsError(try CLIParser.parse(["pin", "mode", "stack"]).get())
        XCTAssertThrowsError(try CLIParser.parse(["pin", "mode", "swap", "now"]).get())
        XCTAssertTrue(CLIParser.helpText.contains("pin mode <swap|overlap|block|status>"))
        for r: ZonepadRequest in [.pinMode(.swap), .pinMode(.overlap), .pinMode(.block), .pinMode(nil)] {
            XCTAssertEqual(try JSONDecoder().decode(ZonepadRequest.self, from: JSONEncoder().encode(r)), r)
        }
    }

    func testHelpListsEveryCommand() {
        for w in ["place", "focus", "list", "reload", "doctor", "quit"] { XCTAssertTrue(CLIParser.helpText.contains(w)) }
    }

    func testRequestRoundTripsThroughJSON() throws {
        let all: [ZonepadRequest] = [.place(address: "1.3.12", app: nil), .place(address: "0.q.1", app: "Ghostty"),
            .focusDirection(.north), .focusMonitor(3), .list(.monitors), .list(.presets), .list(.windows), .list(.favorites), .pin(.on), .pin(.off), .pin(.status), .pin(.clear), .reload, .doctor, .quit,
            .debugMissionControlDump(MCDumpOptions()), .debugMissionControlDump(MCDumpOptions(out: "/tmp/x.json", overlay: true, titles: true)),
            .debugWindow]
        for r in all {
            let data = try JSONEncoder().encode(r)
            XCTAssertEqual(try JSONDecoder().decode(ZonepadRequest.self, from: data), r)
        }
        let resp = ZonepadResponse(ok: false, message: "m", json: "{}")
        XCTAssertEqual(try JSONDecoder().decode(ZonepadResponse.self, from: JSONEncoder().encode(resp)), resp)
    }
    // ZP-57 step 0: `zonepad debug mc-dump [--out <path>] [--overlay] [--titles]`
    func testParsesDebugMCDump() throws {
        XCTAssertEqual(try CLIParser.parse(["debug", "mc-dump"]).get(),
                       .request(.debugMissionControlDump(MCDumpOptions(out: nil, overlay: false, titles: false)), json: false))
        XCTAssertEqual(try CLIParser.parse(["debug", "mc-dump", "--overlay", "--out", "a.json", "--titles", "--json"]).get(),
                       .request(.debugMissionControlDump(MCDumpOptions(out: "a.json", overlay: true, titles: true)), json: true))
        for bad in [["debug"], ["debug", "nope"], ["debug", "mc-dump", "--out"], ["debug", "mc-dump", "--bogus"],
                    ["debug", "mc-dump", "extra"], ["debug", "mc-dump", "--out", "--overlay"]] {
            XCTAssertThrowsError(try CLIParser.parse(bad).get(), "\(bad)")
        }
        XCTAssertTrue(CLIParser.helpText.contains("debug mc-dump"))
    }

    // §16.21 step 0: `zonepad debug window`
    func testParsesDebugWindow() throws {
        XCTAssertEqual(try CLIParser.parse(["debug", "window"]).get(), .request(.debugWindow, json: false))
        XCTAssertThrowsError(try CLIParser.parse(["debug", "window", "extra"]).get())
        XCTAssertTrue(CLIParser.helpText.contains("debug window"))
    }

    // §25.4 ZP-93: `zonepad debug qc-windows [--kinds …]` — replies later (the app opens and places its windows)
    func testParsesDebugQCWindows() throws {
        XCTAssertEqual(try CLIParser.parse(["debug", "qc-windows"]).get(), .request(.debugQCWindows(QCKind.allCases), json: false))
        XCTAssertEqual(try CLIParser.parse(["debug", "qc-windows", "--kinds", "cells,free"]).get(),
                       .request(.debugQCWindows([.cells, .free]), json: false))
        for bad in [["debug", "qc-windows", "--kinds"], ["debug", "qc-windows", "--kinds", "nope"], ["debug", "qc-windows", "x"]] {
            XCTAssertThrowsError(try CLIParser.parse(bad).get(), "\(bad)")
        }
        XCTAssertTrue(CLIParser.helpText.contains("debug qc-windows"))
        let data = try JSONEncoder().encode(ZonepadRequest.debugQCWindows([.minSize]))
        XCTAssertEqual(try JSONDecoder().decode(ZonepadRequest.self, from: data), .debugQCWindows([.minSize]))
    }

    // §25.5 ZP-94: `zonepad doctor --conflicts` runs in the CLI itself (read only); plain `doctor` still asks the app
    func testParsesDoctorConflicts() throws {
        XCTAssertEqual(try CLIParser.parse(["doctor", "--conflicts"]).get(), .conflicts(json: false))
        XCTAssertEqual(try CLIParser.parse(["doctor", "--conflicts", "--json"]).get(), .conflicts(json: true))
        XCTAssertEqual(try CLIParser.parse(["doctor"]).get(), .request(.doctor, json: false))
        XCTAssertThrowsError(try CLIParser.parse(["doctor", "--conflict"]).get())
        XCTAssertTrue(CLIParser.helpText.contains("doctor --conflicts"))
    }

    func testDebugOutPathResolvesAgainstCLIDirectory() {
        let o = MCDumpOptions(out: "dump.json")
        XCTAssertEqual(o.resolvingOut(cwd: "/Users/u/work", home: "/Users/u").out, "/Users/u/work/dump.json")
        XCTAssertEqual(MCDumpOptions(out: "~/x/d.json").resolvingOut(cwd: "/w", home: "/Users/u").out, "/Users/u/x/d.json")
        XCTAssertEqual(MCDumpOptions(out: "/abs/d.json").resolvingOut(cwd: "/w", home: "/Users/u").out, "/abs/d.json")
        XCTAssertEqual(MCDumpOptions(out: "../d.json").resolvingOut(cwd: "/w/sub", home: "/h").out, "/w/d.json")
        XCTAssertNil(MCDumpOptions().resolvingOut(cwd: "/w", home: "/h").out)
    }

    func testLaunchServicesArgumentsMeanAppMode() {
        XCTAssertTrue(CLIParser.isAppLaunch([]))
        XCTAssertTrue(CLIParser.isAppLaunch(["-psn_0_123456"]))
        XCTAssertTrue(CLIParser.isAppLaunch(["-NSDocumentRevisionsDebugMode", "YES"]))
        XCTAssertTrue(CLIParser.isAppLaunch(["-psn_0_1", "-NSQuitAlwaysKeepsWindows", "NO"]))
        XCTAssertFalse(CLIParser.isAppLaunch(["-NSDocumentRevisionsDebugMode"]), "an AppKit default needs a value")
        XCTAssertFalse(CLIParser.isAppLaunch(["list", "windows"]))
        XCTAssertFalse(CLIParser.isAppLaunch(["--help"]))
        XCTAssertFalse(CLIParser.isAppLaunch(["-NSFoo", "bar", "place", "1.3.1"]))
    }
}
