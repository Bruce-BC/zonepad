import Foundation

/// spec §25.5 ZP-94: readers for the documented config files of other tools (skhd, AeroSpace, Karabiner-Elements,
/// Hammerspoon). Pure and forgiving: a line they cannot read is skipped, never an error. Only chords come out.
public enum ForeignHotkeys {
    /// Key names the other tools use → zonepad's keys (letters, digits and the names `PhysicalKey` knows pass through).
    static let keyAliases: [String: String] = [
        "backtick": "`", "grave_accent_and_tilde": "`", "spacebar": "space", "return_or_enter": "return",
        "enter": "return", "esc": "escape", "semicolon": ";", "equal_sign": "=", "equal": "=",
        "leftsquarebracket": "[", "rightsquarebracket": "]", "open_bracket": "[", "close_bracket": "]",
        "left_arrow": "left", "right_arrow": "right", "up_arrow": "up", "down_arrow": "down",
        "delete_or_backspace": "delete", "backspace": "delete",
    ]

    static func key(_ raw: String) -> PhysicalKey? {
        let n = raw.trimmingCharacters(in: .whitespaces).lowercased()
        if n.hasPrefix("0x"), let code = UInt16(n.dropFirst(2), radix: 16) { return PhysicalKey(code: code) }
        return PhysicalKey(name: keyAliases[n] ?? n)
    }

    /// One modifier word; `nil` = not a modifier (the word is the key, or unknown).
    static func modifiers(_ raw: String) -> Modifiers? {
        switch raw.trimmingCharacters(in: .whitespaces).lowercased() {
        case "alt", "opt", "option", "lalt", "ralt", "left_option", "right_option", "⌥": return .option
        case "cmd", "command", "lcmd", "rcmd", "left_command", "right_command", "⌘": return .command
        case "ctrl", "control", "lctrl", "rctrl", "left_control", "right_control", "⌃": return .control
        case "shift", "lshift", "rshift", "left_shift", "right_shift", "⇧": return .shift
        case "hyper": return [.command, .option, .control, .shift]
        case "meh": return [.option, .control, .shift]
        default: return nil
        }
    }

    /// Modifier words + a key → a chord with at least one modifier (zonepad's chords all have one).
    static func chord(_ mods: [String], _ key: String) -> KeyChord? {
        var m: Modifiers = []
        for word in mods {
            guard let x = modifiers(word) else { return nil }
            m.formUnion(x)
        }
        guard !m.isEmpty, let k = Self.key(key) else { return nil }
        return KeyChord(modifiers: m, key: k)
    }

    /// skhd: `alt - tab : cmd`, `alt + shift - h : …`, `mode < ctrl - x ; mode`, `alt - h [ "app" : … ]`.
    public static func skhd(_ text: String) -> [KeyChord] { let b = skhdBindings(text); return b.main + b.modal }

