import Foundation
import ServiceManagement

/// "Start at login" via `SMAppService.mainApp`; changed only from the menu toggle, never automatically.
public enum LoginItem {
    public static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    /// Returns an error message on failure.
    public static func setEnabled(_ enabled: Bool) -> String? {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}
