import XCTest
@testable import ZonepadCore

/// §18.3 · §18.8 · §18.9: who may tile, from the stored records and an injected clock (no I/O).
final class LicenseStateTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return c
    }()
    /// 2026-12-02 10:00 KST.
    private let t0: Date = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return c.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 10))!
    }()
    private func day(_ n: Double, hours: Double = 0) -> Date { t0.addingTimeInterval(n * 86_400 + hours * 3_600) }
    private func trial(_ first: Date, seen: Date? = nil) -> TrialRecord { TrialRecord(firstLaunch: first, lastSeen: seen ?? first) }
    private func record(_ kind: LicenseKind, expires: Date? = nil, validated: Date? = nil) -> LicenseRecord {
        LicenseRecord(key: "ZP-AAAA-BBBB-CCCC", activationID: "act-1", kind: kind, expiresAt: expires,
                      provider: "polar", deviceID: "dev", lastValidated: validated)
    }
    private func eval(_ license: LicenseRecord?, _ trial: TrialRecord, now: Date, revoked: Bool = false) -> Entitlement {
        LicenseState.rules(license: license, trial: trial, now: now, lastRevoked: revoked, calendar: cal)
    }

    func testLifetimeLicensedForeverOffline() {
        let old = trial(day(0))
        let r = record(.lifetime, validated: day(0))
        for d in [0.0, 8, 30, 400, 3_650] {
            XCTAssertEqual(eval(r, old, now: day(d)), .licensed(.lifetime), "day \(d): never validated again, still licensed")
        }
    }

    func testLifetimeRevokedOnlyWhenProviderSaysSo() {
        let r = record(.lifetime, validated: day(0))
        XCTAssertEqual(eval(r, trial(day(0)), now: day(100)), .licensed(.lifetime))
        XCTAssertEqual(eval(r, trial(day(0)), now: day(100), revoked: true), .expired, "revoked + trial over → expired")
        XCTAssertEqual(eval(r, trial(day(0)), now: day(2), revoked: true), .trial(daysLeft: 5), "revoked inside the trial → trial")
    }

    func testSubscriptionGraceFourteenDays() {
        let past = trial(day(-30))
        // a dated subscription: licensed until expiry, then 14 days of grace, then expired
        let dated = record(.subscription, expires: day(10), validated: day(0))
        XCTAssertEqual(eval(dated, past, now: day(9)), .licensed(.subscription))
        XCTAssertEqual(eval(dated, past, now: day(10, hours: 1)), .grace(daysLeft: 14))
        XCTAssertEqual(eval(dated, past, now: day(23, hours: 1)), .grace(daysLeft: 1))
        XCTAssertEqual(eval(dated, past, now: day(24, hours: 1)), .expired)
        // no expiry from Polar: last validation + 1 day, then the 14-day grace
        let open = record(.subscription, validated: day(0))
        XCTAssertEqual(eval(open, past, now: day(0, hours: 23)), .licensed(.subscription))
        XCTAssertEqual(eval(open, past, now: day(1, hours: 1)), .grace(daysLeft: 14))
        XCTAssertEqual(eval(open, past, now: day(15, hours: 1)), .expired)
    }

    func testTestKeyExpires() {
        let past = trial(day(-30))
        let r = record(.test, expires: day(30), validated: day(0))
        XCTAssertEqual(eval(r, past, now: day(29)), .licensed(.test))
        XCTAssertEqual(eval(r, past, now: day(30, hours: 1)), .expired, "no grace for test keys")
        // brief: "test then .expired" — an expired test key never gives back the rest of the trial
        let early = record(.test, expires: day(3), validated: day(0))
        XCTAssertEqual(eval(early, trial(day(0)), now: day(2)), .licensed(.test))
        XCTAssertEqual(eval(early, trial(day(0)), now: day(4)), .expired, "trial day 4 is still running, the test key is not")
    }

    func testTrialSevenCalendarDays() {
        let t = trial(day(0))
        XCTAssertEqual(eval(nil, t, now: day(0)), .trial(daysLeft: 7))
        XCTAssertEqual(eval(nil, t, now: day(0, hours: 13.5)), .trial(daysLeft: 7), "23:30 the same day is still day 0")
        XCTAssertEqual(eval(nil, t, now: day(0, hours: 14.5)), .trial(daysLeft: 6), "00:30 the next day is day 1 (calendar days)")
        XCTAssertEqual(eval(nil, t, now: day(6)), .trial(daysLeft: 1))
        XCTAssertEqual(eval(nil, t, now: day(7)), .expired)
        XCTAssertEqual(eval(nil, t, now: day(8)), .expired)
        // a license makes the trial line go away
        XCTAssertEqual(eval(record(.lifetime), t, now: day(1)), .licensed(.lifetime))
    }

    func testTrialClockRollbackDoesNotExtend() {
        let t = trial(day(0), seen: day(7))
        XCTAssertEqual(eval(nil, t, now: day(1)), .expired, "clock set back to day 1 after day 7 was seen")
        let touched = LicenseState.touch(trial(day(0), seen: day(5)), now: day(2))
        XCTAssertEqual(touched.lastSeen, day(5), "lastSeen never moves back")
        XCTAssertEqual(LicenseState.touch(nil, now: day(3)), trial(day(3)), "first launch starts the trial")
        XCTAssertEqual(LicenseState.touch(trial(day(0)), now: day(4)).lastSeen, day(4))
    }

    func testAllowsTiling() {
        XCTAssertTrue(LicenseState.allowsTiling(.licensed(.lifetime)))
        XCTAssertTrue(LicenseState.allowsTiling(.grace(daysLeft: 3)))
        XCTAssertTrue(LicenseState.allowsTiling(.trial(daysLeft: 1)))
        XCTAssertFalse(LicenseState.allowsTiling(.expired))
        XCTAssertFalse(Entitlement.expired.allowsTiling)
    }

    func testStatusLines() {
        let sub = record(.subscription, expires: day(30))
        XCTAssertEqual(LicenseState.menuLine(.trial(daysLeft: 6), license: nil, timeZone: cal.timeZone), "Trial: 6 days left")
        XCTAssertEqual(LicenseState.menuLine(.licensed(.lifetime), license: record(.lifetime), timeZone: cal.timeZone), "License: lifetime")
        XCTAssertEqual(LicenseState.menuLine(.licensed(.subscription), license: sub, timeZone: cal.timeZone), "Subscription (until 2027-01-01)")
        XCTAssertEqual(LicenseState.menuLine(.licensed(.subscription), license: record(.subscription), timeZone: cal.timeZone), "Subscription")
        XCTAssertEqual(LicenseState.menuLine(.grace(daysLeft: 3), license: sub, timeZone: cal.timeZone), "Subscription grace: 3 days left")
        XCTAssertEqual(LicenseState.menuLine(.expired, license: nil, timeZone: cal.timeZone), "Trial ended")
        XCTAssertEqual(LicenseState.plainLine(.trial(daysLeft: 6), license: nil, timeZone: cal.timeZone), "trial, 6 days left")
        XCTAssertEqual(LicenseState.plainLine(.licensed(.subscription), license: sub, timeZone: cal.timeZone),
                       "subscription (expires 2027-01-01)")
        XCTAssertEqual(LicenseState.plainLine(.expired, license: nil, timeZone: cal.timeZone),
                       "expired — tiling off (zonepad license activate <key>)")
    }

    func testRecordDecodesWithoutLastValidated() throws {
        let json = #"{"key":"k","activationID":"a","kind":"lifetime","provider":"polar","deviceID":"d"}"#
        let r = try JSONDecoder().decode(LicenseRecord.self, from: Data(json.utf8))
        XCTAssertNil(r.lastValidated)
        XCTAssertNil(r.expiresAt)
        XCTAssertEqual(r.kind, .lifetime)
    }

    /// Runs twice: plain `swift test` (license required) and `swift test -Xswiftc -DZONEPAD_NO_LICENSE --filter LicenseState`.
    func testNoLicenseBuildAlwaysLicensed() {
        let over = LicenseState.evaluate(license: nil, trial: trial(day(0)), now: day(30), lastRevoked: false, calendar: cal)
        #if ZONEPAD_NO_LICENSE
        XCTAssertEqual(over, .licensed(.lifetime))
        XCTAssertFalse(LicenseState.isRequired)
        #else
        XCTAssertEqual(over, .expired)
        XCTAssertTrue(LicenseState.isRequired)
        #endif
    }
}
