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
        XCTAssertEqual(h.handle(.mode(nil, monitor: nil)).message, "Mode: Normal (config)\nlocked windows: 0")
        let set = h.handle(.mode(.magnet, monitor: 2))
        XCTAssertTrue(set.ok)
        XCTAssertEqual(set.message, "monitor 2: magnet (saved)\nlocked windows: 0")
        XCTAssertEqual(h.handle(.mode(nil, monitor: nil)).message,
                       "Mode: Mixed (1: Normal · 2: Magnet · 3: Normal) (saved)\n1  normal\n2  magnet\n3  normal\nlocked windows: 0")
        XCTAssertEqual(h.handle(.mode(.locked, monitor: nil)).message.components(separatedBy: "\n").first, "Mode: Locked (saved)")
        let bad = h.handle(.mode(.magnet, monitor: 9))
        XCTAssertFalse(bad.ok)
        XCTAssertEqual(bad.message, "no monitor 9 (monitors 1–3)")
        XCTAssertFalse(h.handle(.mode(nil, monitor: 9)).ok)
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
        r.service.modes.setMode(.locked, monitor: nil)
        _ = r.service.place(ZoneAddress.parse("2.3.1")!, window: w)
        r.sched.runAll()
        XCTAssertEqual(h.handle(.unlock), ZonepadResponse(ok: true, message: "unlocked"))
        r.ax.trusted = false
        XCTAssertEqual(h.handle(.unlock).code, "ZE101")
    }

    func testDoctorLine() {
        XCTAssertEqual(CommandHandler.windowModeLine([.normal, .normal], source: "config", mouse: false),
                       "window mode: Normal (config) · mouse: off")
        XCTAssertEqual(CommandHandler.windowModeLine([.magnet, .normal], source: "saved", mouse: true),
                       "window mode: Mixed (1: Magnet · 2: Normal) (saved) · mouse: listening")
    }

    func testMenuModeLineAndItems() {
        let ok = AppStatus(trusted: true, secureInput: false, configError: nil)
        let items = MenuBarController.items(status: ok, license: nil, pinsOn: false, loginOn: false, editSplit: false,
                                            monitorOrder: false, donationURL: nil, modes: [.magnet, .normal], unlock: true,
                                            target: nil)
        XCTAssertEqual(items.first?.title, "Mode: Mixed (1: Magnet · 2: Normal)", "§23.5: the menu's first line")
        let modeItem = items.first { $0.title == MenuBarController.windowModeMenuTitle }
        let sub = modeItem?.submenu?.items.map(\.title) ?? []
        XCTAssertEqual(sub.filter { !$0.isEmpty }, ["모든 모니터", "Normal", "Magnet", "Locked", "모니터 1", "Normal", "Magnet", "Locked",
                                                    "모니터 2", "Normal", "Magnet", "Locked"])
        let checked = modeItem?.submenu?.items.filter { $0.state == .on }.map(\.title)
        XCTAssertEqual(checked, ["Magnet", "Normal"], "each monitor's mode; mixed = nothing checked for all")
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
        XCTAssertEqual(r.service.modes.modes(), [.magnet, .magnet, .magnet])
        XCTAssertTrue(session.isIdle)
        session.handle(.keyDown(KeyStroke(key: .m, modifiers: [.control, .option]), at: 10))
        XCTAssertEqual(r.service.modes.modes(), [.locked, .locked, .locked])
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
