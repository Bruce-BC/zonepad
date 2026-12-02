import XCTest
@testable import ZonepadCore

/// spec §16.17 / §16.18 CLI 문법: `zonepad preset edit <key>`, `zonepad monitors order <n…> | reset`.
extension ProtocolTests {
    func testParsesEditorCommands() throws {
        XCTAssertEqual(try CLIParser.parse(["preset", "edit", "z"]).get(), .request(.editPreset(.z), json: false))
        XCTAssertEqual(try CLIParser.parse(["preset", "edit", "1"]).get(), .request(.editPreset(.one), json: false))
        XCTAssertEqual(try CLIParser.parse(["monitors", "order", "3", "1", "2"]).get(), .request(.monitorOrder([3, 1, 2]), json: false))
        XCTAssertEqual(try CLIParser.parse(["monitors", "order", "2"]).get(), .request(.monitorOrder([2]), json: false))
        XCTAssertEqual(try CLIParser.parse(["monitors", "order", "reset"]).get(), .request(.monitorOrderReset, json: false))
        for bad in [["preset"], ["preset", "edit"], ["preset", "edit", "v"], ["preset", "edit", "z", "x"], ["preset", "show", "z"],
                    ["monitors"], ["monitors", "order"], ["monitors", "order", "0"], ["monitors", "order", "1", "1"],
                    ["monitors", "order", "x"], ["monitors", "order", "reset", "1"], ["monitors", "list"]] {
            XCTAssertThrowsError(try CLIParser.parse(bad).get(), "\(bad)")
        }
        XCTAssertTrue(CLIParser.helpText.contains("preset edit <key>"))
        XCTAssertTrue(CLIParser.helpText.contains("monitors order <n…>|reset"))
        for r in [ZonepadRequest.editPreset(.c), .monitorOrder([2, 1]), .monitorOrderReset] {
            XCTAssertEqual(try JSONDecoder().decode(ZonepadRequest.self, from: JSONEncoder().encode(r)), r)
        }
    }
}
