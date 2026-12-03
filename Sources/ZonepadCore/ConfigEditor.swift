import Foundation

/// spec §24.2 ZP-86: the settings window's line-preserving `config.toml` edits — pure text in, text out.
/// Only the line of the key that changed is touched: comments, blank lines, key order and keys zonepad does not know
/// stay as they are. A new key goes to the end of its table (the table is appended when missing); a key reset to its
/// default loses its line. `edit` validates the result with the app's own parser and keeps the original on an error.
public enum ConfigEditor {
    /// One change to the text.
    public enum Operation: Equatable, Sendable {
        /// `key = literal` in `table` (nil = the root, before the first table header); `literal` is TOML text.
        case set(table: String?, key: String, literal: String)
        /// The key's line (all its lines, for a multi-line array) goes.
        case remove(table: String?, key: String)
        /// The whole `[table]` section (header, keys and the comments between them) goes, e.g. `[presets.z]`.
        case removeTable(String)
    }

    /// Applies `operations` in order, then `validate`s the result; a validation error leaves `text` untouched
    /// (the caller writes nothing) and is returned as is.
    public static func edit(_ text: String, _ operations: [Operation],
                            validate: (String) throws(ConfigError) -> Void) -> Result<String, ConfigError> {
        var out = text
        for op in operations {
            switch op {
            case .set(let table, let key, let literal): out = set(out, table: table, key: key, literal: literal)
            case .remove(let table, let key): out = remove(out, table: table, key: key)
            case .removeTable(let table): out = removeTable(out, table: table)
            }
        }
        do { try validate(out) } catch { return .failure(error) }
        return .success(out)
    }

    /// The literal text of `key` in `table` as written (multi-line values joined), nil when the key is not set.
    public static func value(in text: String, table: String?, key: String) -> String? {
        let doc = Document(text)
        guard let e = doc.entry(table: table, key: key) else { return nil }
        return e.literal
    }

    /// Whether `[table]` has a header in the text.
    public static func hasTable(_ text: String, _ table: String) -> Bool {
        Document(text).statements.contains { if case .header(let name, _) = $0.kind { return name == table }; return false }
    }

    public static func set(_ text: String, table: String?, key: String, literal: String) -> String {
        var doc = Document(text)
        if let e = doc.entry(table: table, key: key) {
            // keep the key's own spelling and spacing and the comment after the value
            let line = e.head + literal + e.trailing
            doc.lines.replaceSubrange(e.lines, with: [line])
            return doc.text
        }
        let line = "\(key) = \(literal)"
        guard let table else {
            // root: after the last root key, else before the blank lines above the first header
            let firstHeader = doc.statements.first { if case .header = $0.kind { return true }; return false }?.lines.lowerBound
            if let last = doc.statements.last(where: { $0.table == nil && $0.isEntry && $0.lines.lowerBound < (firstHeader ?? Int.max) }) {
                doc.lines.insert(line, at: last.lines.upperBound + 1)
            } else if let h = firstHeader {
                var at = h
                while at > 0, doc.lines[at - 1].trimmingCharacters(in: .whitespaces).isEmpty { at -= 1 }
                doc.lines.insert(line, at: at)
                if at == h { doc.lines.insert("", at: at + 1) }
            } else {
                doc.appendLines([line])
            }
            return doc.text
        }
        guard let header = doc.header(table) else {
            doc.appendLines((doc.isBlank ? [] : [""]) + ["[\(table)]", line])
            return doc.text
        }
        let last = doc.statements.last { $0.table == table && $0.isEntry && $0.lines.lowerBound > header.lines.lowerBound }
        doc.lines.insert(line, at: (last?.lines.upperBound ?? header.lines.upperBound) + 1)
        return doc.text
    }

    public static func remove(_ text: String, table: String?, key: String) -> String {
        var doc = Document(text)
        guard let e = doc.entry(table: table, key: key) else { return text }
        doc.lines.removeSubrange(e.lines)
        return doc.text
    }

    public static func removeTable(_ text: String, table: String) -> String {
        var doc = Document(text)
        guard let header = doc.header(table) else { return text }
        let start = header.lines.lowerBound
        // up to the next header, keeping the blank lines and comments just above it (they belong to it)
        var end = doc.lines.count
        if let next = doc.statements.first(where: { if case .header = $0.kind { return $0.lines.lowerBound > start }; return false }) {
            end = next.lines.lowerBound
            while end - 1 > start {
                let t = doc.lines[end - 1].trimmingCharacters(in: .whitespaces)
                guard t.isEmpty || t.hasPrefix("#") else { break }
                end -= 1
            }
        } else {
            while end - 1 > start, doc.lines[end - 1].trimmingCharacters(in: .whitespaces).isEmpty { end -= 1 }
        }
        // one blank line above the removed section goes with it
        var from = start
        if from > 0, doc.lines[from - 1].trimmingCharacters(in: .whitespaces).isEmpty { from -= 1 }
        doc.lines.removeSubrange(from..<end)
        return doc.text
    }

