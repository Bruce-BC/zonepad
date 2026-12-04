import XCTest
@testable import ZonepadCore

/// spec §16.26 ZP-105: releasing the merge anchor while other zone keys are still down hands the anchor to the
/// earliest of them (the released one leaves the selection); the decision comes only when the anchor goes up alone —
/// the anchor plus the keys released within `merge_release_grace_ms` (earlier anchors included).
final class MergeAnchorTests: XCTestCase {
    var m = InputMachine(configuration: ZonepadConfiguration.defaults.keysHeld)
    let ctx = InputContext(monitorCount: 3)
    var grace: Millis { ZonepadConfiguration.defaults.mergeReleaseGraceMs }

    @discardableResult func dn(_ k: PhysicalKey, _ t: Millis) -> [InputEffect] {
        m.handle(.keyDown(KeyStroke(key: k, modifiers: []), at: t), context: ctx).effects
    }
    @discardableResult func up(_ k: PhysicalKey, _ t: Millis) -> [InputEffect] {
        m.handle(.keyUp(k, at: t), context: ctx).effects
    }

    /// Monitor 2, split `preset`, zone screen from t=2.
    func open(_ preset: PhysicalKey = .digit3) {
        _ = m.handle(.keyDown(KeyStroke(key: .tab, modifiers: .option), at: 0), context: ctx)
        dn(.digit2, 1)
        dn(preset, 2)
    }
    func grid(_ p: PresetKey) -> PresetGrid { ZonepadConfiguration.defaults.presets[p]! }
    func zones(_ p: PresetKey, _ keys: [PhysicalKey]) -> Set<Int> {
        grid(p).enclosingZones(for: Set(keys.map { grid(p).zone(forKey: $0)! }))!
    }
    func pv(_ keys: [PhysicalKey], _ p: PresetKey = .three) -> [InputEffect] {
        [.preview(.index(2), p, zones: zones(p, keys), pending: [])]
    }
    func placed(_ keys: [PhysicalKey], _ p: PresetKey = .three) -> [InputEffect] {
        [.place(ZoneAddress(monitor: .index(2), preset: p, zones: zones(p, keys))), .endSession(.placed)]
    }

    func testControllerProbeSequencePlacesTheRightColumn() {
        // the user's report: 1↓ 2↓ 2↑ 2↓ 1↑ w↓ w↑ 2↑ on the quad (`12/qw`) — 1↑ hands the anchor to 2
        open()
        dn(.digit1, 10); dn(.digit2, 20); up(.digit2, 30); dn(.digit2, 40)
        XCTAssertEqual(up(.digit1, 200), [], "no preview change at the hand-off")
        XCTAssertEqual(dn(.w, 400), pv([.digit2, .w]), "2-w: the right column")
        XCTAssertEqual(up(.w, 500), pv([.digit2]), "a non-anchor key up leaves the preview, as before")
        XCTAssertEqual(up(.digit2, 520), placed([.digit2, .w]), "w was released within the grace")
    }

    func testHandOffThenOnlyTheNewAnchor() {
        open()
        dn(.digit1, 10); dn(.digit2, 20)
        XCTAssertEqual(up(.digit1, 30), [])
        XCTAssertEqual(up(.digit2, 30 + grace + 1), placed([.digit2]), "1 left more than the grace before: 2 only")
    }

    func testReleasingBothTogetherKeepsTheMerge() {
        open()
        dn(.digit1, 10); dn(.digit2, 20)
        up(.digit1, 30)
        XCTAssertEqual(up(.digit2, 30 + grace), placed([.digit1, .digit2]), "within the grace (edge included)")
        m = InputMachine(configuration: ZonepadConfiguration.defaults.keysHeld)
        open()
        dn(.digit1, 10); dn(.digit2, 20)
        up(.digit2, 30)  // anchor 1 still down: 2 is a plain non-anchor release
        XCTAssertEqual(up(.digit1, 40), placed([.digit1, .digit2]))
    }

    func testTwoHandOffsInARow() {
        open()
        dn(.digit1, 10); dn(.digit2, 20)
        up(.digit1, 30)  // → 2
        dn(.w, 40)
        XCTAssertEqual(up(.digit2, 300), [], "→ w, no preview change")
        XCTAssertEqual(dn(.q, 400), pv([.w, .q]), "w is the anchor now: the bottom row")
        up(.q, 500)
        XCTAssertEqual(up(.w, 1000), placed([.w]), "every earlier release is past the grace")
    }

    func testEarliestStillHeldKeyTakesOver() {
        open()
        dn(.digit1, 10); dn(.w, 20); dn(.digit2, 30)
        up(.digit1, 40)  // w was pressed before 2
        XCTAssertEqual(up(.digit2, 300), pv([.w]))
        XCTAssertEqual(up(.w, 600), placed([.w]))
    }

    func testSixthsHandOff() {
        open(.q)  // `123/qwe`
        dn(.digit1, 10); dn(.digit2, 20)
        up(.digit1, 30)
        XCTAssertEqual(dn(.e, 300), pv([.digit2, .e], .q), "2-e: the right two thirds")
        XCTAssertEqual(up(.digit2, 400), [], "→ e")
        XCTAssertEqual(up(.e, 400 + grace), placed([.digit2, .e], .q))
    }

    func testPlainGesturesUnchanged() {
        open()
        XCTAssertEqual(dn(.digit1, 10), pv([.digit1]))
        XCTAssertEqual(up(.digit1, 20), placed([.digit1]))
        m = InputMachine(configuration: ZonepadConfiguration.defaults.keysHeld)
        open()
        dn(.digit1, 10); dn(.w, 20)
        XCTAssertEqual(up(.w, 30), pv([.digit1]))
        XCTAssertEqual(up(.digit1, 1000), placed([.digit1]), "w left long before the anchor: 1 only, as before")
    }
}
