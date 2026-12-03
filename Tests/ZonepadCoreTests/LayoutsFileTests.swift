import XCTest
@testable import ZonepadCore

/// spec §16.17 / §16.18: `layouts.toml` (custom splits + the editor's monitor order), app-managed; `config.toml`
/// wins on the same key. Temp directories only.
final class LayoutsFileTests: XCTestCase {
    var dir: URL!
    var layouts: URL { dir.appendingPathComponent("layouts.toml") }
    var config: URL { dir.appendingPathComponent("config.toml") }

    override func setUp() {
        dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("zp-layouts-\(UUID().uuidString.prefix(8))")
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func grid(_ rows: [String], cols: [Double]? = nil, name: String = "custom-z") -> PresetGrid {
        try! PresetGrid(name: name, rows: rows, columnWeights: cols)
    }

    /// §16.24 (Task 3j review M1): the favourites warnings are judged on the merged presets — a `layouts.toml`
    /// preset 3 of `12/34` keeps the digits' old meaning, so `1.3.4` is no old address there.
    func testFavouriteWarningsAfterTheLayoutsMerge() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try "[favorites]\nlist = [\"1.3.4\", \"1.3.34\"]\n".write(to: config, atomically: true, encoding: .utf8)
        XCTAssertEqual(try ConfigurationLoader.load(url: config, layoutsURL: layouts).warnings, [QuarterKeys.favouritesWarning],
                       "no layouts.toml: the default 12/qw grid")
        var c = LayoutsFile.Contents()
        c.presets[.three] = grid(["12", "34"], name: "quarters")
        try LayoutsFile.save(c, url: layouts)
        let (merged, warnings) = try ConfigurationLoader.load(url: config, layoutsURL: layouts)
        XCTAssertEqual(warnings, [], "layouts.toml sets preset 3 to 12/34: digits are its zones")
        XCTAssertEqual(merged.presets[.three]?.zones, [1, 2, 3, 4])
        c.presets[.three] = grid(["1 2 3"], name: "thirds")
        try LayoutsFile.save(c, url: layouts)
        XCTAssertEqual(try ConfigurationLoader.load(url: config, layoutsURL: layouts).warnings, [], "not the default grid either")
        // the 6-way warning too: layouts.toml's own q grid is no default 123/qwe
        try "[favorites]\nlist = [\"2.q.12\"]\n".write(to: config, atomically: true, encoding: .utf8)
        XCTAssertEqual(try ConfigurationLoader.load(url: config, layoutsURL: layouts).warnings,
                       ["favorites: q zones follow 123/qwe since v1.1"])
        c.presets[.q] = grid(["1 2 5", "3 4 6"], name: "old six")
        try LayoutsFile.save(c, url: layouts)
        XCTAssertEqual(try ConfigurationLoader.load(url: config, layoutsURL: layouts).warnings, [])
    }

    func testMissingFileIsEmpty() throws {
        let c = try LayoutsFile.load(url: layouts)
        XCTAssertEqual(c.presets, [:])
        XCTAssertNil(c.order)
    }

    func testSaveThenLoadRoundTrips() throws {  // layouts.toml 읽기
        var c = LayoutsFile.Contents()
        c.presets[.z] = grid(["1 1 2", "3 3 2"], cols: [1, 1, 1.5])
        c.presets[.w] = grid(["123", "qwe"], name: "my \"six\"")
        c.order = .uuids(["UUID-B", "UUID-A"])
        try LayoutsFile.save(c, url: layouts)  // the folder is created
        let back = try LayoutsFile.load(url: layouts)
        XCTAssertEqual(back, c)
        XCTAssertTrue(back.presets[.w]!.hasSameLayout(as: grid(["123", "qwe"])))
        XCTAssertEqual(back.presets[.w]!.name, "my \"six\"")
    }

