import Foundation

/// Small secret items by account name (§18.3: the license and trial records, the fallback device id).
/// The app uses `LicenseFileStore`; tests use an in-memory fake or a temp directory.
public protocol SecretStore: AnyObject {
    func read(_ account: String) throws -> Data?
    func write(_ data: Data, account: String) throws
    func remove(_ account: String) throws
}

/// One read of a stored item: there, not there, or not readable (I/O error, corrupt file, undecodable data).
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

public enum StoreError: Error, Equatable {
    case unreadable
}

/// §18.11 ZP-65: every item in one JSON file, `~/Library/Application Support/Zonepad/license.json`, mode 0600,
/// written through a temp file + rename. No Keychain call, so a new build never raises a permission prompt and a
/// read never waits on the user. Kept outside config.toml, so deleting the config never resets the trial (§18.8).
public final class LicenseFileStore: SecretStore, @unchecked Sendable {
    public static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Zonepad", isDirectory: true)
    }

    public let fileURL: URL
    private let directory: URL
    /// Process-wide: `write` is a whole-file read-modify-write, and several instances (the license service, the
    /// device-id fallback) share the one file, so the lock cannot belong to an instance.
    private static let lock = NSLock()
    private var lock: NSLock { Self.lock }
    /// Test hook: runs after the temp file is complete and before it replaces the real file.
    var beforeRename: (() throws -> Void)?

    public init(directory: URL = LicenseFileStore.defaultDirectory) {
        self.directory = directory
        self.fileURL = directory.appendingPathComponent("license.json")
    }

    /// Account -> bytes. A missing file is empty; a file that exists but cannot be read or parsed throws.
    private func load() throws -> [String: Data] {
        let data: Data
        do { data = try Data(contentsOf: fileURL) } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return [:]
        } catch { throw StoreError.unreadable }
        guard let items = try? JSONDecoder().decode([String: Data].self, from: data) else { throw StoreError.unreadable }
        return items
    }

    private func store(_ items: [String: Data]) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let temp = directory.appendingPathComponent(".license-\(UUID().uuidString).tmp")
        guard fm.createFile(atPath: temp.path, contents: try JSONEncoder().encode(items),
                            attributes: [.posixPermissions: 0o600]) else { throw StoreError.unreadable }
        do {
            try beforeRename?()
            _ = try fm.replaceItemAt(fileURL, withItemAt: temp)
        } catch {
            try? fm.removeItem(at: temp)
            throw error
        }
    }

    public func read(_ account: String) throws -> Data? {
        lock.lock(); defer { lock.unlock() }
        return try load()[account]
    }

    public func write(_ data: Data, account: String) throws {
        lock.lock(); defer { lock.unlock() }
        var items = try load()  // a corrupt file is never overwritten
        items[account] = data
        try store(items)
    }

    public func remove(_ account: String) throws {
        lock.lock(); defer { lock.unlock() }
        var items = try load()
        guard items.removeValue(forKey: account) != nil else { return }
        try store(items)
    }
}
