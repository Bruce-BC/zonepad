import XCTest
import ZonepadCore
@testable import ZonepadKit

final class FakeLicenseProvider: LicenseProvider, @unchecked Sendable {
    var activateResult: Result<LicenseRecord, LicenseError> = .failure(.network)
    var validateResult: Result<ValidationResult, LicenseError> = .failure(.network)
    var deactivateError: LicenseError?
    var activations: [(key: String, label: String, deviceID: String)] = []
    var validated: [LicenseRecord] = []
    var deactivated: [LicenseRecord] = []

    func activate(key: String, label: String, deviceID: String) async throws -> LicenseRecord {
        activations.append((key, label, deviceID))
        return try activateResult.get()
    }
    func validate(_ r: LicenseRecord) async throws -> ValidationResult {
        validated.append(r)
        return try validateResult.get()
    }
    func deactivate(_ r: LicenseRecord) async throws {
        deactivated.append(r)
        if let e = deactivateError { throw e }
    }
}

/// Records each POST and answers from a queue (no network).
final class FakeTransport: HTTPTransport, @unchecked Sendable {
    var responses: [Result<(status: Int, body: Data), Error>] = []
    var requests: [(url: URL, json: [String: Any])] = []
    func post(_ url: URL, json: Data) async throws -> (status: Int, body: Data) {
        requests.append((url, (try? JSONSerialization.jsonObject(with: json)) as? [String: Any] ?? [:]))
        return try responses.removeFirst().get()
    }
    func reply(_ status: Int, _ body: String) { responses.append(.success((status, Data(body.utf8)))) }
}

final class LicenseServiceTests: XCTestCase {
    var now = Date(timeIntervalSince1970: 1_796_000_000)
    let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()

    func record(_ kind: LicenseKind, key: String = "ZP-AAAA-1234", expires: Date? = nil) -> LicenseRecord {
        LicenseRecord(key: key, activationID: "act-1", kind: kind, expiresAt: expires, provider: "polar", deviceID: "dev-hash")
    }

    /// The dormant license rules (§26.2): checked by plain `swift test`; skipped in the free build, whose service
    /// never starts (`swift test -Xswiftc -DZONEPAD_NO_LICENSE --filter 'License|…'`).
    func requireLicensedBuild() throws {
        try XCTSkipUnless(LicenseState.isRequired, "license rules are dormant in the free build")
    }

    func makeService(_ provider: LicenseProvider?, store: InMemorySecretStore = InMemorySecretStore()) -> LicenseService {
        let s = LicenseService(provider: provider, store: store, deviceID: { "dev-hash" }, label: { "Mac15,3 · dev-ha" },
                               now: { [unowned self] in self.now }, calendar: cal)
        s.start()
        return s
    }

    // MARK: - trial

    func testTrialStartsOnFirstLaunchAndSurvivesRestart() throws {
        try requireLicensedBuild()
        let store = InMemorySecretStore()
        let first = makeService(FakeLicenseProvider(), store: store)
        XCTAssertEqual(first.entitlement, .trial(daysLeft: 7))
        XCTAssertNotNil(store.items[LicenseService.trialAccount])
        now = now.addingTimeInterval(3 * 86_400)
        XCTAssertEqual(makeService(FakeLicenseProvider(), store: store).entitlement, .trial(daysLeft: 4), "firstLaunch kept")
        now = now.addingTimeInterval(5 * 86_400)
        let late = makeService(FakeLicenseProvider(), store: store)
        XCTAssertFalse(late.allowsTiling)
        XCTAssertEqual(late.menuLine, "Trial ended")
    }

    // MARK: - activate / refresh / deactivate

