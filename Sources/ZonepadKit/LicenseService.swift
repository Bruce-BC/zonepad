import Foundation
import ZonepadCore

/// What a license action tells the menu / CLI.
public struct LicenseOutcome: Equatable, Sendable {
    public var ok: Bool
    /// English: the CLI reply (§24.5 — CLI stays English).
    public var message: String
    /// The interface language (§24.5): the notice shows this.
    public var display: String
    /// The key already has the maximum number of Macs: offer 「기기 관리」 (the customer portal).
    public var limitReached: Bool
    public init(ok: Bool, message: String, limitReached: Bool = false) {
        self.ok = ok; self.message = message; self.display = message; self.limitReached = limitReached
    }

    /// A table text: English for the CLI, the language in effect for the notice.
    public init(ok: Bool, _ text: (Language?) -> String, limitReached: Bool = false) {
        self.ok = ok; self.message = text(.en); self.display = text(nil); self.limitReached = limitReached
    }

    public init(ok: Bool, key: String, limitReached: Bool = false) {
        self.init(ok: ok, { L10n.t(key, in: $0) }, limitReached: limitReached)
    }
}

/// The license and trial records (license file, ZP-65) and the rules of `LicenseState` around them (§18.3 · §18.8 · §18.10).
/// Lock-protected: `allowsTiling` is read on the event-tap thread, the rest on main or from async tasks.
/// Network calls run outside the lock. The key itself never goes to logs or messages (last 4 characters at most).
public final class LicenseService: @unchecked Sendable {
    public static let licenseAccount = "license"
    public static let trialAccount = "trial"
    public static let notRequiredLine = "license: not required (free build)"
    public static func storeUnreadableMessage(_ language: Language? = nil) -> String { L10n.t("license.msg.storeUnreadable", in: language) }
    /// Between two checks with the provider (§18.3: at launch and every 24 h).
    public static let refreshInterval: TimeInterval = 24 * 3_600

    private let provider: LicenseProvider?
    private let store: SecretStore
    private let deviceID: () -> String
    private let label: () -> String
    private let now: () -> Date
    private let calendar: Calendar
    private let lock = NSLock()
    private var record: LicenseRecord?
    private var trial: TrialRecord
    private var lastRefresh: Date?
    /// The license file could not be read (I/O error, corrupt file): tiling stays on, nothing
    /// is written over them, and `tick()` retries the read.
    private var readFailed = false
    /// Main thread: runs after the records change (menu refresh).
    public var onChange: (() -> Void)?

    /// The app's service, started (§26.2 ZP-66): nil in the free build (`-Xswiftc -DZONEPAD_NO_LICENSE`, the default
    /// `scripts/build-app.sh`), which builds no store, so `license.json` is never read or written and no check runs.
    public static func app(directory: URL = LicenseFileStore.defaultDirectory,
                           provider: @autoclosure () -> LicenseProvider? = ZonepadLicenseConfig.provider(),
                           deviceID: @escaping () -> String = { DeviceIdentity.current() }) -> LicenseService? {
        #if ZONEPAD_NO_LICENSE
        return nil
        #else
        let service = LicenseService(provider: provider(), store: LicenseFileStore(directory: directory), deviceID: deviceID)
        service.start()
        return service
        #endif
    }

    public init(provider: LicenseProvider?, store: SecretStore, deviceID: @escaping () -> String,
                label: (() -> String)? = nil, now: @escaping () -> Date = Date.init, calendar: Calendar = .current) {
        self.provider = provider; self.store = store; self.deviceID = deviceID
        self.label = label ?? { DeviceIdentity.label(model: DeviceIdentity.model(), deviceID: deviceID()) }
        self.now = now; self.calendar = calendar
        let t = now()
        trial = TrialRecord(firstLaunch: t, lastSeen: t)
    }

    /// Launch: reads the records and moves the trial's `lastSeen` forward (creating the trial on first launch).
    /// The license-free build touches no license file.
    public func start() {
        guard LicenseState.isRequired else { return }
        _ = load()
    }

    /// Reads both records; false = a read failed: the in-memory state stays, nothing is written (no fresh trial over
    /// the real one) and `readFailed` is set until a later read succeeds.
    private func load() -> Bool {
        var stored: LicenseRecord?
        var previous: TrialRecord?
        var failed = false
        switch store.fetch(LicenseRecord.self, account: Self.licenseAccount) {
        case .found(let r): stored = r
        case .absent: break
        case .failed: failed = true
        }
        switch store.fetch(TrialRecord.self, account: Self.trialAccount) {
        case .found(let t): previous = t
        case .absent: break
        case .failed: failed = true
        }
        if failed {
            lock.withLock { readFailed = true }
            return false
        }
        let t = LicenseState.touch(previous, now: now())
        try? store.save(t, account: Self.trialAccount)
        lock.withLock { record = stored; trial = t; readFailed = false }
        return true
    }

    /// Periodic (hourly in the app): `lastSeen` forward, and a provider check once 24 h have passed.
    public func tick() async {
        guard LicenseState.isRequired else { return }
        if lock.withLock({ readFailed }) {
            guard load() else { return }  // still unreadable: no write, no provider call
            changed()
        }
        let (t, due) = lock.withLock {
            trial = LicenseState.touch(trial, now: now())
            return (trial, lastRefresh.map { now().timeIntervalSince($0) >= Self.refreshInterval } ?? true)
        }
        try? store.save(t, account: Self.trialAccount)
        if due { await refresh() }
    }

    // MARK: - state

    public var license: LicenseRecord? { lock.withLock { record } }

