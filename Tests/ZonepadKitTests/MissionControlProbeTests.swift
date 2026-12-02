import XCTest
import ZonepadCore
@testable import ZonepadKit

/// ZP-57 step 0: the pure parts of `zonepad debug mc-dump` (element records, summary, JSON shape). The AX walk and
/// Mission Control itself run only on the device.
final class MissionControlProbeTests: XCTestCase {
    private func raw(_ role: String?, subrole: String? = nil, title: String? = nil, frame: MCProbeRect? = nil,
                     actions: [String] = [], children: Int = 0) -> MCProbeRawAttributes {
        MCProbeRawAttributes(role: role, subrole: subrole, roleDescription: role.map { "desc \($0)" }, title: title,
                             description: nil, identifier: nil, frame: frame, childCount: children, actions: actions)
    }

    private func element(_ i: Int, _ r: MCProbeRawAttributes, depth: Int = 2) -> MCProbeElement {
        MCProbeElement(index: i, parent: i == 0 ? nil : 0, depth: depth, raw: r, includeTitles: false)
    }

    private let display = MCProbeRect(x: 0, y: 0, width: 1920, height: 1080)

    func testTitleTextIsLeftOutUnlessAsked() throws {
        let r = raw("AXButton", title: "Secret plan.pdf", frame: MCProbeRect(x: 10, y: 10, width: 300, height: 200), actions: ["AXPress"])
        let hidden = MCProbeElement(index: 1, parent: 0, depth: 3, raw: r, includeTitles: false)
        XCTAssertTrue(hidden.hasTitle)
        XCTAssertEqual(hidden.titleLength, 15)
        XCTAssertNil(hidden.title)
        XCTAssertTrue(hidden.pressable)
        let shown = MCProbeElement(index: 1, parent: 0, depth: 3, raw: r, includeTitles: true)
        XCTAssertEqual(shown.title, "Secret plan.pdf")

        var report = MCProbeReport.empty(startedAt: "2026-12-02T00:00:00Z", options: MCDumpOptions())
        report.elements = [hidden]
        let json = String(decoding: try MCProbeReport.encoder.encode(report), as: UTF8.self)
        XCTAssertFalse(json.contains("Secret"))
        XCTAssertFalse(json.contains("\"title\""))
        XCTAssertTrue(json.contains("\"titleLength\""))
        XCTAssertTrue(json.contains("\"titlesIncluded\" : false"))
        let back = try JSONDecoder().decode(MCProbeReport.self, from: MCProbeReport.encoder.encode(report))
        XCTAssertEqual(back, report)
    }

    func testThumbnailHeuristic() {
        let big = MCProbeRect(x: 100, y: 100, width: 400, height: 300)
        XCTAssertTrue(MCProbeAnalysis.isThumbnailCandidate(element(1, raw("AXButton", frame: big, actions: ["AXPress"]))))
        XCTAssertTrue(MCProbeAnalysis.isThumbnailCandidate(element(1, raw("AXImage", frame: big, actions: ["AXPress", "AXShowMenu"]))))
        XCTAssertFalse(MCProbeAnalysis.isThumbnailCandidate(element(1, raw("AXButton", frame: big))), "no AXPress")
        XCTAssertFalse(MCProbeAnalysis.isThumbnailCandidate(element(1, raw("AXButton", frame: MCProbeRect(x: 0, y: 0, width: 80, height: 300),
                                                                          actions: ["AXPress"]))), "80 wide is not > 80")
        XCTAssertFalse(MCProbeAnalysis.isThumbnailCandidate(element(1, raw("AXButton", frame: MCProbeRect(x: 0, y: 0, width: 300, height: 50),
                                                                          actions: ["AXPress"]))), "50 high is not > 50")
        XCTAssertFalse(MCProbeAnalysis.isThumbnailCandidate(element(1, raw("AXGroup", frame: big, actions: ["AXPress"]))), "role")
        XCTAssertFalse(MCProbeAnalysis.isThumbnailCandidate(element(1, raw("AXButton", actions: ["AXPress"]))), "no frame")
    }