    func testActivateStoresRecord() async throws {
        try requireLicensedBuild()
        let p = FakeLicenseProvider()
        p.activateResult = .success(record(.lifetime))
        let store = InMemorySecretStore()
        let s = makeService(p, store: store)
        let outcome = await s.activate(key: "  ZP-AAAA-1234 \n")
        XCTAssertTrue(outcome.ok, outcome.message)
        XCTAssertEqual(p.activations.map(\.key), ["ZP-AAAA-1234"], "trimmed")
        XCTAssertEqual(p.activations.first?.label, "Mac15,3 · dev-ha")
        XCTAssertEqual(p.activations.first?.deviceID, "dev-hash")
        let saved = store.items[LicenseService.licenseAccount].flatMap { try? JSONDecoder().decode(LicenseRecord.self, from: $0) }
        XCTAssertEqual(saved?.activationID, "act-1")
        XCTAssertEqual(saved?.lastValidated, now)
        XCTAssertEqual(s.entitlement, .licensed(.lifetime))
        XCTAssertEqual(s.menuLine, "License: lifetime")
        XCTAssertFalse(outcome.message.contains("ZP-AAAA-1234"), "never echo the key")

        // the same key again on this Mac → no second seat
        let again = await s.activate(key: "ZP-AAAA-1234")
        XCTAssertTrue(again.ok)
        XCTAssertEqual(p.activations.count, 1)
    }

    func testActivateLimitReachedMessage() async throws {
        try requireLicensedBuild()
        let p = FakeLicenseProvider()
        p.activateResult = .failure(.limitReached)
        let store = InMemorySecretStore()
        let s = makeService(p, store: store)
        let outcome = await s.activate(key: "ZP-AAAA-1234")
        XCTAssertFalse(outcome.ok)
        XCTAssertTrue(outcome.limitReached)
        XCTAssertEqual(outcome.message, "This key is in use on 2 Macs — deactivate one you no longer use in Manage Devices")
        XCTAssertNil(store.items[LicenseService.licenseAccount])
        XCTAssertEqual(s.entitlement, .trial(daysLeft: 7), "the trial keeps running")

        p.activateResult = .failure(.invalidKey)
        let invalid = await s.activate(key: "nope")
        XCTAssertFalse(invalid.ok); XCTAssertFalse(invalid.limitReached)
        let empty = await s.activate(key: "   ")
        XCTAssertFalse(empty.ok)
        XCTAssertEqual(p.activations.count, 2, "an empty key never reaches the provider")
    }

    func testProviderNotConfigured() async throws {
        try requireLicensedBuild()
        let s = makeService(nil)
        let outcome = await s.activate(key: "ZP-1")
        XCTAssertFalse(outcome.ok)
        XCTAssertEqual(outcome.message, "No license server configured")
        XCTAssertEqual(s.entitlement, .trial(daysLeft: 7), "trial logic still works")
        await s.refresh()  // no provider: nothing to check
    }

    func testNetworkFailureKeepsLifetime() async throws {
        try requireLicensedBuild()
        let p = FakeLicenseProvider()
        let store = InMemorySecretStore()
        store.items[LicenseService.licenseAccount] = try! JSONEncoder().encode(record(.lifetime))
        store.items[LicenseService.trialAccount] = try! JSONEncoder().encode(
            TrialRecord(firstLaunch: now.addingTimeInterval(-400 * 86_400), lastSeen: now))
        let s = makeService(p, store: store)
        p.validateResult = .failure(.network)
        await s.refresh()
        XCTAssertEqual(s.entitlement, .licensed(.lifetime))
        p.validateResult = .failure(.invalidKey)  // anything but an explicit revoke leaves a lifetime key alone
        await s.refresh()
        XCTAssertEqual(s.entitlement, .licensed(.lifetime))
        XCTAssertNotNil(store.items[LicenseService.licenseAccount])
        // the provider says so explicitly → record removed
        p.validateResult = .success(.revoked)
        await s.refresh()
        XCTAssertNil(store.items[LicenseService.licenseAccount])
        XCTAssertEqual(s.entitlement, .expired)
    }

