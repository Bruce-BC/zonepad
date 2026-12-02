import XCTest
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
        let first = SocketListener(path: path) { _ in ZonepadResponse(ok: true, message: "", json: nil) }
        try first.start()
        // simulate crash: close fd without unlinking by copying nothing; instead leave a plain stale file
        first.stop()
        FileManager.default.createFile(atPath: path, contents: Data())
        let l = SocketListener(path: path) { _ in ZonepadResponse(ok: true, message: "new", json: nil) }
        try l.start(); defer { l.stop() }
        XCTAssertEqual(try SocketTransport.send(.quit, path: path).message, "new")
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
}
