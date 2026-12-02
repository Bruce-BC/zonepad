import Foundation
import Security

/// Small secret items by account name (§18.3: the license and trial records, the fallback device id).
/// The app uses `KeychainStore`; tests use an in-memory fake so they never touch the login Keychain.
public protocol SecretStore: AnyObject {
    func read(_ account: String) throws -> Data?
    func write(_ data: Data, account: String) throws
    func remove(_ account: String) throws
}

/// One read of a stored item: there, not there, or not readable (Keychain error, undecodable data).
public enum StoreRead<T> {
    case found(T)
    case absent
    case failed
}

public extension SecretStore {
    /// Tells a missing item apart from one that cannot be read, so a read error is never taken for "no record".
    func fetch<T: Decodable>(_ type: T.Type, account: String) -> StoreRead<T> {
        let data: Data?
        do { data = try read(account) } catch { return .failed }
        guard let data else { return .absent }
        guard let value = try? JSONDecoder().decode(T.self, from: data) else { return .failed }
        return .found(value)
    }

    /// The decoded item; nil when absent, unreadable or not decodable.
    func load<T: Decodable>(_ type: T.Type, account: String) -> T? {
        guard let data = try? read(account) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    func save<T: Encodable>(_ value: T, account: String) throws {
        try write(JSONEncoder().encode(value), account: account)
    }
}

public enum KeychainError: Error, Equatable {
    case status(OSStatus)
}

/// Generic-password items of one service in the login Keychain (`dev.zonepad.license`), readable only on this Mac
/// once it is unlocked. Kept outside config.toml, so deleting the config never resets the trial (§18.8).
public final class KeychainStore: SecretStore {
    public static let licenseService = "dev.zonepad.license"
    public let service: String

    public init(service: String = KeychainStore.licenseService) { self.service = service }

    private func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    public func read(_ account: String) throws -> Data? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError.status(status) }
        return out as? Data
    }

    public func write(_ data: Data, account: String) throws {
        let update = SecItemUpdate(query(account) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else { throw KeychainError.status(update) }
        var add = query(account)
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        add[kSecAttrLabel as String] = "zonepad license (\(account))"
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError.status(status) }
    }

    public func remove(_ account: String) throws {
        let status = SecItemDelete(query(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError.status(status) }
    }
}
