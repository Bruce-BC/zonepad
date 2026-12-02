import XCTest
@testable import ZonepadKit

/// In-memory stand-in for the login Keychain (tests never touch the real one).
final class InMemorySecretStore: SecretStore {
    var items: [String: Data] = [:]
    var failWrites = false
    var failReads = false
    var writes = 0
    func read(_ account: String) throws -> Data? {
        if failReads { throw KeychainError.status(-25293) }  // errSecAuthFailed
        return items[account]
    }
    func write(_ data: Data, account: String) throws {
        if failWrites { throw KeychainError.status(-1) }
        writes += 1
        items[account] = data
    }
    func remove(_ account: String) throws { items[account] = nil }
}

final class DeviceIdentityTests: XCTestCase {
    func testDeviceIDStableHashAndFallback() {
        // §18.10: hex SHA-256 of IOPlatformUUID + salt; the raw UUID never leaves the Mac
        XCTAssertEqual(DeviceIdentity.hash("UUID-1", salt: "salt"),
                       "d280237d51334726cf4befbaf1b17c8d91cb02bb236f05aa0b0eee4e8420e3a9")
        let store = InMemorySecretStore()
        let a = DeviceIdentity.current(salt: "salt", platformUUID: { "UUID-1" }, store: store)
        XCTAssertEqual(a, DeviceIdentity.current(salt: "salt", platformUUID: { "UUID-1" }, store: store), "stable across launches")
        XCTAssertNotEqual(a, DeviceIdentity.current(salt: "other", platformUUID: { "UUID-1" }, store: store))
        XCTAssertTrue(store.items.isEmpty, "the IOKit path stores nothing")

        // fallback: no platform UUID → a random UUID kept in the Keychain, hashed the same way
        let b = DeviceIdentity.current(salt: "salt", platformUUID: { nil }, store: store)
        XCTAssertEqual(b.count, 64)
        XCTAssertTrue(b.allSatisfy { $0.isHexDigit })
        XCTAssertNotNil(store.items[DeviceIdentity.fallbackAccount])
        XCTAssertEqual(b, DeviceIdentity.current(salt: "salt", platformUUID: { nil }, store: store), "fallback kept")
        XCTAssertNotEqual(b, DeviceIdentity.current(salt: "salt", platformUUID: { nil }, store: InMemorySecretStore()))
        XCTAssertEqual(DeviceIdentity.current(salt: "salt", platformUUID: { "" }, store: store), b, "empty UUID = fallback")
    }

    func testActivationLabelIsModelAndHashPrefix() {
        XCTAssertEqual(DeviceIdentity.label(model: "Mac15,3", deviceID: "abcdef0123"), "Mac15,3 · abcdef")
        XCTAssertEqual(DeviceIdentity.label(model: nil, deviceID: "abcdef0123"), "Mac · abcdef")
    }
}
