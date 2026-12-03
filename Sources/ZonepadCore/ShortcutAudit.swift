import Foundation

public struct SystemShortcut: Equatable, Sendable {
    public var id: Int
    public var chord: KeyChord
    public init(id: Int, chord: KeyChord) { self.id = id; self.chord = chord }

    private static func int(_ any: Any?) -> Int? {
        // exact conversions only: a fractional, non-finite or out-of-range number is not a key code
        switch any {
        case let i as Int: return i
        case let d as Double: return d.isFinite ? Int(exactly: d) : nil
        case let s as String: return Int(s)
        default: return nil
        }
    }

    private static func enabled(_ any: Any?) -> Bool {
        switch any {
        case let b as Bool: return b
        default: return (int(any) ?? 0) != 0
        }
    }

    /// Input shape: `AppleSymbolicHotKeys` from `com.apple.symbolichotkeys`.
    public static func parse(symbolicHotKeys: [String: Any]) -> [SystemShortcut] {
        var result: [SystemShortcut] = []
        for (key, raw) in symbolicHotKeys {
            guard let id = Int(key), let entry = raw as? [String: Any], enabled(entry["enabled"]),
                  let value = entry["value"] as? [String: Any],
                  let params = value["parameters"] as? [Any], params.count >= 3,
                  let code = int(params[1]), let flags = int(params[2]),
                  code != 65535, code >= 0, code <= Int(UInt16.max), flags >= 0
            else { continue }
            let chord = KeyChord(
                modifiers: Modifiers(cocoaFlags: UInt(flags)), key: PhysicalKey(code: UInt16(code)))
            result.append(SystemShortcut(id: id, chord: chord))
        }
        return result.sorted { $0.id < $1.id }
    }
}

public struct ShortcutConflict: Equatable, Sendable {
    public var binding: String
    public var chord: KeyChord
    public var with: String
    public init(binding: String, chord: KeyChord, with: String) {
        self.binding = binding; self.chord = chord; self.with = with
    }
}

public enum ShortcutAudit {
    /// The global chords zonepad takes from every app, by config name.
    static func globalBindings(_ configuration: ZonepadConfiguration) -> [(String, KeyChord)] {
        var bindings: [(String, KeyChord)] = [("prefix", configuration.prefix)]
        for d in Direction.allCases {
            if let c = configuration.focus[d] { bindings.append(("focus.\(d.rawValue)", c)) }
        }
        bindings.append(("focus_control.prefix", configuration.focusControlPrefix))  // §17.3
        if let cycle = configuration.keys.modeCycle { bindings.append(("keys.mode_cycle", cycle)) }  // §23.1
        return bindings
    }

    /// §20.1: global chords of alt (optionally with shift) and a letter — on macOS those keys type special characters
    /// (alt+h = ˙, alt+j = ∆, alt+k = ˚, alt+l = ¬ — the default focus chords, §20.3), which zonepad then swallows. ctrl or cmd in the chord types nothing.
    public static func specialCharacterChords(configuration: ZonepadConfiguration) -> [(binding: String, chord: KeyChord)] {
        globalBindings(configuration).filter { _, chord in
            chord.modifiers.contains(.option) && chord.modifiers.isSubset(of: [.option, .shift])
                && chord.key.name.count == 1 && chord.key.name.first?.isLetter == true
        }.map { (binding: $0.0, chord: $0.1) }
    }

    public static func conflicts(configuration: ZonepadConfiguration, system: [SystemShortcut]) -> [ShortcutConflict] {
        let bindings = globalBindings(configuration)
        var result: [ShortcutConflict] = []
        for (i, (name, chord)) in bindings.enumerated() {
            if configuration.reserved.contains(chord) {
                result.append(ShortcutConflict(binding: name, chord: chord, with: "reserved"))
            }
            for s in system where s.chord == chord {
                result.append(ShortcutConflict(binding: name, chord: chord, with: "macOS #\(s.id)"))
            }
            // every pair once: prefix vs focus and focus vs focus (e.g. west == east)
            for (other, oc) in bindings.dropFirst(i + 1) where oc == chord {
                result.append(ShortcutConflict(binding: name, chord: chord, with: other))
            }
        }
        return result
    }
}
