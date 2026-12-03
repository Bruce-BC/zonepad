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

    /// `config.toml` for a report: every value under `[license]` (and its sub-tables) blanked to `"<redacted>"`;
    /// keys, comments and other tables stay. Emails anywhere are redacted by `apply`, which the report runs after.
    public static func config(_ toml: String) -> String {
        var inLicense = false
        var lines: [String] = []
        for raw in toml.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(raw)
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("[") {
                let name = t.trimmingCharacters(in: CharacterSet(charactersIn: "[] ")).split(separator: "]").first
                    .map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
                inLicense = name == "license" || name.hasPrefix("license.")
                lines.append(line)
                continue
            }
            if inLicense, !t.hasPrefix("#"), let eq = line.firstIndex(of: "=") {
                lines.append(line[..<eq].trimmingCharacters(in: .whitespaces) + " = \"\(placeholder)\"")
            } else if !inLicense, t.hasPrefix("license.") || t.hasPrefix("license "), let eq = line.firstIndex(of: "=") {
                // dotted key at the root: license.key = "…"
                lines.append(line[..<eq].trimmingCharacters(in: .whitespaces) + " = \"\(placeholder)\"")
            } else {
                lines.append(line)
            }
        }
        return lines.joined(separator: "\n")
    }
}
