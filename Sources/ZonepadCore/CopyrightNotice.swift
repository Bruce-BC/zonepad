import Foundation

/// spec §29 (ZP-106): the copyright holder, address and first year — one source, `support.json`'s `copyright` object
/// (`scripts/gen-support.sh` writes the README block from it). `zonepad` is the same values as a constant; a test keeps
/// it equal to the file. The year of a line is an input (`buildYear`), so tests do not depend on the clock. The line is
/// English in every UI language (§24.5), and no e-mail address appears anywhere.
public struct CopyrightNotice: Equatable, Sendable {
    public var holder: String
    /// `https://github.com/<account>`.
    public var url: String
    public var since: Int

    public init(holder: String, url: String, since: Int) { self.holder = holder; self.url = url; self.since = since }

    public static let zonepad = CopyrightNotice(holder: "Bruce Kang", url: "https://github.com/Bruce-BC", since: 2026)

    /// `2026` in the first year, `2026–YYYY` (en dash) in a later one; a clock before `since` never shows a backwards range.
    public func years(buildYear: Int) -> String {
        buildYear > since ? "\(since)–\(buildYear)" : "\(since)"
    }
    /// README · LICENSE: `Copyright © 2026 Bruce Kang (https://github.com/Bruce-BC). All rights reserved.`
    public func longLine(buildYear: Int) -> String { "Copyright © \(years(buildYear: buildYear)) \(holder) (\(url)). All rights reserved." }
    /// Info.plist `NSHumanReadableCopyright`: the long line without the address.
    public func plistLine(buildYear: Int) -> String { "Copyright © \(years(buildYear: buildYear)) \(holder). All rights reserved." }
    /// Narrow places (About, `--version`): `© 2026 Bruce Kang`.
    public func shortLine(buildYear: Int) -> String { "© \(years(buildYear: buildYear)) \(holder)" }
    /// The address without its scheme, as About shows the link.
    public var linkText: String { url.replacingOccurrences(of: "https://", with: "") }

    static var githubPattern: Regex<Substring> { /^https:\/\/github\.com\/[A-Za-z0-9][A-Za-z0-9-]{0,38}$/ }

    /// The `copyright` object of a `support.json`; nil when it is missing or breaks a rule `scripts/gen-support.sh` enforces
    /// (non-empty holder without `@`, a github.com account address, an integer first year).
    public static func parse(_ data: Data) -> CopyrightNotice? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let c = object["copyright"] as? [String: Any],
              let holder = c["holder"] as? String, let url = c["url"] as? String, let since = c["since"] as? Int,
              !holder.trimmingCharacters(in: .whitespaces).isEmpty, !holder.contains("@"),
              url.wholeMatch(of: githubPattern) != nil, since >= 1970, since <= 9999 else { return nil }
        return CopyrightNotice(holder: holder, url: url, since: since)
    }
}
