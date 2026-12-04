import XCTest
@testable import ZonepadCore

/// spec §32 ZP-110: guessed tuning values sit in Settings → Advanced, each a `config.toml` key whose default is the
/// [제안] value the code used before (no behaviour change with the defaults).
final class AdvancedTuningTests: XCTestCase {
    func testDefaultsAreTheValuesTheCodeUsedBefore() {
        let c = ZonepadConfiguration.defaults
        XCTAssertEqual(c.hotswap.releaseMs, 2 * c.hotswap.chordMs, "was chord_ms × 2")
        XCTAssertEqual(c.hotswap.releaseMs, 100)
        XCTAssertEqual(c.hotswap.fullScreenTimeoutMs, 3250)
        XCTAssertEqual(c.hotswap.revealed, .keep)
        XCTAssertEqual(c.hotswap.glowStrength, 0.55)
        XCTAssertEqual(c.hotswap.glowFallMs, 120)
        XCTAssertEqual(c.plateCover, 0.6)
        XCTAssertEqual(c.revealFadeMs, 120)
    }

    func testKeysParse() throws {
        let c = try ConfigurationLoader.parse("""
            [hotswap]
            release_ms = 160
            fullscreen_timeout_ms = 5000
            fullscreen_revealed = "swap"
            glow_strength = 0.8
            glow_fall_ms = 200
            [animation]
            plate_cover = 0.4
            reveal_fade_ms = 0
            """).0
        XCTAssertEqual(c.hotswap.releaseMs, 160)
        XCTAssertEqual(c.hotswap.chordMs, 50, "release_ms does not move chord_ms")
        XCTAssertEqual(c.hotswap.fullScreenTimeoutMs, 5000)
        XCTAssertEqual(c.hotswap.revealed, .swap)
        XCTAssertEqual(c.hotswap.glowStrength, 0.8)
        XCTAssertEqual(c.hotswap.glowFallMs, 200)
        XCTAssertEqual(c.plateCover, 0.4)
        XCTAssertEqual(c.revealFadeMs, 0)
    }

    func testOutOfRangeIsAConfigError() {
        for bad in ["[hotswap]\nrelease_ms = 10", "[hotswap]\nrelease_ms = 401",
                    "[hotswap]\nfullscreen_timeout_ms = 999", "[hotswap]\nfullscreen_timeout_ms = 10001",
                    "[hotswap]\nfullscreen_revealed = \"maybe\"",
                    "[hotswap]\nglow_strength = 0.05", "[hotswap]\nglow_strength = 1.5",
                    "[hotswap]\nglow_fall_ms = 501",
                    "[animation]\nplate_cover = 1.2", "[animation]\nreveal_fade_ms = 600"] {
            XCTAssertThrowsError(try ConfigurationLoader.parse(bad + "\n"), bad)
        }
    }

    func testEveryKeyIsAnAdvancedSettingWithAKoreanName() {
        let keys = ["hotswap.chord_ms", "hotswap.release_ms", "hotswap.fullscreen_timeout_ms",
                    "hotswap.fullscreen_revealed", "hotswap.glow_strength", "hotswap.glow_fall_ms",
                    "animation.plate_cover", "animation.reveal_fade_ms"]
        for key in keys {
            let entry = SettingsRegistry.entries.first { ($0.table.map { $0 + "." } ?? "") + $0.key == key }
            XCTAssertEqual(entry?.tab, .advanced, key)
        }
    }

    /// §32: the sequential-release boundary follows `release_ms`, not `chord_ms`.
    func testReleaseWindowFollowsReleaseMs() throws {
        var config = ZonepadConfiguration.defaults
        config.hotswap.releaseMs = 300
        var m = InputMachine(configuration: config)
        let ctx = InputContext(monitorCount: 3, currentMonitor: 1)
        func dn(_ k: PhysicalKey, _ t: Millis) { _ = m.handle(.keyDown(KeyStroke(key: k, modifiers: []), at: t), context: ctx) }
        _ = m.handle(.keyDown(KeyStroke(key: .tab, modifiers: .option), at: 0), context: ctx)
        _ = m.handle(.keyUp(.tab, at: 1), context: ctx)
        dn(.digit1, 100); dn(.digit2, 110)
        _ = m.handle(.keyUp(.digit2, at: 200), context: ctx)
        XCTAssertEqual(m.handle(.keyUp(.digit1, at: 200 + 250), context: ctx).effects, [.hotswap(1, 2), .endSession(.hotswapped)],
                       "250 ms > chord_ms × 2 but within release_ms 300 = still together")
    }
}