    func testSummaryCountsRolesThumbnailsAndDisplayContainment() {
        var report = MCProbeReport.empty(startedAt: "t", options: MCDumpOptions())
        report.displays = [display, MCProbeRect(x: 1920, y: 0, width: 1080, height: 1920)]
        let press = ["AXPress"]
        report.elements = [
            element(0, raw("AXApplication", children: 2), depth: 0),
            element(1, raw("AXList", subrole: "AXSectionList", children: 30), depth: 1),
            element(2, raw("AXButton", subrole: "AXWindowThumbnail", frame: MCProbeRect(x: 50, y: 50, width: 400, height: 300), actions: press)),
            element(3, raw("AXButton", subrole: "AXWindowThumbnail", frame: MCProbeRect(x: 2000, y: 900, width: 500, height: 400), actions: press)),
            element(4, raw("AXButton", subrole: "AXWindowThumbnail", frame: MCProbeRect(x: 1800, y: 50, width: 400, height: 300), actions: press)),
            element(5, raw("AXButton", subrole: "AXDockItem", frame: MCProbeRect(x: 10, y: 1040, width: 40, height: 40), actions: press)),
            element(6, raw("AXGroup", frame: MCProbeRect(x: 0, y: 0, width: 900, height: 600), actions: press)),
        ]
        let s = MCProbeSummary.make(report)
        XCTAssertEqual(s.elementCount, 7)
        XCTAssertEqual(s.roleCounts["AXButton/AXWindowThumbnail"], 3)
        XCTAssertEqual(s.roleCounts["AXButton/AXDockItem"], 1)
        XCTAssertEqual(s.roleCounts["AXApplication"], 1)
        XCTAssertEqual(s.roleCounts["AXList/AXSectionList"], 1)
        XCTAssertEqual(s.thumbnailCandidates, 3)
        XCTAssertEqual(s.thumbnailCandidatesInsideDisplays, 2, "the one straddling two displays is not inside one display")
        XCTAssertEqual(s.pressableLarge, 4, "any role > 80×50 with AXPress")
        let text = s.text
        XCTAssertTrue(text.contains("thumbnail candidates: 3 (inside a display: 2)"), text)
        XCTAssertTrue(text.contains("AXButton/AXWindowThumbnail 3"), text)
    }

    /// §20.2 stage A debug output: the bridge's thumbnails in label order with the rule that matched each to a window;
    /// title lengths only, never the text.
    func testThumbnailMatchRulesPrintLengthsOnly() throws {
        let mid = DisplayInfo(id: "M", frame: Rect(x: 0, y: 0, width: 1920, height: 1080),
                              visibleFrame: Rect(x: 0, y: 25, width: 1920, height: 1055))
        let windows = [WindowSnapshot(id: 1, pid: 1, app: "A", title: "Secret plan.pdf", frame: Rect(x: 0, y: 0, width: 1000, height: 800)),
                       WindowSnapshot(id: 2, pid: 2, app: "B", title: "", frame: Rect(x: 900, y: 100, width: 800, height: 800))]
        let thumbs: [(frame: Rect, title: String?)] = [
            (Rect(x: 900, y: 500, width: 400, height: 400), nil),
            (Rect(x: 100, y: 100, width: 500, height: 400), "Secret plan.pdf"),
            (Rect(x: 100, y: 700, width: 600, height: 100), nil),
        ]
        let rows = MCProbeThumbnail.make(thumbnails: thumbs, windows: windows, titles: [:], displays: [mid])
        XCTAssertEqual(rows.map(\.label), [1, 2, 3], "label order: top → bottom")
        XCTAssertEqual(rows.map(\.rule), [.title, .orderAspect, MCMatchRule.none])
        XCTAssertEqual(rows.map(\.titleLength), [15, 0, 0])
        var report = MCProbeReport.empty(startedAt: "t", options: MCDumpOptions())
        report.thumbnails = rows
        let text = MCProbeSummary.make(report).text
        XCTAssertTrue(text.contains("bridge thumbnails (mc.windows): 3"), text)
        XCTAssertTrue(text.contains("thumbnail 1: 500×400 · title length 15 · match title"), text)
        XCTAssertTrue(text.contains("thumbnail 2: 400×400 · title length 0 · match order-aspect"), text)
        XCTAssertTrue(text.contains("thumbnail 3: 600×100 · title length 0 · match none"), text)
        let json = String(decoding: try MCProbeReport.encoder.encode(report), as: UTF8.self)
        XCTAssertFalse(json.contains("Secret") || text.contains("Secret"))
    }

