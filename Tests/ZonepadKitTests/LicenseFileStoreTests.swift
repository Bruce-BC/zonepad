import XCTest
@testable import ZonepadKit

/// §18.11 ZP-65: license and trial records live in a 0600 file, never in the Keychain.
final class LicenseFileStoreTests: XCTestCase {
    var dir: URL!

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("zonepad-store-\(UUID().uuidString)")
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func makeStore() -> LicenseFileStore { LicenseFileStore(directory: dir) }

    func testRoundTripAndAbsent() throws {
        let store = makeStore()
        XCTAssertNil(try store.read("license"))
        try store.write(Data("a".utf8), account: "license")
        try store.write(Data("b".utf8), account: "trial")
        XCTAssertEqual(try makeStore().read("license"), Data("a".utf8))  // a fresh instance reads the same file
        XCTAssertEqual(try store.read("trial"), Data("b".utf8))
        try store.write(Data("c".utf8), account: "license")
        XCTAssertEqual(try store.read("license"), Data("c".utf8))
        try store.remove("license")
        XCTAssertNil(try store.read("license"))
        XCTAssertEqual(try store.read("trial"), Data("b".utf8))
    }

    func testFileIsOwnerOnly() throws {
        let store = makeStore()
        try store.write(Data("a".utf8), account: "license")
        let attrs = try FileManager.default.attributesOfItem(atPath: store.fileURL.path)
        XCTAssertEqual((attrs[FileAttributeKey.posixPermissions] as? NSNumber)?.intValue, 0o600)
        XCTAssertEqual(store.fileURL.lastPathComponent, "license.json")
    }

    func testCorruptFileIsReadFailedNotAbsent() throws {
        let store = makeStore()
        try store.write(Data("a".utf8), account: "license")
        try Data("{not json".utf8).write(to: store.fileURL)
        XCTAssertThrowsError(try store.read("license"))
        switch store.fetch(LicenseRecordProbe.self, account: "license") {
        case .failed: break
        default: XCTFail("a corrupt file must be .failed, never .absent")
        }
        // a write must not replace a file it cannot read
        XCTAssertThrowsError(try store.write(Data("x".utf8), account: "trial"))
        XCTAssertEqual(try Data(contentsOf: store.fileURL), Data("{not json".utf8))
    }

    func testInterruptedWriteKeepsPreviousFile() throws {
        let store = makeStore()
        try store.write(Data("old".utf8), account: "license")
        let before = try Data(contentsOf: store.fileURL)
        struct Boom: Error {}
        store.beforeRename = { throw Boom() }
        XCTAssertThrowsError(try store.write(Data("new".utf8), account: "license"))
        store.beforeRename = nil
        XCTAssertEqual(try Data(contentsOf: store.fileURL), before)
        XCTAssertEqual(try store.read("license"), Data("old".utf8))
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertEqual(leftovers, ["license.json"], "the temp file is removed")
    }

    func testTwoInstancesWritingConcurrentlyKeepBothRecords() throws {
        let a = makeStore(), b = makeStore()
        let rounds = 60
        DispatchQueue.concurrentPerform(iterations: 2) { i in
            let store = i == 0 ? a : b
            for n in 0..<rounds { try? store.write(Data("\(n)".utf8), account: i == 0 ? "trial" : "device") }
        }
        XCTAssertEqual(try a.read("trial"), Data("\(rounds - 1)".utf8))
        XCTAssertEqual(try a.read("device"), Data("\(rounds - 1)".utf8))
    }

    func testNoKeychainCallInSources() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources")
        let walker = try XCTUnwrap(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        var scanned = 0
        for case let url as URL in walker where url.pathExtension == "swift" {
            scanned += 1
            let text = try String(contentsOf: url, encoding: .utf8)
            XCTAssertFalse(text.contains("SecItem"), "\(url.lastPathComponent) calls the Keychain")
        }
        XCTAssertGreaterThan(scanned, 10)
    }
}

private struct LicenseRecordProbe: Codable {}
