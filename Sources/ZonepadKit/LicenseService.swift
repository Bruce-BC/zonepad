import Foundation
import ZonepadCore

/// What a license action tells the menu / CLI.
public struct LicenseOutcome: Equatable, Sendable {
    public var ok: Bool
    public var message: String
    /// The key already has the maximum number of Macs: offer 「기기 관리」 (the customer portal).
    public var limitReached: Bool
    public init(ok: Bool, message: String, limitReached: Bool = false) {
        self.ok = ok; self.message = message; self.limitReached = limitReached
    }
}

/// The license and trial records (license file, ZP-65) and the rules of `LicenseState` around them (§18.3 · §18.8 · §18.10).
/// Lock-protected: `allowsTiling` is read on the event-tap thread, the rest on main or from async tasks.
/// Network calls run outside the lock. The key itself never goes to logs or messages (last 4 characters at most).
public final class LicenseService: @unchecked Sendable {
    public static let licenseAccount = "license"
    public static let trialAccount = "trial"
    public static let notRequiredLine = "license: not required (free build)"
    public static let limitMessage = "이 키는 2대에서 쓰는 중 — 『기기 관리』 에서 쓰지 않는 Mac 을 해제"
    public static let notConfiguredMessage = "라이선스 서버 설정 없음"
    public static let storeUnreadableMessage = "라이선스 저장소 읽기 실패"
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
        if storeUnreadable { return Self.storeUnreadableMessage }
        return LicenseState.menuLine(entitlement, license: license, timeZone: calendar.timeZone)
    }

    /// `zonepad doctor` / `zonepad license status`.
    public var doctorLine: String {
        guard LicenseState.isRequired else { return Self.notRequiredLine }
        if storeUnreadable { return "license: \(Self.storeUnreadableMessage) (license file) — tiling stays on; read retried hourly" }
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
        guard !key.isEmpty else { return LicenseOutcome(ok: false, message: "키가 비어 있음") }
        guard let provider else { return LicenseOutcome(ok: false, message: Self.notConfiguredMessage) }
        let device = deviceID()
        let previous = license
        if let p = previous, p.key == key, p.deviceID == device {  // §18.10: the same Mac never takes a second seat
            return LicenseOutcome(ok: true, message: "이미 활성화됨 — \(menuLine ?? "")")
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
            return LicenseOutcome(ok: false, message: "라이선스 파일에 저장 실패 — 다시 시도")
        }
        lock.withLock { record = r; lastRefresh = now() }
        if let p = previous { try? await provider.deactivate(p) }  // the replaced key's seat on this Mac, best effort
        changed()
        return LicenseOutcome(ok: true, message: "활성화됨 — \(menuLine ?? "")")
    }

    /// 「이 Mac 해제」: frees the seat with the provider, then forgets the record; offline → kept, retry later.
    public func deactivate() async -> LicenseOutcome {
        guard LicenseState.isRequired else { return LicenseOutcome(ok: false, message: Self.notRequiredLine) }
        guard let r = license else { return LicenseOutcome(ok: false, message: "이 Mac 에 활성화된 라이선스 없음") }
        guard let provider else { return LicenseOutcome(ok: false, message: Self.notConfiguredMessage) }
        do {
            try await provider.deactivate(r)
        } catch {
            return LicenseOutcome(ok: false, message: "해제 실패 (오프라인) — 이 Mac 의 라이선스는 그대로 · 네트워크 연결 뒤 다시 시도")
        }
        forget(r)
        return LicenseOutcome(ok: true, message: "이 Mac 해제됨 — 자리 반환")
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
        case .limitReached: return LicenseOutcome(ok: false, message: limitMessage, limitReached: true)
        case .invalidKey: return LicenseOutcome(ok: false, message: "키를 확인할 수 없음 — 입력한 키를 다시 확인")
        case .network: return LicenseOutcome(ok: false, message: "라이선스 서버에 연결할 수 없음 — 네트워크 확인 뒤 다시 시도")
        case .notConfigured: return LicenseOutcome(ok: false, message: notConfiguredMessage)
        }
    }
}
