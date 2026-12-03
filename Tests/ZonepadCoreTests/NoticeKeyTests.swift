import XCTest
@testable import ZonepadCore

/// Task 9 fix round 3 (review M7, spec §21.3 · §27.2): a notice never takes the keyboard by itself; the keyboard path
/// to answer it is a key on the monitor numbers — `[keys] notice` (default `b`, left hand per §20.1), then return /
/// space = the primary choice, esc = close. Only while a notice is pending; otherwise the key beeps like any other.
extension InputMachineTests {
    func testNoticeKeyAnswersThePendingNoticeWithConfirm() {
        ctx.noticePending = true
        openNumbers()
        XCTAssertEqual(fx(down(.b, 10)), [.hideOverlay])
        XCTAssertEqual(m.stage, .answeringNotice)
        XCTAssertEqual(fx(down(.returnKey, 20)), [.answerNotice(true), .endSession(.answeredNotice)])
        XCTAssertEqual(m.stage, .idle)
        // space (the left-hand confirm) does the same
        openNumbers()
        send(down(.b, 30))
        XCTAssertEqual(fx(down(.space, 40)), [.answerNotice(true), .endSession(.answeredNotice)])
    }

    /// Fix round 4 (DIRECTIVES §4 esc = previous step everywhere): esc / delete go back to the monitor numbers and the
    /// notice stays pending; `x` (left hand) closes it.
    func testNoticeKeyThenEscGoesBackAndXCloses() {
        ctx.noticePending = true
        openNumbers()
        send(down(.b, 10))
        XCTAssertEqual(fx(down(.escape, 20)), [.showObservation])
        XCTAssertEqual(m.stage, .observing)
        send(down(.b, 25))
        XCTAssertEqual(fx(down(.delete, 26)), [.showObservation])
        XCTAssertEqual(m.stage, .observing)
        send(down(.b, 27))
        XCTAssertEqual(fx(down(.x, 28)), [.answerNotice(false), .endSession(.answeredNotice)])
        XCTAssertEqual(m.stage, .idle)
        // other keys on the answer stage beep and keep it
        openNumbers()
        send(down(.b, 30))
        XCTAssertEqual(fx(down(.digit1, 40)), [.reject(.unexpectedKey)])
        XCTAssertEqual(m.stage, .answeringNotice)
        // the modal timeout ends the session without answering (the notice stays pending)
        let deadline = try! XCTUnwrap(m.deadline)
        XCTAssertEqual(fx(.tick(at: deadline)), [.endSession(.timedOut)])
    }

    func testNoticeKeyWithoutAPendingNoticeBeeps() {
        ctx.noticePending = false
        openNumbers()
        XCTAssertEqual(fx(down(.b, 10)), [.reject(.unexpectedKey)])
        XCTAssertEqual(m.stage, .observing)
    }

    func testNoticeKeyIsConfigurable() throws {
        var c = ZonepadConfiguration.defaults
        c.keys.notice = .z
        m = InputMachine(configuration: c)
        ctx.noticePending = true
        openNumbers()
        XCTAssertEqual(fx(down(.b, 10)), [.reject(.unexpectedKey)])
        XCTAssertEqual(fx(down(.z, 20)), [.hideOverlay])
        XCTAssertEqual(try ConfigurationLoader.parse("[keys]\nnotice = \"x\"\n").0.keys.notice, .x)
    }
}

final class NoticeKeyConfigTests: XCTestCase {
    func testDefaultNoticeKeyIsLeftHandAndFreeOnTheMonitorNumbers() throws {
        let k = ZonepadConfiguration.defaults.keys
        XCTAssertEqual(k.notice, .b)
        // §20.1 left-hand zone: `z x c v b` is the bottom row's left half (n is the right hand's)
        let leftHand: Set<PhysicalKey> = [.q, .w, .e, .r, .t, .a, .s, .d, .f, .g, .z, .x, .c, .v, .b]
        XCTAssertTrue(k.notice.map(leftHand.contains) == true)
        // the defaults pass the per-screen clash check (parse of an empty file runs it)
        XCTAssertNoThrow(try ConfigurationLoader.parse(""))
    }

