import CryptoKit
import Foundation
import IOKit

/// §18.10 device id: hex SHA-256 of `IOPlatformUUID + salt` — the same seat after a reinstall, and the raw hardware
/// UUID never leaves the Mac. A light, forgeable binding for honest users. Without a platform UUID, a random UUID
/// kept in the Keychain stands in for it.
public enum DeviceIdentity {
    public static let defaultSalt = "dev.zonepad.device.v1"
    /// Keychain account of the fallback UUID (service `dev.zonepad.license`).
    public static let fallbackAccount = "device"

    public static func current(salt: String = defaultSalt) -> String {
        current(salt: salt, platformUUID: platformUUID, store: KeychainStore())
    }

    public static func current(salt: String, platformUUID: () -> String?, store: SecretStore) -> String {
        if let uuid = platformUUID(), !uuid.isEmpty { return hash(uuid, salt: salt) }
        if let data = try? store.read(fallbackAccount), let kept = String(data: data, encoding: .utf8), !kept.isEmpty {
            return hash(kept, salt: salt)
        }
        let fresh = UUID().uuidString
        try? store.write(Data(fresh.utf8), account: fallbackAccount)
        return hash(fresh, salt: salt)
    }

    public static func hash(_ uuid: String, salt: String) -> String {
        SHA256.hash(data: Data((uuid + salt).utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// `IOPlatformExpertDevice`'s `IOPlatformUUID`; nil when IOKit does not give one.
    public static func platformUUID() -> String? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        let value = IORegistryEntryCreateCFProperty(service, kIOPlatformUUIDKey as CFString, kCFAllocatorDefault, 0)
        return value?.takeRetainedValue() as? String
    }

    /// The activation's name in the customer portal (§18.10): `<Mac model> · <first 6 of the hash>`.
    public static func label(model: String?, deviceID: String) -> String {
        "\(model ?? "Mac") · \(deviceID.prefix(6))"
    }

    /// `hw.model`, e.g. `Mac15,3`.
    public static func model() -> String? {
        var size = 0
        guard sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname("hw.model", &bytes, &size, nil, 0) == 0 else { return nil }
        return String(cString: bytes)
    }
}
