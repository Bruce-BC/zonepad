import Foundation

/// §26 ZP-67: the donation page behind the menu's 「후원…」 and `zonepad support`. zonepad is free; a donation is an
/// optional gift and changes nothing in the app (no check, no supporter-only feature, no reminder).
public enum ZonepadSupportConfig {
    /// §26.6 (Task 6d): the links of the bundle's copy of the repository's `support.json` (`scripts/build-app.sh`
    /// copies it) — the one place they are edited. No copy (tests, `swift run`) or an empty value = that entry is
    /// hidden in the menu, the settings window's Support tab and the CLI.
    public static let shipped: (links: SupportLinks, problems: [String]) =
        SupportLinks.load(contentsOf: Bundle.main.url(forResource: "support", withExtension: "json"))

    /// A `support.json` file's links (wrong values dropped: never a broken link).
    public static func links(from url: URL?) -> SupportLinks { SupportLinks.load(contentsOf: url).links }

    /// The GitHub Sponsors page: 「Sponsor…」 and `zonepad support`; nil = hidden / `support link not set`.
    public static var donationURL: URL? { githubSponsorsURL }
    public static var githubSponsorsURL: URL? { shipped.links.githubSponsors }
    /// The Ko-fi page: 「Buy Me a Coffee…」 and `zonepad support ko-fi`; nil = hidden / `ko-fi link not set`.
    public static var koFiURL: URL? { shipped.links.koFi }

    /// What `zonepad support` answers when no link is set.
    public static let notSetMessage = "support link not set"
    public static let koFiNotSetMessage = "ko-fi link not set"
}