    /// skhd, split: `main` = always on (no mode, or the `default` mode) · `modal` = only inside another mode.
    public static func skhdBindings(_ text: String) -> (main: [KeyChord], modal: [KeyChord]) {
        var main: [KeyChord] = [], modal: [KeyChord] = []
        for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") || line.hasPrefix(".") || line.isEmpty { continue }
            if let colon = line.firstIndex(of: ":") { line = String(line[..<colon]) }
            for stop in ["[", ";", "->"] { if let r = line.range(of: stop) { line = String(line[..<r.lowerBound]) } }
            var modes: [String] = []
            if let lt = line.lastIndex(of: "<") {
                modes = line[..<lt].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                line = String(line[line.index(after: lt)...])
            }
            let parts = line.components(separatedBy: " - ")
            guard parts.count == 2 else { continue }
            let mods = parts[0].split(separator: "+").map(String.init)
            guard let c = chord(mods, parts[1]) else { continue }
            if modes.isEmpty || modes.contains("default") { main.append(c) } else { modal.append(c) }
        }
        return (main, modal)
    }

    /// AeroSpace: `alt-tab = 'workspace-back-and-forth'` under a `[mode.<name>.binding]` table.
    public static func aerospace(_ text: String) -> [KeyChord] { let b = aerospaceBindings(text); return b.main + b.modal }

    /// AeroSpace, split: `main` = `[mode.main.binding]` (always on) · `modal` = other modes (only inside them).
    public static func aerospaceBindings(_ text: String) -> (main: [KeyChord], modal: [KeyChord]) {
        var main: [KeyChord] = [], modal: [KeyChord] = []
        var table: String?
        for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") || line.isEmpty { continue }
            if line.hasPrefix("[") {
                let name = line.trimmingCharacters(in: CharacterSet(charactersIn: "[] "))
                table = name.hasPrefix("mode.") && name.hasSuffix(".binding") ? name : nil
                continue
            }
            guard let table, let eq = line.firstIndex(of: "=") else { continue }
            let key = line[..<eq].trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
            let words = key.split(separator: "-").map(String.init)
            guard words.count >= 2, let c = chord(Array(words.dropLast()), words[words.count - 1]) else { continue }
            if table == "mode.main.binding" { main.append(c) } else { modal.append(c) }
        }
        return (main, modal)
    }

    /// Hammerspoon: `hs.hotkey.bind({"cmd", "alt"}, "h", …)` / `hs.hotkey.new(…)` with literal modifiers and key; a
    /// variable in either place cannot be read and the line is skipped.
    public static func hammerspoon(_ text: String) -> [KeyChord] {
        let pattern = /hs\.hotkey\.(?:bind|new)\s*\(\s*\{([^}]*)\}\s*,\s*["']([^"']+)["']/
        var out: [KeyChord] = []
        for line in text.split(separator: "\n") where !line.trimmingCharacters(in: .whitespaces).hasPrefix("--") {
            for m in String(line).matches(of: pattern) {
                let mods = m.output.1.split(separator: ",").map {
                    $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                }.filter { !$0.isEmpty }
                if let c = chord(mods, String(m.output.2)) { out.append(c) }
            }
        }
        return out
    }

    /// Karabiner-Elements: the chords its complex rules catch (`from` key + mandatory modifiers) and the keys its
    /// simple modifications rewrite (`from.key_code`, as zonepad key or modifier names) — selected profile only.
    public static func karabiner(_ data: Data) -> (chords: [KeyChord], remapped: [String]) {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let profiles = root["profiles"] as? [[String: Any]] else { return ([], []) }
        let selected = profiles.filter { ($0["selected"] as? Bool) == true }
        var chords: [KeyChord] = [], remapped: [String] = []
        for p in selected.isEmpty ? profiles : selected {
            for s in p["simple_modifications"] as? [[String: Any]] ?? [] {
                if let from = s["from"] as? [String: Any], let code = from["key_code"] as? String { remapped.append(code) }
            }
            let rules = (p["complex_modifications"] as? [String: Any])?["rules"] as? [[String: Any]] ?? []
            for r in rules {
                for m in r["manipulators"] as? [[String: Any]] ?? [] {
                    guard let from = m["from"] as? [String: Any], let code = from["key_code"] as? String else { continue }
                    let mandatory = ((from["modifiers"] as? [String: Any])?["mandatory"] as? [String]) ?? []
                    if let c = chord(mandatory, code) { chords.append(c) } else if mandatory.isEmpty { remapped.append(code) }
                }
            }
        }
        return (chords, remapped)
    }

    /// Does a rewritten key (a Karabiner `key_code`) touch `chord` — its key, or one of its modifiers?
    static func remaps(_ code: String, _ chord: KeyChord) -> Bool {
        if let m = modifiers(code), !m.isDisjoint(with: chord.modifiers) { return true }
        if code == "caps_lock" { return false }  // usually made a hyper key: only a chord using it would change
        return key(code) == chord.key
    }
}

/// One clash: where it comes from (an app or a file name), its kind and risk, the chord and which zonepad binding it
/// hits (nil = not a chord clash), and what to do. Nothing else from the other tool is kept.
public struct ConflictFinding: Equatable, Sendable {
    public var source: String
    public var kind: ConflictKind
    public var risk: ConflictRisk
    public var chord: KeyChord?
    public var binding: String?
    public var advice: ConflictAdvice
    public init(source: String, kind: ConflictKind, risk: ConflictRisk, chord: KeyChord? = nil, binding: String? = nil,
                advice: ConflictAdvice) {
        self.source = source; self.kind = kind; self.risk = risk; self.chord = chord; self.binding = binding
        self.advice = advice
    }
}

/// What the scanner found on this Mac (Kit gathers it; this stays pure).
public struct ConflictInputs: Equatable, Sendable {
    public var running: [KnownConflict] = []
    /// Installed (in /Applications or ~/Applications) and not running.
    public var installed: [KnownConflict] = []
    /// Chords read from config files, by file (`ForeignConfigFile`); a file that does not exist is absent here.
    public var fileChords: [ForeignConfigFile: [KeyChord]] = [:]
    /// Chords a file binds only inside a mode (skhd `mode < …`, AeroSpace `[mode.<other>.binding]`): one step lower.
    public var modalFileChords: [ForeignConfigFile: [KeyChord]] = [:]
    /// Keys Karabiner rewrites (its simple modifications and modifier-less rules).
    public var remappedKeys: [String] = []
    public var systemShortcuts: [SystemShortcut] = []
    /// macOS 15+ edge-drag tiling (`com.apple.WindowManager`), on unless turned off.
    public var edgeTiling = false
    /// The window mode in effect (a saved mode over the config's); nil = the config's.
    public var windowMode: WindowMode?
    public init() {}
}

