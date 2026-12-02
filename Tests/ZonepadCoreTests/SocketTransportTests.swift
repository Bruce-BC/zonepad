import XCTest
import Darwin
@testable import ZonepadCore

final class SocketTransportTests: XCTestCase {
    private var paths: [String] = []
    private func tmpPath() -> String {
        let p = NSTemporaryDirectory() + "zp-\(UUID().uuidString.prefix(8)).sock"
        paths.append(p); return p
    }
    override func tearDown() { for p in paths { unlink(p) }; paths = [] }

    func testSocketRoundTrip() throws {
        let path = tmpPath()
        let l = SocketListener(path: path) { req in ZonepadResponse(ok: true, message: "\(req)", json: nil) }
        try l.start(); defer { l.stop() }
        XCTAssertEqual(try SocketTransport.send(.reload, path: path).ok, true)
        XCTAssertEqual(try SocketTransport.send(.focusMonitor(2), path: path).message, "\(ZonepadRequest.focusMonitor(2))")
    }

    func testSendToMissingSocketThrowsNotRunning() {
        let p = NSTemporaryDirectory() + "zp-none-\(UUID().uuidString.prefix(8)).sock"
        XCTAssertThrowsError(try SocketTransport.send(.reload, path: p)) { XCTAssertEqual($0 as? SocketError, .notRunning(path: p)) }
    }

    func testStopRemovesSocketFile() throws {
        let path = tmpPath()
        let l = SocketListener(path: path) { _ in ZonepadResponse(ok: true, message: "", json: nil) }
        try l.start()
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))
        l.stop()
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
    }

    func testStaleSocketFileIsReplaced() throws {
        let path = tmpPath()
        var addr = try SocketTransport.makeAddress(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(fd, 0)
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        XCTAssertEqual(rc, 0)
        close(fd) // leaves a socket file nobody listens on
        XCTAssertThrowsError(try SocketTransport.send(.reload, path: path)) { XCTAssertEqual($0 as? SocketError, .notRunning(path: path)) }
        let l = SocketListener(path: path) { _ in ZonepadResponse(ok: true, message: "new", json: nil) }
        try l.start(); defer { l.stop() }
        XCTAssertEqual(try SocketTransport.send(.quit, path: path).message, "new")
    }

    func testClientTimesOutAgainstSlowHandler() throws {
        let path = tmpPath()
        let l = SocketListener(path: path) { _ in Thread.sleep(forTimeInterval: 1.5); return ZonepadResponse(ok: true, message: "", json: nil) }
        try l.start(); defer { l.stop() }
        XCTAssertThrowsError(try SocketTransport.send(.reload, path: path, timeoutSeconds: 0.3)) {
            if case .io = $0 as? SocketError {} else { XCTFail("\($0)") }
        }
    }

    func testMalformedRequestGetsBadRequestResponse() throws {
        let path = tmpPath()
        let l = SocketListener(path: path) { _ in ZonepadResponse(ok: true, message: "handler", json: nil) }
        try l.start(); defer { l.stop() }
        let fd = try SocketTransport.connectFD(path: path, timeoutSeconds: 2)
        defer { close(fd) }
        XCTAssertTrue(SocketTransport.writeAll(fd, Data("{not json\n".utf8)))
        let line = try XCTUnwrap(SocketTransport.readLine(fd))
        let resp = try JSONDecoder().decode(ZonepadResponse.self, from: line)
        XCTAssertEqual(resp, ZonepadResponse(ok: false, message: "bad request", json: nil))
    }

    func testSecondListenerRefusedWhileFirstLive() throws {
        let path = tmpPath()
        let a = SocketListener(path: path) { _ in ZonepadResponse(ok: true, message: "", json: nil) }
        try a.start(); defer { a.stop() }
        let b = SocketListener(path: path) { _ in ZonepadResponse(ok: true, message: "", json: nil) }
        XCTAssertThrowsError(try b.start()) { XCTAssertEqual($0 as? SocketError, .io("already running")) }
        XCTAssertEqual(try SocketTransport.send(.reload, path: path).ok, true)
    }

    func testTooLongPathThrowsIO() {
        let p = "/tmp/" + String(repeating: "a", count: 120)
        let l = SocketListener(path: p) { _ in ZonepadResponse(ok: true, message: "", json: nil) }
        XCTAssertThrowsError(try l.start()) { if case .io = $0 as? SocketError {} else { XCTFail() } }
    }

    func testDefaultPathHonorsEnvironment() {
        XCTAssertEqual(SocketTransport.defaultPath(environment: ["ZONEPAD_SOCKET": "/x/y.sock"]), "/x/y.sock")
        XCTAssertTrue(SocketTransport.defaultPath(environment: [:]).hasSuffix("zonepad.sock"))
    }

    /// Client and app agree on the path whatever `$TMPDIR` each was started with (shell, launchd, sandbox).
    func testDefaultPathUsesPerUserTempDirNotTMPDIR() throws {
        let getconf = Process()
        getconf.executableURL = URL(fileURLWithPath: "/usr/bin/getconf")
        getconf.arguments = ["DARWIN_USER_TEMP_DIR"]
        let pipe = Pipe()
        getconf.standardOutput = pipe
        try getconf.run(); getconf.waitUntilExit()
        var dir = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertFalse(dir.isEmpty)
        if !dir.hasSuffix("/") { dir += "/" }
        XCTAssertEqual(SocketTransport.userTempDirectory(), dir)
        XCTAssertEqual(SocketTransport.defaultPath(environment: ["TMPDIR": "/elsewhere/"]), dir + "zonepad.sock")
        XCTAssertEqual(SocketTransport.defaultPath(environment: ["ZONEPAD_SOCKET": ""]), dir + "zonepad.sock",
                       "an empty override is ignored")
    }
}
