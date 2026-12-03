import Foundation

/// §26 ZP-67: the donation page behind the menu's 「후원…」 and `zonepad support`. zonepad is free; a donation is an
/// optional gift and changes nothing in the app (no check, no supporter-only feature, no reminder).
public enum ZonepadSupportConfig {
    /// The GitHub Sponsors page (§26.4: Sponsors for the menu, Ko-fi in README · site only); nil until the user
    /// sends the address: the menu item stays hidden and `zonepad support` answers `support link not set`.
    public static let donationURL: URL? = nil

    /// What `zonepad support` answers when no link is set.
    public static let notSetMessage = "support link not set"
}
