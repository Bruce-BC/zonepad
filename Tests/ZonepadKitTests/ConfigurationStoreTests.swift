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

    /// Watches with a vnode source (no polling) and returns the store; `seen` fires on the first matching load.
    private func watch(_ url: URL, until match: @escaping (ZonepadConfiguration) -> Bool,
                       _ seen: XCTestExpectation) -> ConfigurationStore {
        var fired = false
        let store = ConfigurationStore(url: url, onChange: { result, _ in
            if case .success(let c) = result, match(c), !fired { fired = true; seen.fulfill() }
        })
        _ = store.reload()
        store.startWatching()
        return store
    }

    func testStoreWatchingPicksUpSave() throws {
        let url = dir.appendingPathComponent("config.toml")
        try "gap = 2\n".write(to: url, atomically: true, encoding: .utf8)
        let saved = expectation(description: "reloaded after an atomic save (rename over the file)")
        let store = watch(url, until: { $0.gap == 5 }, saved)
        XCTAssertEqual(store.watchedPath, url.path)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            try? "gap = 5\n".write(to: url, atomically: true, encoding: .utf8)
        }
        wait(for: [saved], timeout: 3)
        XCTAssertEqual(store.current.gap, 5)
        XCTAssertEqual(store.watchedPath, url.path, "re-armed on the new file")
        // a second save on the re-armed watch, in place this time
        let again = expectation(description: "reloaded after an in-place write")
        var fired = false
        let store2 = ConfigurationStore(url: url, onChange: { result, _ in
            if case .success(let c) = result, c.gap == 6, !fired { fired = true; again.fulfill() }
        })
        _ = store2.reload(); store2.startWatching()
        let h = try FileHandle(forWritingTo: url)
        try h.truncate(atOffset: 0); try h.write(contentsOf: Data("gap = 6\n".utf8)); try h.close()
        wait(for: [again], timeout: 3)
        store.stopWatching(); store2.stopWatching()
        XCTAssertNil(store.watchedPath)
    }

    func testStoreWatchesNearestExistingParentUntilTheFileAppears() throws {
        let url = dir.appendingPathComponent("a/b/config.toml")  // neither a nor b exists yet
        let created = expectation(description: "file created under new directories is loaded")
        let store = watch(url, until: { $0.gap == 9 }, created)
        XCTAssertEqual(store.watchedPath, dir.path, "nearest existing ancestor")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                try? "gap = 9\n".write(to: url, atomically: true, encoding: .utf8)
            }
        }
        wait(for: [created], timeout: 3)
        XCTAssertEqual(store.current.gap, 9)
        XCTAssertEqual(store.watchedPath, url.path)
        store.stopWatching()
    }

    func testStoreDeletionFallsBackToDefaultsAndWatchesParent() throws {
        let url = dir.appendingPathComponent("config.toml")
        try "gap = 4\n".write(to: url, atomically: true, encoding: .utf8)
        let removed = expectation(description: "deleting the file restores defaults")
        let store = watch(url, until: { $0 == .defaults }, removed)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { try? FileManager.default.removeItem(at: url) }
        wait(for: [removed], timeout: 3)
        XCTAssertEqual(store.watchedPath, dir.path)
        store.stopWatching()
    }

    func testFailedReloadReportsNoWarnings() throws {
        let url = dir.appendingPathComponent("config.toml")
        var calls: [(ok: Bool, warnings: [String])] = []
        let store = ConfigurationStore(url: url, onChange: { result, w in
            if case .success = result { calls.append((true, w)) } else { calls.append((false, w)) }
        })
        try "[presets.z]\ngrid = [\"1\"]\n".write(to: url, atomically: true, encoding: .utf8)
        store.reload()
        XCTAssertEqual(calls.last?.warnings.count, 1, "unknown preset key is a warning")
        try "prefix = = 1\n".write(to: url, atomically: true, encoding: .utf8)
        store.reload()
        XCTAssertEqual(calls.last?.ok, false)
        XCTAssertEqual(calls.last?.warnings, [], "a failed load has no warnings of its own")
    }

    func testChangeFilterPassesOnlyChanges() {
        var f = ChangeFilter<AppStatus>()
        let a = AppStatus(trusted: true, secureInput: false, configError: nil)
        XCTAssertTrue(f.changed(a), "first value always passes")
        XCTAssertFalse(f.changed(a))
        XCTAssertTrue(f.changed(AppStatus(trusted: true, secureInput: true, configError: nil)))
        XCTAssertTrue(f.changed(a))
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