    public var entitlement: Entitlement {
        let (r, t) = lock.withLock { (record, trial) }
        return LicenseState.evaluate(license: r, trial: t, now: now(), lastRevoked: false, calendar: calendar)
    }

    /// Thread-safe; the event-tap gate. Fail-open while the records cannot be read.
    public var allowsTiling: Bool { lock.withLock { readFailed } || entitlement.allowsTiling }

    /// The license file records could not be read at the last attempt.
    public var storeUnreadable: Bool { lock.withLock { readFailed } }

    /// Menu bar status line; nil in the license-free build (no license items).
    public var menuLine: String? {
        guard LicenseState.isRequired else { return nil }
        return menuLine(in: nil)
    }

    /// The status line in `language` (nil = the language in effect); nil in the license-free build.
    func menuLine(in language: Language?) -> String? {
        guard LicenseState.isRequired else { return nil }
        if storeUnreadable { return Self.storeUnreadableMessage(language) }
        return LicenseState.menuLine(entitlement, license: license, timeZone: calendar.timeZone, language: language)
    }

    /// `zonepad doctor` / `zonepad license status`.
    public var doctorLine: String {
        guard LicenseState.isRequired else { return Self.notRequiredLine }
        if storeUnreadable { return "license: \(Self.storeUnreadableMessage(.en)) (license file) — tiling stays on; read retried hourly" }
        let r = license
        let e = entitlement
        var line = "license: " + LicenseState.plainLine(e, license: r, timeZone: calendar.timeZone)
        if case .licensed = e, let r { line += r.kind == .lifetime ? " (key …\(r.keySuffix))" : ", key …\(r.keySuffix)" }
        return line
    }

    // MARK: - actions

    public func activate(key raw: String) async -> LicenseOutcome {
        guard LicenseState.isRequired else { return LicenseOutcome(ok: false, message: Self.notRequiredLine) }
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return LicenseOutcome(ok: false, key: "license.msg.emptyKey") }
        guard let provider else { return LicenseOutcome(ok: false, key: "license.msg.notConfigured") }
        let device = deviceID()
        let previous = license
        if let p = previous, p.key == key, p.deviceID == device {  // §18.10: the same Mac never takes a second seat
            return LicenseOutcome(ok: true, { L10n.t("license.msg.alreadyActive", self.menuLine(in: $0) ?? "", in: $0) })
        }
        var r: LicenseRecord
        do {
            r = try await provider.activate(key: key, label: label(), deviceID: device)
        } catch {
            return Self.outcome(error as? LicenseError ?? .network)
        }
        r.lastValidated = now()
        do {
            try store.save(r, account: Self.licenseAccount)
        } catch {
            try? await provider.deactivate(r)  // give the seat back: the app could not keep the record
            return LicenseOutcome(ok: false, key: "license.msg.saveFailed")
        }
        lock.withLock { record = r; lastRefresh = now() }
        if let p = previous { try? await provider.deactivate(p) }  // the replaced key's seat on this Mac, best effort
        changed()
        return LicenseOutcome(ok: true, { L10n.t("license.msg.activated", self.menuLine(in: $0) ?? "", in: $0) })
    }

    /// 「이 Mac 해제」: frees the seat with the provider, then forgets the record; offline → kept, retry later.
    public func deactivate() async -> LicenseOutcome {
        guard LicenseState.isRequired else { return LicenseOutcome(ok: false, message: Self.notRequiredLine) }
        guard let r = license else { return LicenseOutcome(ok: false, key: "license.msg.noLicense") }
        guard let provider else { return LicenseOutcome(ok: false, key: "license.msg.notConfigured") }
        do {
            try await provider.deactivate(r)
        } catch {
            return LicenseOutcome(ok: false, key: "license.msg.offlineDeactivate")
        }
        forget(r)
        return LicenseOutcome(ok: true, key: "license.msg.deactivated")
    }

    /// §18.3 / §18.9: asks the provider about the stored key. Only an explicit revoke removes it; network errors
    /// and unclear answers change nothing (a lifetime key is never downgraded by them).
    public func refresh() async {
        guard LicenseState.isRequired, let provider, let r = license else { return }
        let result: ValidationResult
        do { result = try await provider.validate(r) } catch { return }
        switch result {
        case .notFound:
            return  // §18.9 §6: not a revoke; the record stays, no validation recorded
        case .revoked:
            forget(r)
        case .valid(let expiresAt):
            let updated: LicenseRecord? = lock.withLock {
                guard record?.activationID == r.activationID, var current = record else { return nil }
                current.lastValidated = now()
                if let e = expiresAt { current.expiresAt = e }
                record = current
                lastRefresh = now()
                return current
            }
            guard let updated else { return }
            try? store.save(updated, account: Self.licenseAccount)
            changed()
        }
    }

    private func forget(_ r: LicenseRecord) {
        let same = lock.withLock {
            let same = record?.activationID == r.activationID
            if same { record = nil }
            return same
        }
        guard same else { return }
        try? store.remove(Self.licenseAccount)
        changed()
    }

    private func changed() {
        guard let onChange else { return }
        if Thread.isMainThread { onChange() } else { DispatchQueue.main.async(execute: onChange) }
    }

    static func outcome(_ e: LicenseError) -> LicenseOutcome {
        switch e {
        case .limitReached: return LicenseOutcome(ok: false, key: "license.msg.limit", limitReached: true)
        case .invalidKey: return LicenseOutcome(ok: false, key: "license.msg.invalidKey")
        case .network: return LicenseOutcome(ok: false, key: "license.msg.network")
        case .notConfigured: return LicenseOutcome(ok: false, key: "license.msg.notConfigured")
        }
    }
}