public enum ConflictCheck {
    /// The findings, highest risk first. `ours` = zonepad's global chords for `configuration`.
    public static func findings(configuration: ZonepadConfiguration, inputs: ConflictInputs) -> [ConflictFinding] {
        let ours = ShortcutAudit.globalBindings(configuration)
        func hits(_ chord: KeyChord) -> [String] { ours.filter { $0.1 == chord }.map(\.0) }
        var out: [ConflictFinding] = []
        // config files: the chords really bound — high while the tool that reads the file runs, medium when it is
        // installed only, info for a file left behind
        func state(_ file: ForeignConfigFile) -> ConflictRisk {
            let owners = KnownConflicts.all.filter { $0.configFiles.contains(file.name) }
            if owners.contains(where: inputs.running.contains) { return .high }
            return owners.contains(where: inputs.installed.contains) ? .medium : .info
        }
        for file in ForeignConfigFile.allCases {
            let risk = state(file)
            for chord in inputs.fileChords[file] ?? [] {
                for b in hits(chord) {
                    let advice: ConflictAdvice = risk != .high ? .notRunning : file == .karabiner ? .checkRemap : .changeChord
                    out.append(ConflictFinding(source: file.name, kind: file.kind, risk: risk, chord: chord, binding: b,
                                               advice: advice))
                }
            }
            // a mode's binding clashes only while that mode is on: high → medium, otherwise info
            let modalRisk: ConflictRisk = risk == .high ? .medium : .info
            for chord in inputs.modalFileChords[file] ?? [] where !(inputs.fileChords[file] ?? []).contains(chord) {
                for b in hits(chord) {
                    out.append(ConflictFinding(source: file.name, kind: file.kind, risk: modalRisk, chord: chord, binding: b,
                                               advice: risk == .high ? .modalOnly : .notRunning))
                }
            }
        }
        let remapRisk: ConflictRisk = state(.karabiner) == .high ? .medium : .info
        for code in Set(inputs.remappedKeys).sorted() {
            for (b, chord) in ours where ForeignHotkeys.remaps(code, chord) {
                out.append(ConflictFinding(source: ForeignConfigFile.karabiner.name, kind: .k2, risk: remapRisk, chord: chord,
                                           binding: b, advice: remapRisk == .medium ? .checkRemap : .notRunning))
            }
        }
        // running tools: their default chords unless their config file was read, then the tool itself
        for tool in inputs.running {
            let fileRead = tool.configFiles.contains { name in inputs.fileChords.keys.contains { $0.name == name } }
            var chordHit = false
            if !fileRead {
                for chord in tool.defaultChords {
                    for b in hits(chord) {
                        chordHit = true
                        out.append(ConflictFinding(source: tool.name, kind: .k1, risk: .high, chord: chord, binding: b,
                                                   advice: .changeChord))
                    }
                }
            }
            if tool.tilesByDefault {
                out.append(ConflictFinding(source: tool.name, kind: .k3, risk: .high, advice: .oneWindowTool))
            } else if !chordHit {
                let kind = tool.primaryKind
                out.append(ConflictFinding(source: tool.name, kind: kind, risk: .medium, advice: advice(for: kind)))
            }
        }
        for tool in inputs.installed {
            out.append(ConflictFinding(source: tool.name, kind: tool.primaryKind, risk: .info, advice: .installedOnly))
        }
        for s in inputs.systemShortcuts {
            for b in hits(s.chord) {
                out.append(ConflictFinding(source: "macOS shortcut #\(s.id)", kind: .k6, risk: .high, chord: s.chord,
                                           binding: b, advice: .systemShortcut))
            }
        }
        if inputs.edgeTiling, (inputs.windowMode ?? configuration.windowMode) == .magnet {
            out.append(ConflictFinding(source: "macOS window tiling", kind: .k3, risk: .medium, advice: .edgeTiling))
        }
        return out.enumerated().sorted { a, b in
            a.element.risk != b.element.risk ? a.element.risk < b.element.risk : a.offset < b.offset
        }.map(\.element)
    }

    static func advice(for kind: ConflictKind) -> ConflictAdvice {
        switch kind {
        case .k1: return .checkHotkeys  // a running tool whose chords zonepad cannot read
        case .k2: return .checkRemap
        case .k3: return .oneWindowTool
        case .k4: return .watchKeys
        case .k5: return .secureInput
        case .k6: return .systemShortcut
        }
    }

    /// `conflicts: 3 (high 2, medium 1, info 0)` — English (doctor, CLI, log).
    public static func summary(_ findings: [ConflictFinding]) -> String {
        let n = { (r: ConflictRisk) in findings.filter { $0.risk == r }.count }
        return "conflicts: \(findings.count) (high \(n(.high)), medium \(n(.medium)), info \(n(.info)))"
    }

    /// One English line per finding: `high   K1  AltTab  alt+tab (prefix) — <advice>`.
    public static func line(_ f: ConflictFinding) -> String {
        let chord = f.chord.map { " \($0.text)" + (f.binding.map { " (\($0))" } ?? "") } ?? ""
        let risk = f.risk.rawValue.padding(toLength: 6, withPad: " ", startingAt: 0)
        return "\(risk) \(f.kind.rawValue)  \(f.source)\(chord) — \(f.advice.text(f.source, in: .en))"
    }
}
