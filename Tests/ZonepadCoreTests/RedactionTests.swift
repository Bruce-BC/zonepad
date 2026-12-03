import XCTest
@testable import ZonepadCore

/// Spec §21.2 · §21.4: home folder → `~`, emails and license keys → `<redacted>`, `[license]` values blanked.
final class RedactionTests: XCTestCase {
    func testRedactsHomeEmailAndLicenseKey() {
        let text = """
        config: ok (/Users/alice/.config/zonepad/config.toml) other=/Users/alicebob/x
        mail someone.name+tag@example.co.kr please
        key ZP-ABCD1234-EFGH5678-IJKL9012 and zp1-abcd-efgh-ijkl
        keep ZP-59 ZE301 ZP-70–76 and 1.3.12
        """
        let out = Redaction.apply(text, home: "/Users/alice")
        XCTAssertTrue(out.contains("config: ok (~/.config/zonepad/config.toml)"), out)
        XCTAssertTrue(out.contains("/Users/alicebob/x"), "a longer name is not the home folder: \(out)")
        XCTAssertFalse(out.contains("example.co.kr"), out)
        XCTAssertFalse(out.contains("ABCD1234"), out)
        XCTAssertFalse(out.lowercased().contains("zp1-abcd"), out)
        XCTAssertEqual(out.components(separatedBy: Redaction.placeholder).count - 1, 3, out)
        XCTAssertTrue(out.contains("keep ZP-59 ZE301 ZP-70–76 and 1.3.12"), out)
        XCTAssertEqual(Redaction.apply("/Users/alice", home: "/Users/alice/"), "~")
        XCTAssertEqual(Redaction.apply("/x", home: ""), "/x")
    }

    func testConfigLicenseValuesBlanked() {
        let toml = """
        prefix = "alt+tab"
        [license]
        key = "ZP-SECRET"
        email = "a@b.cd"
        # comment stays
        [license.extra]
        token = 'x'
        [overlay]
        dim = 0.3
        """
        let out = Redaction.config(toml)
        XCTAssertFalse(out.contains("SECRET"), out)
        XCTAssertFalse(out.contains("a@b.cd"), out)
        XCTAssertFalse(out.contains("'x'"), out)
        XCTAssertTrue(out.contains("key = \"<redacted>\""), out)
        XCTAssertTrue(out.contains("# comment stays"), out)
        XCTAssertTrue(out.contains("prefix = \"alt+tab\""), out)
        XCTAssertTrue(out.contains("[overlay]\ndim = 0.3"), out)
        XCTAssertTrue(Redaction.config("license.key = \"k\"").contains("<redacted>"))
    }
}