    func testNoticeKeyClashesAreConfigErrors() throws {
        for (text, clash) in [("[keys]\nnotice = \"g\"\n", "multi-mapping"),
                              ("[keys]\nnotice = \"f\"\n", "window hints"),
                              ("[keys]\nnotice = \"1\"\n", "monitor numbers"),
                              // a written session_focus key is not an alias: it never steps aside (Task 11d re-review R2)
                              ("[keys]\nnotice = \"h\"\nsession_focus = [\"h\", \"j\", \"k\", \"l\"]\n", "focus west"),
                              ("[keys]\nnotice = \"b\"\norder = \"b\"\n", "the order editor")] {
            do {
                _ = try ConfigurationLoader.parse(text)
                XCTFail("no clash for \(text)")
            } catch {
                XCTAssertEqual(error.code, .ze403, text)
                XCTAssertTrue(error.message.contains(clash), "\(text): \(error.message)")
                XCTAssertEqual(error.line, 2, text)
            }
        }
        // a session alias steps aside for the written key (§20.3, Task 11d fix round 1): a warning, not an error
        let (c, w) = try ConfigurationLoader.parse("[keys]\nnotice = \"a\"\n")
        XCTAssertEqual(c.keys.notice, .a)
        XCTAssertEqual(c.keys.offAliases, [.west])
        XCTAssertTrue(w.contains { $0.hasPrefix("keys.session_focus:") && $0.contains("'a'") }, w.description)
        // an unknown key name
        XCTAssertThrowsError(try ConfigurationLoader.parse("[keys]\nnotice = \"bee\"\n"))
        // existing configs that put another monitor-screen action on n keep loading (n is not taken by default)
        XCTAssertNoThrow(try ConfigurationLoader.parse("[keys]\norder = \"n\"\n"))
        XCTAssertNoThrow(try ConfigurationLoader.parse("[multi]\nkey = \"n\"\n"))
    }

    /// A config written before the notice key that binds `b` on the monitor numbers keeps loading: the default steps
    /// aside (key off + a warning naming keys.notice); an explicit keys.notice is checked like every other key.
    func testDefaultNoticeKeyStepsAsideForOlderConfigs() throws {
        for (text, taken) in [("prefix = \"shift+cmd+b\"\n", "the prefix key"), ("[keys]\nconfirm = \"b\"\n[focus_control]\nlabels = \"12345qwe\"\n", "confirm"),
                              ("[keys]\nmulti = \"b\"\n", "multi-mapping")] {
            let (c, warnings) = try ConfigurationLoader.parse(text)
            XCTAssertNil(c.keys.notice, text)
            XCTAssertEqual(warnings.filter { $0.hasPrefix("keys.notice:") }.count, 1, "\(text): \(warnings)")
            XCTAssertTrue(warnings.contains { $0.contains(taken) && $0.contains("off") }, "\(text): \(warnings)")
        }
        // the off key never answers
        var c = ZonepadConfiguration.defaults
        c.keys.notice = nil
        var m = InputMachine(configuration: c)
        var ctx = InputContext(monitorCount: 2)
        ctx.noticePending = true
        _ = m.handle(.keyDown(KeyStroke(key: .tab, modifiers: .option), at: 0), context: ctx)
        XCTAssertEqual(m.handle(.keyDown(KeyStroke(key: .b, modifiers: []), at: 10), context: ctx).effects, [.reject(.unexpectedKey)])
        // an explicit keys.notice moves it out of the way; an explicit clash is an error
        let moved = try ConfigurationLoader.parse("prefix = \"shift+cmd+b\"\n[keys]\nnotice = \"c\"\n")
        XCTAssertEqual(moved.0.keys.notice, .c)
        XCTAssertTrue(moved.warnings.allSatisfy { !$0.hasPrefix("keys.notice:") }, "\(moved.warnings)")
        XCTAssertThrowsError(try ConfigurationLoader.parse("[keys]\nmulti = \"b\"\nnotice = \"b\"\n"))
        // the defaults: on, no warning
        XCTAssertEqual(try ConfigurationLoader.parse("").0.keys.notice, .b)
        XCTAssertTrue(try ConfigurationLoader.parse("").warnings.isEmpty)
    }
}

/// Fix round 4: the sub-state after `[keys] notice` has its own keys (confirm = report, `x` = close, esc / delete =
/// back) and its own clash check. `confirm` is its only configurable key, and `x` is also a preset key, so a config
/// cannot reach a clash here today (the preset screen refuses `confirm = "x"` first) — the check guards later changes.
final class NoticeAnswerKeysTests: XCTestCase {
    func testNoticeAnswerSubStateClashCheck() throws {
        XCTAssertNil(ScreenKeys.noticeAnswer(KeyMap()).firstClash())
        let clash = try XCTUnwrap(ScreenKeys.noticeAnswer(KeyMap(confirm: .x)).firstClash())
        XCTAssertEqual(Set([clash.earlier.action, clash.later.action]), ["close the notice", "confirm"])
        // part of the configuration's clash check while the notice key is on, not when it is off
        let on = ScreenKeys.all(.defaults, multiSource: KeySource(name: "keys.multi", table: "keys", key: "multi"))
        XCTAssertTrue(on.contains { $0.name == "notice answer" })
        var off = ZonepadConfiguration.defaults
        off.keys.notice = nil
        XCTAssertFalse(ScreenKeys.all(off, multiSource: KeySource(name: "keys.multi", table: "keys", key: "multi"))
                        .contains { $0.name == "notice answer" })
        XCTAssertThrowsError(try ConfigurationLoader.parse("[keys]\nconfirm = \"x\"\n"))
    }
}