    func testSaveIsAtomic() throws {
        try LayoutsFile.save(LayoutsFile.Contents(order: .uuids(["A"])), url: layouts)
        let before = try FileManager.default.attributesOfItem(atPath: layouts.path)[.systemFileNumber] as? Int
        try LayoutsFile.update(url: layouts) { $0.presets[.x] = self.grid(["1 2"]) }
        let after = try FileManager.default.attributesOfItem(atPath: layouts.path)[.systemFileNumber] as? Int
        XCTAssertNotEqual(before, after, "written to a new file and renamed over the old one, never in place")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), ["layouts.toml"], "no temp file left")
        let back = try LayoutsFile.load(url: layouts)
        XCTAssertEqual(back.order, .uuids(["A"]), "update keeps what it did not touch")
        XCTAssertEqual(back.presets[.x]?.zones, [1, 2])
    }

    func testBrokenFileIsAnError() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try "[presets.z]\ngrid = [\"1 1\", \"1\"]\n".write(to: layouts, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try LayoutsFile.load(url: layouts))
    }

    // MARK: - merge under config.toml

    func testLayoutsFillCustomSlotsAndOverrideDefaults() throws {
        try LayoutsFile.save(LayoutsFile.Contents(presets: [.z: grid(["1 2 2"]), .w: grid(["1 2"], name: "w2")]), url: layouts)
        let (c, warnings) = try ConfigurationLoader.load(url: config, layoutsURL: layouts)  // no config.toml
        XCTAssertEqual(c.presets[.z]?.zones, [1, 2])
        XCTAssertEqual(c.presets[.w]?.name, "w2", "the editor may overwrite one of the nine")
        XCTAssertNil(c.presets[.x])
        XCTAssertEqual(warnings, [])
    }

    func testConfigTomlWinsOnTheSameKey() throws {  // config.toml 우선
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try "[presets.z]\ngrid = [\"1\", \"2\"]\n".write(to: config, atomically: true, encoding: .utf8)
        try LayoutsFile.save(LayoutsFile.Contents(presets: [.z: grid(["1 2"]), .x: grid(["1 1 2"])]), url: layouts)
        let (c, warnings) = try ConfigurationLoader.load(url: config, layoutsURL: layouts)
        XCTAssertEqual(c.presets[.z]?.rows, 2, "config.toml's z")
        XCTAssertEqual(c.presets[.x]?.columns, 3, "layouts.toml's x")
        XCTAssertEqual(c.presetsInConfigFile, [.z])
        XCTAssertEqual(warnings.count, 1)
        XCTAssertTrue(warnings[0].contains("presets.z"), warnings[0])
    }

    // review round 1 ruling (§16.18): config.toml wins; unset or "custom" = the layouts.toml order, else left to right
    func testUnsetOrCustomOrderUsesTheLayoutsList() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try LayoutsFile.save(LayoutsFile.Contents(order: .uuids(["B", "A"])), url: layouts)
        for text in ["", "[monitors]\norder = \"custom\"\n"] {
            try text.write(to: config, atomically: true, encoding: .utf8)
            let (c, warnings) = try ConfigurationLoader.load(url: config, layoutsURL: layouts)
            XCTAssertEqual(c.monitorOrder, .uuids(["B", "A"]), text)
            XCTAssertFalse(c.monitorOrderInConfigFile, text)
            XCTAssertEqual(c.monitorBaseOrder, .leftToRight, text)
            XCTAssertEqual(warnings, [], text)
        }
    }

    func testUnsetOrderWithoutLayoutsIsLeftToRight() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for text in ["", "[monitors]\norder = \"custom\"\n"] {
            try text.write(to: config, atomically: true, encoding: .utf8)
            let (c, warnings) = try ConfigurationLoader.load(url: config, layoutsURL: layouts)
            XCTAssertEqual(c.monitorOrder, .leftToRight, text)
            XCTAssertFalse(c.monitorOrderInConfigFile, text)
            XCTAssertEqual(warnings, [], text)
        }
    }

    func testExplicitOrderInConfigWinsOverTheLayoutsList() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try LayoutsFile.save(LayoutsFile.Contents(order: .uuids(["B", "A"])), url: layouts)
        let cases: [(String, MonitorOrder)] = [("\"top-to-bottom\"", .topToBottom), ("\"left-to-right\"", .leftToRight),
                                               ("[\"A\"]", .uuids(["A"]))]
        for (value, expected) in cases {
            try "[monitors]\norder = \(value)\n".write(to: config, atomically: true, encoding: .utf8)
            let (c, warnings) = try ConfigurationLoader.load(url: config, layoutsURL: layouts)
            XCTAssertEqual(c.monitorOrder, expected, value)
            XCTAssertTrue(c.monitorOrderInConfigFile, value)
            XCTAssertEqual(warnings.count, 1, value)
            XCTAssertTrue(warnings.first?.contains("layouts.toml monitor order is not used") == true, value)
        }
    }

    func testBrokenLayoutsFileIsAWarningNotAConfigError() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try "this is not toml [[[".write(to: layouts, atomically: true, encoding: .utf8)
        let (c, warnings) = try ConfigurationLoader.load(url: config, layoutsURL: layouts)
        XCTAssertEqual(c, .defaults)
        XCTAssertEqual(warnings.count, 1)
        XCTAssertTrue(warnings[0].hasPrefix("layouts.toml"), warnings[0])
    }

    func testLoadReadsTheSiblingLayoutsFile() throws {
        try LayoutsFile.save(LayoutsFile.Contents(presets: [.c: grid(["1 2 3"])]), url: layouts)
        XCTAssertEqual(ConfigurationLoader.layoutsURL(besides: config), layouts)
        XCTAssertEqual(try ConfigurationLoader.load(url: config).0.presets[.c]?.zones, [1, 2, 3])
    }
}