    // MARK: - TOML literals

    /// A TOML basic string.
    public static func string(_ s: String) -> String {
        var out = "\""
        for ch in s.unicodeScalars {
            switch ch {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\t": out += "\\t"
            case "\r": out += "\\r"
            default:
                if ch.value < 0x20 || ch.value == 0x7F {
                    let hex = String(ch.value, radix: 16, uppercase: true)
                    out += "\\u" + String(repeating: "0", count: max(0, 4 - hex.count)) + hex
                } else { out.unicodeScalars.append(ch) }
            }
        }
        return out + "\""
    }

    /// A number as TOML writes it: integers without a point, others rounded to 4 decimals (no float noise).
    public static func number(_ v: Double) -> String {
        let r = (v * 10_000).rounded() / 10_000
        if r == r.rounded(), abs(r) < 1e15 { return String(Int(r)) }
        return String(r)
    }

    /// `[a, b]` of literals.
    public static func array(_ literals: [String]) -> String { "[" + literals.joined(separator: ", ") + "]" }

    /// `{ "k" = v, … }` of literals, keys sorted.
    public static func inlineTable(_ pairs: [String: String]) -> String {
        guard !pairs.isEmpty else { return "{}" }
        return "{ " + pairs.sorted { $0.key < $1.key }.map { "\(string($0.key)) = \($0.value)" }.joined(separator: ", ") + " }"
    }
}

// MARK: - a line-level view of a TOML document

/// Statements (headers and key / value entries, with the lines they span) of TOML text. Not a TOML parser: only
/// what line edits need — strings, multi-line strings, arrays and inline tables are skipped as values.
private struct Document {
    struct Statement {
        enum Kind { case header(String, isArray: Bool), entry(key: String) }
        var kind: Kind
        /// The table the statement is in (for a header: the table it opens); nil = root.
        var table: String?
        var lines: ClosedRange<Int>
        /// Text up to the value (`key = `), the value, the text after it on its last line (spaces, comment).
        var head = ""
        var literal = ""
        var trailing = ""
        var isEntry: Bool { if case .entry = kind { return true }; return false }
    }

    var lines: [String]
    var statements: [Statement] = []
    /// A byte order mark in front of the text (kept in front of the result).
    private var bom = ""
    /// The file's line ending: `\r\n` when it has one (the result uses it throughout), else `\n`.
    private var newline = "\n"

    init(_ text: String) {
        var body = text
        if body.unicodeScalars.first == "\u{FEFF}" { bom = "\u{FEFF}"; body.unicodeScalars.removeFirst() }
        // "\r\n" is one Character in Swift: split on the normalised text, write the file's own ending back
        if body.contains("\r\n") { newline = "\r\n"; body = body.replacingOccurrences(of: "\r\n", with: "\n") }
        lines = body.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if lines.last == "" { lines.removeLast() }  // the final newline comes back in `text`
        scan()
    }

    var text: String {
        guard !lines.isEmpty else { return bom }
        let joined = lines.joined(separator: "\n") + "\n"  // a multi-line value holds "\n" inside one element
        return bom + (newline == "\n" ? joined : joined.replacingOccurrences(of: "\n", with: newline))
    }

