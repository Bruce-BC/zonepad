import XCTest
import ZonepadCore
@testable import ZonepadKit

final class ConfigurationStoreTests: XCTestCase {
    var dir: URL!

    override func setUp() {
        dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("zp-store-\(UUID().uuidString.prefix(8))")
        try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func testStoreKeepsPreviousOnError() throws {
        let url = dir.appendingPathComponent("config.toml")
        var notes: [Result<ZonepadConfiguration, ConfigError>] = []
        let store = ConfigurationStore(url: url, onChange: { result, _ in notes.append(result) })
        try "gap = 3\n".write(to: url, atomically: true, encoding: .utf8)
        guard case .success(let first) = store.reload() else { return XCTFail("valid file must load") }
        XCTAssertEqual(first.gap, 3)
        XCTAssertEqual(store.current.gap, 3)
        try "prefix = = 1\n".write(to: url, atomically: true, encoding: .utf8)
        guard case .failure(let error) = store.reload() else { return XCTFail("broken file must fail") }
        XCTAssertEqual(error.line, 1)
        XCTAssertEqual(store.current.gap, 3, "previous configuration kept")
        XCTAssertEqual(store.lastError?.line, 1)
        XCTAssertEqual(notes.count, 2)
        if case .failure = notes[1] {} else { XCTFail("change callback reports the error") }
    }

    func testStoreMissingFileUsesDefaults() {
        let store = ConfigurationStore(url: dir.appendingPathComponent("absent.toml"), onChange: { _, _ in })
        guard case .success(let c) = store.reload() else { return XCTFail("missing file is not an error") }
        XCTAssertEqual(c, .defaults)
        XCTAssertEqual(store.current, .defaults)
        XCTAssertNil(store.lastError)
    }

    func testStoreWatchingPicksUpSave() throws {
        let url = dir.appendingPathComponent("config.toml")
        try "gap = 2\n".write(to: url, atomically: true, encoding: .utf8)
        let saved = expectation(description: "reloaded after save")
        var store: ConfigurationStore!
        store = ConfigurationStore(url: url, pollInterval: 0.05, onChange: { result, _ in
            if case .success(let c) = result, c.gap == 5 { saved.fulfill() }
        })
        _ = store.reload()
        store.startWatching()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            try? "gap = 5\n".write(to: url, atomically: true, encoding: .utf8)
        }
        wait(for: [saved], timeout: 3)
        store.stopWatching()
        XCTAssertEqual(store.current.gap, 5)
    }

    func testMenuStatusShowsConfigErrorLineAndPriority() {
        let e = ConfigError(line: 4, message: "bad")
        XCTAssertEqual(AppStatus(trusted: true, secureInput: false, configError: e).lines, ["config error (line 4)"])
        XCTAssertEqual(AppStatus(trusted: true, secureInput: false, configError: e).kind, .configError)
        XCTAssertEqual(AppStatus(trusted: true, secureInput: true, configError: e).kind, .secureInput)
        XCTAssertEqual(AppStatus(trusted: false, secureInput: true, configError: e).kind, .noPermission)
        XCTAssertEqual(AppStatus(trusted: true, secureInput: false, configError: nil).kind, .normal)
        XCTAssertEqual(AppStatus.configErrorText(ConfigError(message: "x")), "config error")
    }
}