    // §18.9 §6: provider API 404 (organization gone, path moved, provider shut down) keeps a lifetime key working
    func testValidateNotFoundKeepsLifetime() async throws {
        try requireLicensedBuild()
        let p = FakeLicenseProvider()
        let store = InMemorySecretStore()
        store.items[LicenseService.licenseAccount] = try! JSONEncoder().encode(record(.lifetime))
        store.items[LicenseService.trialAccount] = try! JSONEncoder().encode(
            TrialRecord(firstLaunch: now.addingTimeInterval(-400 * 86_400), lastSeen: now))
        let s = makeService(p, store: store)
        p.validateResult = .success(.notFound)
        await s.refresh()
        XCTAssertEqual(s.entitlement, .licensed(.lifetime))
        XCTAssertNotNil(store.items[LicenseService.licenseAccount], "record kept")
        XCTAssertNotNil(s.license)
    }

    func testValidateNotFoundLetsSubscriptionRunOut() async throws {
        try requireLicensedBuild()
        let p = FakeLicenseProvider()
        p.activateResult = .success(record(.subscription))
        let s = makeService(p)
        _ = await s.activate(key: "ZPS-1")
        let validated = s.license?.lastValidated
        now = now.addingTimeInterval(86_400 * 3)
        p.validateResult = .success(.notFound)
        await s.refresh()
        XCTAssertNotNil(s.license, "kept; expiry + grace end it")
        XCTAssertEqual(s.license?.lastValidated, validated, "a 404 is no validation")
        XCTAssertEqual(s.entitlement, .grace(daysLeft: 12))
    }

    // license file read error (I/O error, corrupt file): fail open, never write a new trial over the real one
    func testStoreReadErrorFailsOpenAndRecovers() async throws {
        try requireLicensedBuild()
        let store = InMemorySecretStore()
        let realTrial = TrialRecord(firstLaunch: now.addingTimeInterval(-30 * 86_400), lastSeen: now.addingTimeInterval(-86_400))
        let saved = try! JSONEncoder().encode(realTrial)
        store.items[LicenseService.trialAccount] = saved
        store.failReads = true
        let p = FakeLicenseProvider()
        let s = makeService(p, store: store)
        XCTAssertEqual(store.items[LicenseService.trialAccount], saved, "no trial written over the real one")
        XCTAssertEqual(store.writes, 0)
        XCTAssertTrue(s.allowsTiling, "fail-open while unreadable")
        XCTAssertEqual(s.menuLine, "Cannot read the license store")
        XCTAssertTrue(s.doctorLine.hasPrefix("license: Cannot read the license store"), s.doctorLine)
        await s.tick()  // still failing: nothing written, no provider call
        XCTAssertEqual(store.writes, 0)
        XCTAssertTrue(s.allowsTiling)

        store.failReads = false
        await s.tick()  // the read succeeds → real records in effect
        XCTAssertEqual(s.entitlement, .expired, "the real trial, not a fresh one")
        XCTAssertFalse(s.allowsTiling)
        XCTAssertEqual(s.menuLine, "Trial ended")
        let after = store.items[LicenseService.trialAccount].flatMap { try? JSONDecoder().decode(TrialRecord.self, from: $0) }
        XCTAssertEqual(after?.firstLaunch, realTrial.firstLaunch)
    }

    func testCorruptItemCountsAsReadError() throws {
        try requireLicensedBuild()
        let store = InMemorySecretStore()
        store.items[LicenseService.trialAccount] = Data("not json".utf8)
        let s = makeService(FakeLicenseProvider(), store: store)
        XCTAssertEqual(store.items[LicenseService.trialAccount], Data("not json".utf8), "never overwritten")
        XCTAssertTrue(s.allowsTiling)
        XCTAssertEqual(s.menuLine, "Cannot read the license store")
    }

