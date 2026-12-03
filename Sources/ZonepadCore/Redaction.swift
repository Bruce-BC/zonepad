import Foundation

/// Spec §21.2 · §21.4: what never leaves the Mac in a log line or a report file — the home folder (→ `~`), email
/// addresses and license keys (→ `<redacted>`). Pure text in, text out.
public enum Redaction {
    public static let placeholder = "<redacted>"

    static let emailPattern = #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#
    /// License keys (§18): `ZP-` / `ZP1-` followed by two or more groups of 4+ letters or digits (Polar-style
    /// `ZP-XXXX-XXXX-…`, base32 groups). Requirement IDs (`ZP-59`) and error codes (`ZE301`) do not match.
    static let licenseKeyPattern = #"\bZP1?-[A-Za-z0-9]{4,}(?:-[A-Za-z0-9]{4,})+\b"#

    /// Home path → `~`, emails and license keys → `<redacted>`. `home` empty or `/` leaves paths alone.
    public static func apply(_ text: String, home: String) -> String {
        var out = text
        let h = home.hasSuffix("/") ? String(home.dropLast()) : home
        if h.count > 1 {
            // the home folder itself, not a longer name that starts with it (`/Users/bob` in `/Users/bobby`)
            out = out.replacingOccurrences(of: NSRegularExpression.escapedPattern(for: h) + #"(?![A-Za-z0-9._-])"#,
                                           with: "~", options: .regularExpression)
        }
        out = out.replacingOccurrences(of: emailPattern, with: placeholder, options: .regularExpression)
        out = out.replacingOccurrences(of: licenseKeyPattern, with: placeholder, options: [.regularExpression, .caseInsensitive])
        return out
    }

    /// `config.toml` for a report (and the opt-in crash send, §21.9): every value under `[license]` (its sub-tables,
    /// `[ "license" ]`, `[[license]]`) and a root `license = {…}` / `license.x` / `"license".x` key is replaced whole by
    /// `"<redacted>"` — multi-line strings, multi-line arrays and inline tables included; keys, comments and other
    /// tables stay as written. Emails anywhere are redacted by `apply`, which the report runs after.
    public static func config(_ toml: String) -> String {
        var table: String? = nil  // first segment of the current table header; nil = root
        var scan = TOMLScan()
        var redacting = false  // dropping the continuation lines of a redacted value
        var out: [String] = []
        for raw in toml.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(raw)
            if scan.inValue {  // a continuation line of a multi-line value
                scan.feed(Substring(line))
                if !redacting { out.append(line) }
                if !scan.inValue { redacting = false }
                continue
            }
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("[") {
                table = headerFirstSegment(t)
                out.append(line)
                continue
            }
            guard !t.isEmpty, !t.hasPrefix("#"), let eq = equalsIndex(line) else { out.append(line); continue }
            let key = line[..<eq]
            let first = firstKeySegment(key)
            let secret = table == "license" || (table == nil && first == "license")
            scan.feed(line[line.index(after: eq)...])
            if secret {
                out.append(key.trimmingCharacters(in: .whitespaces) + " = \"\(placeholder)\"")
                redacting = scan.inValue
            } else {
                out.append(line)
            }
        }
        return out.joined(separator: "\n")
    }

    /// `[license.x]`, `[ "license" ]`, `[[license]]` → `license`.
    static func headerFirstSegment(_ header: String) -> String {
        var h = Substring(header)
        while h.first == "[" { h = h.dropFirst() }
        var name = ""
        var quote: Character?
        for ch in h {
            if let q = quote { if ch == q { quote = nil } else { name.append(ch) }; continue }
            if ch == "\"" || ch == "'" { quote = ch; continue }
            if ch == "." || ch == "]" { break }
            if ch != " " && ch != "\t" { name.append(ch) }
        }
        return name
    }

    /// The first dotted segment of a key, quotes removed (`"license".key` → `license`).
    static func firstKeySegment(_ key: Substring) -> String { headerFirstSegment(String(key)) }

    /// The `=` of `key = value`, outside quoted keys.
    static func equalsIndex(_ line: String) -> String.Index? {
        var quote: Character?
        for i in line.indices {
            let ch = line[i]
            if let q = quote { if ch == q { quote = nil }; continue }
            if ch == "\"" || ch == "'" { quote = ch } else if ch == "=" { return i }
        }
        return nil
    }
}

/// Just enough TOML lexing to know where a value ends: strings (basic, literal, multi-line), nested `[]` / `{}`,
/// comments.
struct TOMLScan {
    enum Str { case basic, literal, multiBasic, multiLiteral }
    var str: Str?
    var depth = 0
    var inValue: Bool { str == .multiBasic || str == .multiLiteral || depth > 0 }

    mutating func feed(_ text: Substring) {
        let chars = Array(text)
        var i = 0
        func at(_ k: Int, _ s: String) -> Bool {
            let p = Array(s)
            guard k + p.count <= chars.count else { return false }
            return Array(chars[k..<(k + p.count)]) == p
        }
        while i < chars.count {
            let ch = chars[i]
            switch str {
            case .basic:
                if ch == "\\" { i += 2; continue }
                if ch == "\"" { str = nil }
            case .literal:
                if ch == "'" { str = nil }
            case .multiBasic:
                if ch == "\\" { i += 2; continue }
                if at(i, "\"\"\"") { str = nil; i += 3; continue }
            case .multiLiteral:
                if at(i, "\'\'\'") { str = nil; i += 3; continue }
            case nil:
                if ch == "#" { i = chars.count; continue }
                if at(i, "\"\"\"") { str = .multiBasic; i += 3; continue }
                if at(i, "\'\'\'") { str = .multiLiteral; i += 3; continue }
                if ch == "\"" { str = .basic } else if ch == "'" { str = .literal }
                else if ch == "[" || ch == "{" { depth += 1 }
                else if ch == "]" || ch == "}" { depth = max(0, depth - 1) }
            }
            i += 1
        }
        if str == .basic || str == .literal { str = nil }  // single-line strings end with the line
    }
}
