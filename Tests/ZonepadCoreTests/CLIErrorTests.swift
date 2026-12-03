import Foundation
import XCTest
@testable import ZonepadCore

/// Spec §21.1 ZP-70: codes on CLI failures and on responses; exit codes 0 / 1 / 2 / 64 unchanged.
final class CLIErrorTests: XCTestCase {
    func testResponseWithoutCodeStillDecodes() throws {
        let old = try JSONDecoder().decode(ZonepadResponse.self, from: Data(#"{"ok":false,"message":"m"}"#.utf8))
        XCTAssertNil(old.code)
        XCTAssertNil(old.stderrLine)
        XCTAssertEqual(old.processExitCode, 1)
        let coded = ZonepadResponse(ok: false, message: "Accessibility permission is not granted", code: .ze101)
        let back = try JSONDecoder().decode(ZonepadResponse.self, from: JSONEncoder().encode(coded))
        XCTAssertEqual(back.code, "ZE101")
        XCTAssertEqual(back.stderrLine, "zonepad: ZE101 Accessibility permission is not granted")
        XCTAssertTrue(back.jsonOutput.contains(#""code":"ZE101""#), back.jsonOutput)
        // a newer app's code this CLI does not know still decodes
        let newer = try JSONDecoder().decode(ZonepadResponse.self, from: Data(#"{"ok":false,"message":"m","code":"ZE399"}"#.utf8))
        XCTAssertEqual(newer.code, "ZE399")
        XCTAssertEqual(ZonepadResponse(ok: true, message: "x", json: "[]").jsonOutput, "[]")
    }

    /// Fix round 2: every failure goes to stderr (with or without a code); success to stdout; `--json` keeps JSON on
    /// stdout. Exit codes unchanged.
    func testFailuresGoToStderrWithOrWithoutCode() {
        let coded = ZonepadResponse(ok: false, message: "no focused window", code: .ze103).cliOutput(json: false)
        XCTAssertNil(coded.stdout)
        XCTAssertEqual(coded.stderr, "zonepad: ZE103 no focused window")
        let plain = ZonepadResponse(ok: false, message: "target monitor 2 is showing a full-screen app").cliOutput(json: false)
        XCTAssertNil(plain.stdout)
        XCTAssertEqual(plain.stderr, "zonepad: target monitor 2 is showing a full-screen app")
        let ok = ZonepadResponse(ok: true, message: "placed 2.3.12").cliOutput(json: false)
        XCTAssertEqual(ok.stdout, "placed 2.3.12")
        XCTAssertNil(ok.stderr)
        let jsonFail = ZonepadResponse(ok: false, message: "m", code: .ze101).cliOutput(json: true)
        XCTAssertTrue(jsonFail.stdout?.contains(#""code":"ZE101""#) == true, jsonFail.stdout ?? "")
        XCTAssertEqual(jsonFail.stderr, "zonepad: ZE101 m")
        XCTAssertEqual(ZonepadResponse(ok: true, message: "x", json: "[]").cliOutput(json: true).stdout, "[]")
        XCTAssertEqual(ZonepadResponse(ok: false, message: "m", exitCode: 3, code: .ze604).processExitCode, 3)
    }

    func testSocketFailuresMapToCodesAndKeepExitCodes() {
        XCTAssertEqual(CLIFailure.socket(.notRunning(path: "/s")).stderrLine, "zonepad: ZE701 app is not running (socket /s)")
        XCTAssertEqual(CLIFailure.socket(.notRunning(path: "/s")).exitCode, 2)
        XCTAssertEqual(CLIFailure.socket(.io("no response (timeout or closed)")).code, .ze705)
        XCTAssertEqual(CLIFailure.socket(.io("write: broken pipe")).code, .ze703)
        XCTAssertEqual(CLIFailure.socket(.badResponse).code, .ze704)
        for e: SocketError in [.io("x"), .badResponse, .io("no response (timeout or closed)")] {
            XCTAssertEqual(CLIFailure.socket(e).exitCode, 1)
        }
        XCTAssertEqual(CLIFailure.usage("unknown command 'x'").exitCode, 64)
        XCTAssertEqual(CLIFailure.usage("unknown command 'x'").stderrLine, "zonepad: ZE702 unknown command 'x'")
    }

    func testReportCommandParses() throws {
        XCTAssertEqual(try CLIParser.parse(["report"]).get(), .request(.report(since: 86_400, out: nil), json: false))
        XCTAssertEqual(try CLIParser.parse(["report", "--since", "7d", "--out", "~/Desktop"]).get(),
                       .request(.report(since: 7 * 86_400, out: "~/Desktop"), json: false))
        XCTAssertEqual(try CLIParser.parse(["report", "--since", "90m"]).get(), .request(.report(since: 5_400, out: nil), json: false))
        for bad in [["report", "--since"], ["report", "--since", "0h"], ["report", "--since", "1w"], ["report", "--out"],
                    ["report", "now"]] {
            XCTAssertThrowsError(try CLIParser.parse(bad).get(), "\(bad)")
        }
        XCTAssertTrue(CLIParser.helpText.contains("report [--out <dir>] [--since <24h|7d>]"))
        let r = ZonepadRequest.report(since: 3_600, out: "/tmp/r")
        XCTAssertEqual(try JSONDecoder().decode(ZonepadRequest.self, from: JSONEncoder().encode(r)), r)
        XCTAssertEqual(resolvePath("out", cwd: "/a/b", home: "/h"), "/a/b/out")
        XCTAssertEqual(resolvePath("~/r", cwd: "/a", home: "/h"), "/h/r")
    }

    /// The built `zonepad` binary itself: app not running → stderr `zonepad: ZE701 …`, exit 2; usage → ZE702, 64.
    func testCLIStderrCarriesCode() throws {
        let products = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
        let exe = products.appendingPathComponent("zonepad")
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: exe.path), "zonepad binary not built at \(exe.path)")
        func run(_ args: [String]) throws -> (status: Int32, stderr: String) {
            let p = Process()
            p.executableURL = exe
            p.arguments = args
            var env = ProcessInfo.processInfo.environment
            env["ZONEPAD_SOCKET"] = FileManager.default.temporaryDirectory
                .appendingPathComponent("zp-none-\(UUID().uuidString.prefix(8)).sock").path
            p.environment = env
            let errPipe = Pipe()
            p.standardError = errPipe
            p.standardOutput = Pipe()
            try p.run()
            let data = errPipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return (p.terminationStatus, String(decoding: data, as: UTF8.self))
        }
        let notRunning = try run(["reload"])
        XCTAssertEqual(notRunning.status, 2)
        XCTAssertTrue(notRunning.stderr.hasPrefix("zonepad: ZE701 app is not running"), notRunning.stderr)
        let usage = try run(["nope"])
        XCTAssertEqual(usage.status, 64)
        XCTAssertTrue(usage.stderr.hasPrefix("zonepad: ZE702 unknown command 'nope'"), usage.stderr)
    }
}