    func testRefreshUpdatesSubscriptionValidation() async throws {
        try requireLicensedBuild()
        let p = FakeLicenseProvider()
        let store = InMemorySecretStore()
        let s = makeService(p, store: store)
        p.activateResult = .success(record(.subscription))
        _ = await s.activate(key: "ZPS-1")
        now = now.addingTimeInterval(86_400 * 20)
        XCTAssertEqual(s.entitlement, .expired, "20 days offline: 1 day + 14-day grace are over")
        let renewed = now.addingTimeInterval(86_400 * 300)
        p.validateResult = .success(.valid(expiresAt: renewed))
        await s.refresh()
        XCTAssertEqual(s.entitlement, .licensed(.subscription))
        XCTAssertEqual(s.license?.lastValidated, now)
        XCTAssertEqual(s.license?.expiresAt, renewed)
    }

    func testDeactivateRemovesRecord() async throws {
        try requireLicensedBuild()
        let p = FakeLicenseProvider()
        p.activateResult = .success(record(.lifetime))
        let store = InMemorySecretStore()
        let s = makeService(p, store: store)
        _ = await s.activate(key: "ZP-AAAA-1234")
        // offline: local record stays, retry message
        p.deactivateError = .network
        let failed = await s.deactivate()
        XCTAssertFalse(failed.ok)
        XCTAssertNotNil(store.items[LicenseService.licenseAccount])
        XCTAssertEqual(s.entitlement, .licensed(.lifetime))
        p.deactivateError = nil
        let done = await s.deactivate()
        XCTAssertTrue(done.ok, done.message)
        XCTAssertEqual(p.deactivated.map(\.activationID), ["act-1", "act-1"])
        XCTAssertNil(store.items[LicenseService.licenseAccount])
        XCTAssertNil(s.license)
        let none = await s.deactivate()
        XCTAssertFalse(none.ok, "nothing to free")
    }

    func testDoctorLineNeverShowsTheWholeKey() async {
        let p = FakeLicenseProvider()
        p.activateResult = .success(record(.lifetime))
        let s = makeService(p)
        XCTAssertEqual(s.doctorLine, LicenseState.isRequired ? "license: trial, 7 days left" : "license: not required (free build)")
        _ = await s.activate(key: "ZP-AAAA-1234")
        #if !ZONEPAD_NO_LICENSE
        XCTAssertEqual(s.doctorLine, "license: lifetime (key …1234)")
        #endif
        XCTAssertFalse(s.doctorLine.contains("AAAA"))
    }

    // MARK: - Polar client (fake transport)

    let settings = PolarSettings(organizationID: "org-1", baseURL: URL(string: "https://sandbox-api.polar.sh/v1")!,
                                 benefits: ["ben-life": .lifetime, "ben-sub": .subscription, "ben-test": .test])

