import AppKit
import XCTest
import ZonepadCore
@testable import ZonepadKit

/// spec §23.1 / §23.3: `zonepad mode …`, `zonepad unlock`, the doctor line, the 「창 모드」 menu and the session keys.
final class WindowModeCommandTests: XCTestCase {
    func testModeCommand() {
        let r = Rig()
        r.service.modes.isRunning = { _ in true }
        let h = r.handler()
        XCTAssertEqual(h.handle(.mode(nil)).message, "Mode: Normal (config)\nlocked windows: 0")
        let set = h.handle(.mode(.magnet))
        XCTAssertTrue(set.ok)
        XCTAssertEqual(set.message, "Mode: Magnet (saved)\nlocked windows: 0", "§23.6: one mode + its source, no monitor lines")
        XCTAssertEqual(h.handle(.mode(nil)).message, "Mode: Magnet (saved)\nlocked windows: 0")
        XCTAssertEqual(h.handle(.mode(.locked)).message.components(separatedBy: "\n").first, "Mode: Locked (saved)")
        XCTAssertEqual(h.handle(.modeReset).message, "Mode: Normal (config)\nlocked windows: 0")
    }

    func testUnlockCommand() {
        let r = Rig()
        r.service.modes.isRunning = { _ in true }
        let w = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300), pid: 42)
        r.ax.add(id: 1, w)
        r.ax.liveFrames = true
        r.ax.focused = w
        let h = r.handler()
        XCTAssertEqual(h.handle(.unlock).message, "the focused window is not locked")
        r.service.modes.setMode(.locked)
        _ = r.service.place(ZoneAddress.parse("2.3.1")!, window: w)
        r.sched.runAll()
        XCTAssertEqual(h.handle(.unlock), ZonepadResponse(ok: true, message: "unlocked"))
        r.ax.trusted = false
        XCTAssertEqual(h.handle(.unlock).code, "ZE101")
    }

    func testDoctorLine() {
        XCTAssertEqual(CommandHandler.windowModeLine(.normal, source: "config", mouse: false), "mode: normal (config) · mouse: off")
        XCTAssertEqual(CommandHandler.windowModeLine(.magnet, source: "saved", mouse: true),
                       "mode: magnet (saved) · mouse: listening", "§23.6: one `mode:` line")
    }

    func testMenuModeLineAndItems() {
        let ok = AppStatus(trusted: true, secureInput: false, configError: nil)
        let items = MenuBarController.items(status: ok, license: nil, pinsOn: false, loginOn: false, editSplit: false,
                                            monitorOrder: false, donationURL: nil, mode: .magnet, unlock: true,
                                            target: nil)
        XCTAssertEqual(items.first?.title, "Mode: Magnet", "§23.5: the menu's first line")
        let modeItem = items.first { $0.title == MenuBarController.windowModeMenuTitle }
        let sub = modeItem?.submenu?.items ?? []
        XCTAssertEqual(sub.map(\.title), ["Normal", "Magnet", "Locked"], "§23.6: three items, no per-monitor sections")
        XCTAssertEqual(sub.filter { $0.state == .on }.map(\.title), ["Magnet"], "one check: the mode now")
        XCTAssertEqual(sub.compactMap { ($0.representedObject as? ModeChoice)?.mode }, WindowMode.allCases)
        XCTAssertTrue(items.contains { $0.title == MenuBarController.unlockMenuTitle })
        // without the mode wiring: no line, no submenu (older callers)
        let plain = MenuBarController.items(status: ok, license: nil, pinsOn: false, loginOn: false, editSplit: false,
                                            monitorOrder: false, donationURL: nil, target: nil)
        XCTAssertFalse(plain.contains { $0.title.hasPrefix("Mode:") || $0.title == MenuBarController.windowModeMenuTitle })
    }

    func testSessionUnlockKeyAndCycleChord() {
        let r = Rig()
        r.service.modes.isRunning = { _ in true }
        let w = FakeWindow(frame: Rect(x: 100, y: 100, width: 400, height: 300), pid: 42)
        r.ax.add(id: 1, w)
        r.ax.liveFrames = true
        r.ax.focused = w
        var c = ZonepadConfiguration.defaults
        c.keys.unlock = .v
        c.keys.modeCycle = KeyChord(modifiers: [.control, .option], key: .m)
        let overlay = FakeOverlay()
        let session = SessionController(service: r.service, overlay: overlay, feedback: r.fb, clock: { 0 }, configuration: c)
        r.service.modes.overlay = overlay
        // the cycle chord: normal → magnet, no session
        session.handle(.keyDown(KeyStroke(key: .m, modifiers: [.control, .option]), at: 0))
        session.handle(.keyUp(.m, at: 5))
        XCTAssertEqual(r.service.modes.mode, .magnet)
        XCTAssertTrue(session.isIdle)
        session.handle(.keyDown(KeyStroke(key: .m, modifiers: [.control, .option]), at: 10))
        XCTAssertEqual(r.service.modes.mode, .locked)
        _ = r.service.place(ZoneAddress.parse("2.3.1")!, window: w)
        r.sched.runAll()
        XCTAssertEqual(r.service.modes.locks.locks.count, 1)
        // prefix → numbers → v: unlocked, session over
        session.handle(.keyDown(KeyStroke(key: .tab, modifiers: .option), at: 100))
        session.handle(.keyUp(.tab, at: 101))
        session.handle(.modifiers([], at: 102))
        session.handle(.keyDown(KeyStroke(key: .v, modifiers: []), at: 110))
        XCTAssertTrue(r.service.modes.locks.isEmpty)
        XCTAssertTrue(session.isIdle)
        XCTAssertEqual(r.fb.beeps, 0)
        // again: not locked → beep
        session.handle(.keyDown(KeyStroke(key: .tab, modifiers: .option), at: 200))
        session.handle(.keyUp(.tab, at: 201))
        session.handle(.modifiers([], at: 202))
        session.handle(.keyDown(KeyStroke(key: .v, modifiers: []), at: 210))
        XCTAssertEqual(r.fb.beeps, 1)
    }
}
