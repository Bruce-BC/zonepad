import Foundation

/// §18.3 key kinds; the provider's benefit id decides which one a key is.
public enum LicenseKind: String, Codable, Sendable { case lifetime, subscription, test }

/// One activated key on this Mac, kept in the license file (§18.3). `provider` names the payment provider
/// that issued it (§18.9: keys from two providers can coexist after a provider change).
public struct LicenseRecord: Codable, Equatable, Sendable {
    public var key: String
    public var activationID: String
    public var kind: LicenseKind
    /// Subscription / test expiry from the provider; nil = none given.
    public var expiresAt: Date?
    public var provider: String
    public var deviceID: String
    /// Last time the provider confirmed the key; nil in records written before it existed.
    public var lastValidated: Date?

    public init(key: String, activationID: String, kind: LicenseKind, expiresAt: Date?, provider: String, deviceID: String,
                lastValidated: Date? = nil) {
        self.key = key; self.activationID = activationID; self.kind = kind; self.expiresAt = expiresAt
        self.provider = provider; self.deviceID = deviceID; self.lastValidated = lastValidated
    }

    /// The last four characters, the most the app ever prints of a key (§18.5).
    public var keySuffix: String { String(key.suffix(4)) }
}

/// §18.8: first and last launch, so a clock set back never extends the trial.
public struct TrialRecord: Codable, Equatable, Sendable {
    public var firstLaunch: Date
    public var lastSeen: Date
    public init(firstLaunch: Date, lastSeen: Date) { self.firstLaunch = firstLaunch; self.lastSeen = lastSeen }
}

public enum Entitlement: Equatable, Sendable {
    case licensed(LicenseKind)
    case grace(daysLeft: Int)
    case trial(daysLeft: Int)
    case expired

    /// Tiling (prefix, picker, focus chords, CLI place / focus) is off only when nothing entitles it.
    public var allowsTiling: Bool { self != .expired }
}

/// Pure license rules (§18.3 · §18.8 · §18.9): no clock, file or network here.
public enum LicenseState {
    public static let trialDays = 7
    public static let graceDays = 14
    /// A subscription key without an expiry counts as paid for one day after its last validation (then grace).
    public static let subscriptionValidityDays = 1

    /// false in the free build (`-Xswiftc -DZONEPAD_NO_LICENSE`), the default since §26 ZP-66 (was §18.9 1's final build).
    public static var isRequired: Bool {
        #if ZONEPAD_NO_LICENSE
        return false
        #else
        return true
        #endif
    }

    public static func evaluate(license: LicenseRecord?, trial: TrialRecord, now: Date, lastRevoked: Bool,
                                calendar: Calendar = .current) -> Entitlement {
        guard isRequired else { return .licensed(.lifetime) }  // free build (§26.2)
        return rules(license: license, trial: trial, now: now, lastRevoked: lastRevoked, calendar: calendar)
    }

    /// The rules themselves, whatever the build flag: lifetime until an explicit revoke; subscription until its end,
    /// then 14 days of grace; test key until its expiry, then expired; otherwise the 7-day trial.
    static func rules(license: LicenseRecord?, trial: TrialRecord, now: Date, lastRevoked: Bool,
                      calendar: Calendar) -> Entitlement {
        if let license, !lastRevoked {
            switch license.kind {
            case .lifetime:
                return .licensed(.lifetime)  // offline forever; only an explicit revoke ends it
            case .test:
                guard let end = license.expiresAt, now >= end else { return .licensed(.test) }
                return .expired  // brief: no grace and no rest of the trial after a test key
            case .subscription:
                guard let end = subscriptionEnd(license) else { return .licensed(.subscription) }
                if now < end { return .licensed(.subscription) }
                let graceEnd = end.addingTimeInterval(TimeInterval(graceDays) * 86_400)
                if now < graceEnd { return .grace(daysLeft: Int((graceEnd.timeIntervalSince(now) / 86_400).rounded(.up))) }
            }
        }
        return trialEntitlement(trial, now: now, calendar: calendar)
    }

    public static func allowsTiling(_ e: Entitlement) -> Bool { e.allowsTiling }

    /// The subscription's paid-until date: the provider's expiry, else last validation + 1 day; nil = unknown.
    public static func subscriptionEnd(_ license: LicenseRecord) -> Date? {
        license.expiresAt ?? license.lastValidated.map { $0.addingTimeInterval(TimeInterval(subscriptionValidityDays) * 86_400) }
    }

    /// 7 calendar days from the first launch's day; the later of `now` and `lastSeen` counts.
    static func trialEntitlement(_ trial: TrialRecord, now: Date, calendar: Calendar) -> Entitlement {
        let effective = max(now, trial.lastSeen)
        let start = calendar.startOfDay(for: trial.firstLaunch)
        let today = calendar.startOfDay(for: effective)
        let elapsed = max(0, calendar.dateComponents([.day], from: start, to: today).day ?? 0)
        let left = trialDays - elapsed
        return left > 0 ? .trial(daysLeft: left) : .expired
    }

    /// The trial record after a launch (or a periodic check) at `now`: created on first launch, `lastSeen` only forward.
    public static func touch(_ trial: TrialRecord?, now: Date) -> TrialRecord {
        guard var t = trial else { return TrialRecord(firstLaunch: now, lastSeen: now) }
        t.lastSeen = max(t.lastSeen, now)
        return t
    }

    // MARK: - text (§18.3 표시)

    /// Menu bar status line.
    public static func menuLine(_ e: Entitlement, license: LicenseRecord?, timeZone: TimeZone = .current,
                                language: Language? = nil) -> String {
        switch e {
        case .trial(let n): return L10n.t("license.line.trial", n, in: language)
        case .expired: return L10n.t("license.line.expired", in: language)
        case .grace(let n): return L10n.t("license.line.grace", n, in: language)
        case .licensed(.lifetime): return L10n.t("license.line.lifetime", in: language)
        case .licensed(.subscription):
            return license?.expiresAt.map { L10n.t("license.line.subscriptionUntil", day($0, timeZone), in: language) }
                ?? L10n.t("license.line.subscription", in: language)
        case .licensed(.test):
            return license?.expiresAt.map { L10n.t("license.line.testUntil", day($0, timeZone), in: language) }
                ?? L10n.t("license.line.test", in: language)
        }
    }

    /// Plain form for `zonepad doctor` / `zonepad license status` (after `license: `).
    public static func plainLine(_ e: Entitlement, license: LicenseRecord?, timeZone: TimeZone = .current) -> String {
        switch e {
        case .trial(let n): return "trial, \(n) day\(n == 1 ? "" : "s") left"
        case .expired: return "expired — tiling off (zonepad license activate <key>)"
        case .grace(let n): return "subscription grace, \(n) day\(n == 1 ? "" : "s") left"
        case .licensed(let kind):
            let name = kind == .lifetime ? "lifetime" : kind.rawValue
            guard kind != .lifetime, let d = license?.expiresAt else { return name }
            return "\(name) (expires \(day(d, timeZone)))"
        }
    }

    /// `YYYY-MM-DD` in `timeZone`.
    static func day(_ date: Date, _ timeZone: TimeZone) -> String {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = timeZone
        let p = c.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", p.year ?? 0, p.month ?? 0, p.day ?? 0)
    }
}