    func testPolarActivateRequestAndDecode() async throws {
        let t = FakeTransport()
        t.reply(200, #"{"id":"act-9","label":"Mac · abc","license_key":{"id":"lk","benefit_id":"ben-test","status":"granted","expires_at":"2027-01-01T00:00:00.123Z"}}"#)
        let r = try await PolarLicenseClient(settings: settings, transport: t).activate(key: "ZPT-1", label: "Mac · abc", deviceID: "d")
        XCTAssertEqual(t.requests.first?.url.absoluteString, "https://sandbox-api.polar.sh/v1/customer-portal/license-keys/activate")
        XCTAssertEqual(t.requests.first?.json["key"] as? String, "ZPT-1")
        XCTAssertEqual(t.requests.first?.json["organization_id"] as? String, "org-1")
        XCTAssertEqual(t.requests.first?.json["label"] as? String, "Mac · abc")
        XCTAssertEqual(r.activationID, "act-9")
        XCTAssertEqual(r.kind, .test)
        XCTAssertEqual(r.provider, "polar")
        XCTAssertEqual(r.deviceID, "d")
        XCTAssertEqual(r.expiresAt?.timeIntervalSince1970 ?? 0, 1_798_761_600.123, accuracy: 0.001)

        t.reply(200, #"{"id":"act-9","license_key":{"benefit_id":"ben-unknown","status":"granted"}}"#)
        await assertThrows(.invalidKey) { _ = try await PolarLicenseClient(settings: self.settings, transport: t).activate(key: "k", label: "l", deviceID: "d") }
    }

    func testPolarErrorMapping() async throws {
        let t = FakeTransport()
        let c = PolarLicenseClient(settings: settings, transport: t)
        t.reply(403, #"{"error":"NotPermitted","detail":"License key only supports 2 activations."}"#)
        await assertThrows(.limitReached) { _ = try await c.activate(key: "k", label: "l", deviceID: "d") }
        t.reply(422, #"{"detail":"activation limit reached"}"#)
        await assertThrows(.limitReached) { _ = try await c.activate(key: "k", label: "l", deviceID: "d") }
        t.reply(404, #"{"error":"ResourceNotFound"}"#)
        await assertThrows(.invalidKey) { _ = try await c.activate(key: "k", label: "l", deviceID: "d") }
        t.reply(502, "")
        await assertThrows(.network) { _ = try await c.activate(key: "k", label: "l", deviceID: "d") }
        t.responses.append(.failure(URLError(.notConnectedToInternet)))
        await assertThrows(.network) { _ = try await c.activate(key: "k", label: "l", deviceID: "d") }

        let rec = record(.lifetime)
        t.reply(200, #"{"id":"lk","benefit_id":"ben-life","status":"granted","expires_at":null}"#)
        let v = try await c.validate(rec)
        XCTAssertEqual(v, .valid(expiresAt: nil))
        XCTAssertEqual(t.requests.last?.json["activation_id"] as? String, "act-1")
        XCTAssertEqual(t.requests.last?.url.lastPathComponent, "validate")
        t.reply(200, #"{"id":"lk","benefit_id":"ben-life","status":"revoked"}"#)
        let revoked = try await c.validate(rec)
        XCTAssertEqual(revoked, .revoked)
        t.reply(200, #"{"id":"lk","benefit_id":"ben-life","status":"disabled"}"#)
        let disabled = try await c.validate(rec)
        XCTAssertEqual(disabled, .revoked)
        t.reply(404, #"{"error":"ResourceNotFound"}"#)
        let gone = try await c.validate(rec)
        XCTAssertEqual(gone, .notFound, "§18.9 §6: a 404 is not an explicit revoke")
        t.reply(500, "")
        await assertThrows(.network) { _ = try await c.validate(rec) }

        t.reply(204, "")
        try await c.deactivate(rec)
        XCTAssertEqual(t.requests.last?.url.lastPathComponent, "deactivate")
        XCTAssertEqual(t.requests.last?.json["activation_id"] as? String, "act-1")
        t.reply(404, "")
        try await c.deactivate(rec)  // already gone on Polar's side: the seat is free
        t.reply(503, "")
        await assertThrows(.network) { try await c.deactivate(rec) }
    }

    func testPolarSettingsDisabledWithoutOrganization() {
        XCTAssertNil(PolarSettings.from(organizationID: "", baseURL: settings.baseURL, perpetual: "a", subscription: "b", test: "c"))
        let s = PolarSettings.from(organizationID: "org", baseURL: settings.baseURL, perpetual: "a", subscription: "b", test: "")
        XCTAssertEqual(s?.benefits, ["a": .lifetime, "b": .subscription])
        XCTAssertEqual(ZonepadLicenseConfig.productionBaseURL.absoluteString, "https://api.polar.sh/v1")
        XCTAssertEqual(ZonepadLicenseConfig.sandboxBaseURL.absoluteString, "https://sandbox-api.polar.sh/v1")
    }

    private func assertThrows(_ expected: LicenseError, file: StaticString = #filePath, line: UInt = #line,
                              _ body: () async throws -> Void) async {
        do {
            try await body()
            XCTFail("expected \(expected)", file: file, line: line)
        } catch let e as LicenseError {
            XCTAssertEqual(e, expected, file: file, line: line)
        } catch {
            XCTFail("unexpected \(error)", file: file, line: line)
        }
    }
}