    func testMissionControlWindowsAreTheDockWindowsThatAppeared() {
        let r = MCProbeRect(x: 0, y: 0, width: 10, height: 10)
        let before = [MCProbeWindow(number: 10, layer: 20, bounds: r, alpha: 1, order: 5),
                      MCProbeWindow(number: 11, layer: -2147483603, bounds: r, alpha: 1, order: 9)]
        let during = before + [MCProbeWindow(number: 40, layer: 2000, bounds: r, alpha: 1, order: 0),
                               MCProbeWindow(number: 41, layer: 2000, bounds: r, alpha: 1, order: 1)]
        XCTAssertEqual(MCProbeAnalysis.missionControlWindows(before: before, during: during).map(\.number), [40, 41])
        XCTAssertEqual(MCProbeAnalysis.missionControlWindowsLeft(missionControl: [40, 41], now: before), 0)
        XCTAssertEqual(MCProbeAnalysis.missionControlWindowsLeft(missionControl: [40, 41], now: during), 2)
    }

    func testOverlayVerdictUsesFrontToBackOrder() {
        // CGWindowList on-screen order is front to back
        let above = MCProbeAnalysis.overlayVerdict(order: [99, 40, 41, 10], panel: 99, missionControl: [40, 41])
        XCTAssertEqual(above.listed, true); XCTAssertEqual(above.order, 0); XCTAssertEqual(above.aboveMissionControl, true)
        let below = MCProbeAnalysis.overlayVerdict(order: [40, 99, 41, 10], panel: 99, missionControl: [40, 41])
        XCTAssertEqual(below.aboveMissionControl, false)
        let missing = MCProbeAnalysis.overlayVerdict(order: [40, 41], panel: 99, missionControl: [40, 41])
        XCTAssertEqual(missing.listed, false); XCTAssertNil(missing.aboveMissionControl)
        let noMC = MCProbeAnalysis.overlayVerdict(order: [99, 10], panel: 99, missionControl: [])
        XCTAssertNil(noMC.aboveMissionControl, "no Mission Control windows seen → unknown")
    }

    func testSummaryReportsOverlayAndCloseResult() {
        var report = MCProbeReport.empty(startedAt: "t", options: MCDumpOptions(overlay: true))
        report.overlays = [MCProbeOverlay(levelName: "screenSaver", level: 1000, windowNumber: 99, listed: true, order: 0, aboveMissionControl: true),
                           MCProbeOverlay(levelName: "shielding", level: 2147483628, windowNumber: 98, listed: true, order: 3, aboveMissionControl: false)]
        report.closeAttempts = [MCProbeCloseAttempt(method: "toggle-app", issued: true, missionControlWindowsLeft: 2, closed: false),
                                MCProbeCloseAttempt(method: "esc-to-dock", issued: true, missionControlWindowsLeft: 0, closed: true)]
        let s = MCProbeSummary.make(report)
        XCTAssertEqual(s.closedBy, "esc-to-dock")
        XCTAssertEqual(s.overlayAbove["screenSaver"], "yes")
        XCTAssertEqual(s.overlayAbove["shielding"], "no")
        XCTAssertTrue(s.text.contains("close: esc-to-dock"), s.text)
        XCTAssertTrue(s.text.contains("overlay screenSaver (level 1000) above MC: yes"), s.text)

        var none = MCProbeReport.empty(startedAt: "t", options: MCDumpOptions())
        none.closeAttempts = [MCProbeCloseAttempt(method: "toggle-app", issued: true, missionControlWindowsLeft: 1, closed: false)]
        let n = MCProbeSummary.make(none)
        XCTAssertNil(n.closedBy)
        XCTAssertTrue(n.text.contains("close: FAILED"), n.text)
        XCTAssertTrue(n.text.contains("overlay: not run (add --overlay)"), n.text)
    }
}
