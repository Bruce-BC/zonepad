import XCTest
import ZonepadCore
@testable import ZonepadKit

/// spec §25.5 step 4: 「prefix 눌러 보기」 — the tap catches the next key once armed (synthetic events here; pressing it
/// on the device is the user's check).
final class PrefixProbeTests: XCTestCase {
    override func tearDown() { L10n.language = .en }

    private func down(_ chord: String, repeat r: Bool = false) -> InputEvent {
        let c = try! KeyChord.parse(chord)
        return .keyDown(KeyStroke(key: c.key, modifiers: c.modifiers, isRepeat: r), at: 0)
    }

    private func probe() -> (PrefixProbe, ManualScheduler) {
        let p = PrefixProbe(), s = ManualScheduler()
        p.deliver = { $0() }
        p.after = { s.schedule($0, $1) }
        return (p, s)
    }

    func testUnarmedLetsEverythingThrough() {
        let (p, _) = probe()
        XCTAssertFalse(p.isArmed)
        XCTAssertFalse(p.intercept(down("alt+tab")))
        XCTAssertFalse(p.intercept(.keyUp(.tab, at: 0)))
    }

    func testCatchesTheNextKeyOnceAndSwallowsItsKeyUp() {
        let (p, s) = probe()
        var results: [PrefixProbe.Result] = []
        p.arm { results.append($0) }
        XCTAssertTrue(p.isArmed)
        XCTAssertFalse(p.intercept(.modifiers(.option, at: 0)), "modifier changes always pass")
        XCTAssertTrue(p.intercept(down("alt+tab")))
        XCTAssertEqual(results, [.received(try! KeyChord.parse("alt+tab"))])
        XCTAssertFalse(p.isArmed)
        XCTAssertTrue(p.intercept(down("alt+tab", repeat: true)), "its auto-repeat is swallowed too")
        XCTAssertTrue(p.intercept(.keyUp(.tab, at: 0)))
        XCTAssertFalse(p.intercept(.keyUp(.tab, at: 0)), "only that one key-up")
        XCTAssertFalse(p.intercept(down("alt+tab")), "the next press is zonepad's again")
        s.runAll()  // the timeout of a finished probe does nothing
        XCTAssertEqual(results.count, 1)
    }

    func testNothingWithinTheTimeout() {
        let (p, s) = probe()
        var results: [PrefixProbe.Result] = []
        p.arm { results.append($0) }
        XCTAssertEqual(s.pending.first?.delay, PrefixProbe.timeout)
        s.runAll()
        XCTAssertEqual(results, [.nothing])
        XCTAssertFalse(p.isArmed)
        XCTAssertFalse(p.intercept(down("alt+tab")))
    }

    func testRearmingDropsTheEarlierProbe() {
        let (p, s) = probe()
        var first: [PrefixProbe.Result] = [], second: [PrefixProbe.Result] = []
        p.arm { first.append($0) }
        p.arm { second.append($0) }
        _ = p.intercept(down("ctrl+a"))
        s.runAll()
        XCTAssertEqual(first, [])
        XCTAssertEqual(second, [.received(try! KeyChord.parse("ctrl+a"))])
        p.arm { first.append($0) }
        p.cancel()
        s.runAll()
        XCTAssertEqual(first, [], "a cancelled probe reports nothing")
    }

    // MARK: - the settings window's two buttons (Advanced)

    private func model(_ env: SettingsEnvironment) -> SettingsModel {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zp-probe-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return SettingsModel(configURL: dir.appendingPathComponent("config.toml"), environment: env)
    }

    func testAdvancedTabHasBothButtonsByKeyboard() {
        let stops = model(SettingsEnvironment()).stops(.advanced)
        XCTAssertEqual(Array(stops.suffix(2)), [.button(.checkConflicts), .button(.testPrefix)])
    }

    func testPrefixButtonShowsEachVerdict() {
        L10n.language = .en
        var env = SettingsEnvironment()
        var pending: ((PrefixProbe.Result) -> Void)?
        var ready = true
        env.testPrefix = { pending = $0; return ready }
        let m = model(env)
        m.press(.testPrefix)
        XCTAssertEqual(m.buttonNotes[.testPrefix], ["Press alt+tab now (5 s)…"])
        pending?(.received(try! KeyChord.parse("alt+tab")))
        XCTAssertEqual(m.buttonNotes[.testPrefix], ["Received alt+tab — the prefix reaches zonepad."])
        m.press(.testPrefix); pending?(.received(try! KeyChord.parse("cmd+tab")))
        // review M6: what was received, and what it may mean — never a cause stated as fact
        XCTAssertEqual(m.buttonNotes[.testPrefix], ["Received cmd+tab, not alt+tab. If you pressed alt+tab, a key remapper may be "
                                                    + "changing it (K2); if not, try again."])
        m.press(.testPrefix); pending?(.nothing)
        XCTAssertEqual(m.buttonNotes[.testPrefix], ["Nothing reached zonepad in 5 s. If you pressed alt+tab, another app may be "
                                                    + "taking it first (K1 · K4); if not, try again."])
        // no Accessibility permission or the tap stopped: no verdict at all
        ready = false
        m.press(.testPrefix)
        XCTAssertEqual(m.buttonNotes[.testPrefix], ["The key test needs Accessibility permission and zonepad's key tap running — "
                                                    + "see zonepad doctor."])
    }

    func testButtonsWithoutTheAppSayItIsUnavailable() {
        L10n.language = .en
        let m = model(SettingsEnvironment())
        m.press(.testPrefix)
        XCTAssertEqual(m.buttonNotes[.testPrefix], ["The key test needs the running app."])
        m.press(.checkConflicts)
        XCTAssertEqual(m.buttonNotes[.checkConflicts], ["The conflict check needs the running app."])
    }

    func testConflictButtonListsTheFindings() {
        L10n.language = .en
        var env = SettingsEnvironment()
        var answer: (([ConflictFinding]) -> Void)?
        env.checkConflicts = { answer = $0 }  // off main in the app: the window says so meanwhile (review M8)
        let m = model(env)
        m.press(.checkConflicts)
        XCTAssertEqual(m.buttonNotes[.checkConflicts], ["Checking…"])
        answer?([ConflictFinding(source: "Rectangle", kind: .k3, risk: .medium, advice: .oneWindowTool)])
        XCTAssertEqual(m.buttonNotes[.checkConflicts]?.count, 2)
        XCTAssertEqual(m.buttonNotes[.checkConflicts]?.first, "1 found — high 0 · medium 1 · info 0")
    }
}