    var isBlank: Bool { lines.allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty } }

    mutating func appendLines(_ new: [String]) { lines += new }

    func header(_ table: String) -> Statement? {
        statements.first { if case .header(let n, false) = $0.kind { return n == table }; return false }
    }

    /// `key` in `table`, also written as a dotted key (`overlay.dim = …` at the root, `dim` in `[overlay]`).
    func entry(table: String?, key: String) -> Statement? {
        let target = (table.map { $0 + "." } ?? "") + key
        return statements.first {
            guard case .entry(let k) = $0.kind else { return false }
            return (($0.table.map { $0 + "." }) ?? "") + k == target
        }
    }

    private mutating func scan() {
        var table: String? = nil
        var i = 0
        while i < lines.count {
            let line = lines[i]
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty || t.hasPrefix("#") { i += 1; continue }
            if t.hasPrefix("[") {
                let isArray = t.hasPrefix("[[")
                let open = isArray ? 2 : 1
                let body = t.dropFirst(open)
                let close = body.firstIndex(of: "]") ?? body.endIndex
                let name = Self.normalize(String(body[..<close]))
                table = isArray ? "[[\(name)]]" : name
                statements.append(Statement(kind: .header(name, isArray: isArray), table: table, lines: i...i))
                i += 1
                continue
            }
            guard let eq = Self.equalsIndex(in: line) else { i += 1; continue }
            let key = Self.normalize(String(line[..<eq]))
            var head = String(line[...eq])
            var rest = line[line.index(after: eq)...]
            let spaces = rest.prefix { $0 == " " || $0 == "\t" }
            head += spaces
            rest = rest.dropFirst(spaces.count)
            // the value may continue over lines (arrays, inline tables, multi-line strings)
            var scanner = ValueScanner()
            var endLine = i
            var valueText = ""
            var current = String(rest)
            while true {
                if let end = scanner.feed(current) {
                    valueText += String(current[..<end])
                    let trailing = String(current[end...])
                    statements.append(Statement(kind: .entry(key: key), table: table, lines: i...endLine,
                                                head: head, literal: valueText, trailing: trailing))
                    break
                }
                valueText += current + "\n"
                endLine += 1
                guard endLine < lines.count else {
                    statements.append(Statement(kind: .entry(key: key), table: table, lines: i...(lines.count - 1),
                                                head: head, literal: valueText, trailing: ""))
                    break
                }
                current = lines[endLine]
            }
            i = endLine + 1
        }
    }

    /// The `=` of a key line, outside a quoted key.
    private static func equalsIndex(in line: String) -> String.Index? {
        var quote: Character? = nil
        for idx in line.indices {
            let c = line[idx]
            if let q = quote { if c == q { quote = nil }; continue }
            if c == "\"" || c == "'" { quote = c; continue }
            if c == "=" { return idx }
            if c == "#" { return nil }
        }
        return nil
    }

    /// `a . "b"` → `a.b` (spaces around dots and simple quotes dropped).
    private static func normalize(_ raw: String) -> String {
        raw.split(separator: ".", omittingEmptySubsequences: false).map {
            var p = $0.trimmingCharacters(in: .whitespaces)
            if p.count >= 2, let f = p.first, (f == "\"" || f == "'"), p.last == f { p = String(p.dropFirst().dropLast()) }
            return p
        }.joined(separator: ".")
    }
}

/// Finds where a TOML value ends, line by line: strings (basic, literal, multi-line), arrays and inline tables nest.
private struct ValueScanner {
    private enum Str { case basic, literal, multiBasic, multiLiteral }
    private var depth = 0
    private var str: Str? = nil
    private var started = false

    /// The index in `line` just after the value, or nil when it continues on the next line.
    mutating func feed(_ line: String) -> String.Index? {
        var i = line.startIndex
        func at(_ s: String) -> Bool { line[i...].hasPrefix(s) }
        while i < line.endIndex {
            let c = line[i]
            if let s = str {
                switch s {
                case .basic:
                    if c == "\\" { i = line.index(i, offsetBy: 2, limitedBy: line.endIndex) ?? line.endIndex; continue }
                    if c == "\"" { str = nil }
                case .literal:
                    if c == "'" { str = nil }
                case .multiBasic:
                    if c == "\\" { i = line.index(i, offsetBy: 2, limitedBy: line.endIndex) ?? line.endIndex; continue }
                    if at("\"\"\"") { str = nil; i = line.index(i, offsetBy: 3); if depth == 0 { return end(line, i) }; continue }
                case .multiLiteral:
                    if at("'''") { str = nil; i = line.index(i, offsetBy: 3); if depth == 0 { return end(line, i) }; continue }
                }
                i = line.index(after: i)
                if str == nil && depth == 0 && started { return end(line, i) }
                continue
            }
            switch c {
            case "#":
                // a comment ends the line; a value already complete ends before it
                if depth == 0 && started { return trimmedEnd(line, i) }
                return nil
            case "\"":
                started = true
                if at("\"\"\"") { str = .multiBasic; i = line.index(i, offsetBy: 3); continue }
                str = .basic
            case "'":
                started = true
                if at("'''") { str = .multiLiteral; i = line.index(i, offsetBy: 3); continue }
                str = .literal
            case "[", "{": depth += 1; started = true
            case "]", "}":
                depth -= 1
                if depth == 0 { return end(line, line.index(after: i)) }
            case " ", "\t":
                if depth == 0 && started { return trimmedEnd(line, i) }
            default:
                started = true
            }
            i = line.index(after: i)
        }
        if str != nil || depth > 0 { return nil }
        return line.endIndex
    }

    private func end(_ line: String, _ i: String.Index) -> String.Index { i }

    /// A bare value (number, bool) ends at its last non-space character before `i`.
    private func trimmedEnd(_ line: String, _ i: String.Index) -> String.Index {
        var j = i
        while j > line.startIndex {
            let p = line.index(before: j)
            if line[p] == " " || line[p] == "\t" { j = p } else { break }
        }
        return j
    }
}
