import Foundation

/// spec §26.6 (Task 6d): the donation links, read from the one link file `support.json`
/// (`{"github_sponsors": "", "ko_fi": ""}`). The app bundle carries a copy (`scripts/build-app.sh`); the README badges
/// and the public repository's `FUNDING.yml` are written from the same file by `scripts/gen-support.sh`.
/// An empty value hides that entry everywhere; a value that is not that service's page is hidden too and named in
/// `problems` — never a broken link. A donation is an optional gift and changes nothing in the app.
public struct SupportLinks: Equatable, Sendable {
    /// `https://github.com/sponsors/<user>` — the menu's 「Sponsor…」 and `zonepad support`.
    public var githubSponsors: URL?
    /// `https://ko-fi.com/<user>` — 「Buy Me a Coffee…」 and `zonepad support ko-fi`.
    public var koFi: URL?

    public init(githubSponsors: URL? = nil, koFi: URL? = nil) {
        self.githubSponsors = githubSponsors; self.koFi = koFi
    }

    public var isEmpty: Bool { githubSponsors == nil && koFi == nil }
    /// The account names `FUNDING.yml` wants (`github:` · `ko_fi:`).
    public var githubSponsorsUser: String? { githubSponsors?.lastPathComponent }
    public var koFiUser: String? { koFi?.lastPathComponent }

    /// The keys of `support.json` (the site reads the same two).
    public static let githubSponsorsKey = "github_sponsors", koFiKey = "ko_fi"

    /// The page each key must point at: scheme, host and one path part (the account). Same rule as
    /// `scripts/gen-support.sh`.
    static var githubPattern: Regex<(Substring, Substring)> { /^https:\/\/github\.com\/sponsors\/([A-Za-z0-9][A-Za-z0-9-]{0,38})\/?$/ }
    static var koFiPattern: Regex<(Substring, Substring)> { /^https:\/\/ko-fi\.com\/([A-Za-z0-9_]{1,64})\/?$/ }

    /// Never throws: a broken file or a wrong value only hides links (and says why in `problems`).
    public static func parse(_ data: Data) -> (links: SupportLinks, problems: [String]) {
        guard let object = try? JSONSerialization.jsonObject(with: data), let dict = object as? [String: Any] else {
            return (SupportLinks(), ["support.json is not a JSON object"])
        }
        var problems: [String] = []
        func link(_ key: String, _ pattern: Regex<(Substring, Substring)>, _ base: String) -> URL? {
            guard let raw = dict[key] else { return nil }
            guard let raw = raw as? String else { problems.append("\(key) must be a string"); return nil }
            let s = normalised(raw)
            if s.isEmpty { return nil }
            guard let m = s.wholeMatch(of: pattern) else {
                problems.append("\(key) is not a \(base)<name> address: '\(raw)'")
                return nil
            }
            return URL(string: base + m.output.1)
        }
        let links = SupportLinks(githubSponsors: link(githubSponsorsKey, githubPattern, "https://github.com/sponsors/"),
                                 koFi: link(koFiKey, koFiPattern, "https://ko-fi.com/"))
        return (links, problems)
    }

    /// Task 6d fix round 1 (M2), the same as `scripts/gen-support.sh`: spaces trimmed, query and fragment dropped,
    /// scheme and host lower case, a leading `www.` dropped; the path (the account name) keeps its case.
    public static func normalised(_ value: String) -> String {
        var v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if let i = v.firstIndex(of: "#") { v = String(v[..<i]) }
        if let i = v.firstIndex(of: "?") { v = String(v[..<i]) }
        guard let sep = v.range(of: "://") else { return v }
        let scheme = v[..<sep.lowerBound].lowercased()
        let afterScheme = v[sep.upperBound...]
        let slash = afterScheme.firstIndex(of: "/") ?? afterScheme.endIndex
        var host = afterScheme[..<slash].lowercased()
        if host.hasPrefix("www.") { host = String(host.dropFirst(4)) }
        return scheme + "://" + host + afterScheme[slash...]
    }

    /// The file at `url`; nil or unreadable = no links (and no problem: a build without the file simply has none).
    public static func load(contentsOf url: URL?) -> (links: SupportLinks, problems: [String]) {
        guard let url, let data = try? Data(contentsOf: url) else { return (SupportLinks(), []) }
        return parse(data)
    }
}
