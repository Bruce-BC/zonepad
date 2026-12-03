import Foundation
public struct PhysicalKey: Hashable, Codable, Sendable {
    public let code: UInt16
    public init(code: UInt16) { self.code = code }

    private static let table: [(String, UInt16)] = [
        ("a", 0), ("s", 1), ("d", 2), ("f", 3), ("h", 4), ("g", 5), ("z", 6), ("x", 7), ("c", 8), ("v", 9),
        ("b", 11), ("q", 12), ("w", 13), ("e", 14), ("r", 15), ("y", 16), ("t", 17),
        ("o", 31), ("u", 32), ("i", 34), ("p", 35), ("l", 37), ("j", 38), ("k", 40), ("n", 45), ("m", 46),
        ("1", 18), ("2", 19), ("3", 20), ("4", 21), ("5", 23), ("6", 22), ("7", 26), ("8", 28), ("9", 25), ("0", 29),
        ("tab", 48), ("space", 49), ("escape", 53), ("return", 36), ("delete", 51), (";", 41), ("`", 50), ("=", 24),
        ("[", 33), ("]", 30), ("keypadenter", 76),
        ("left", 123), ("right", 124), ("down", 125), ("up", 126),
    ]
    private static let byName: [String: UInt16] = {
        var m = Dictionary(uniqueKeysWithValues: table)
        m["esc"] = 53; m["enter"] = 36; m["backspace"] = 51; m["grave"] = 50; m["equal"] = 24
        m["leftbracket"] = 33; m["rightbracket"] = 30
        return m
    }()
    private static let byCode: [UInt16: String] = Dictionary(uniqueKeysWithValues: table.map { ($0.1, $0.0) })

    public init?(name: String) {
        guard let c = Self.byName[name.lowercased()] else { return nil }
        self.code = c
    }

    public var name: String { Self.byCode[code] ?? "key\(code)" }

    public static let tab = PhysicalKey(code: 48)
    public static let escape = PhysicalKey(code: 53)
    public static let delete = PhysicalKey(code: 51)
    public static let returnKey = PhysicalKey(code: 36)
    /// Keypad Enter (kVK_ANSI_KeypadEnter; fn+return on a laptop): return everywhere in a session (§16.25 ZP-104).
    public static let keypadEnter = PhysicalKey(code: 76)
    public static let space = PhysicalKey(code: 49)
    public static let semicolon = PhysicalKey(code: 41)
    /// The `` ` `` key left of 1 (kVK_ANSI_Grave): starts the favourites cycle on the monitor numbers (§16.14).
    public static let grave = PhysicalKey(code: 50)
    /// The `=` key (kVK_ANSI_Equal): the split editor's right-hand alias on the preset screen (§20.1).
    public static let equal = PhysicalKey(code: 24)
    /// `[` / `]` (kVK_ANSI_LeftBracket / RightBracket): the split editor's narrow / widen aliases (§20.1).
    public static let leftBracket = PhysicalKey(code: 33)
    public static let rightBracket = PhysicalKey(code: 30)
    public static let digit0 = PhysicalKey(code: 29)
    public static let digit1 = PhysicalKey(code: 18)
    public static let digit2 = PhysicalKey(code: 19)
    public static let digit3 = PhysicalKey(code: 20)
    public static let digit4 = PhysicalKey(code: 21)
    public static let digit5 = PhysicalKey(code: 23)
    public static let digit6 = PhysicalKey(code: 22)
    public static let digit7 = PhysicalKey(code: 26)
    public static let digit8 = PhysicalKey(code: 28)
    public static let digit9 = PhysicalKey(code: 25)
    public static let a = PhysicalKey(code: 0), b = PhysicalKey(code: 11), c = PhysicalKey(code: 8)
    public static let d = PhysicalKey(code: 2), e = PhysicalKey(code: 14), f = PhysicalKey(code: 3)
    public static let g = PhysicalKey(code: 5), h = PhysicalKey(code: 4), i = PhysicalKey(code: 34)
    public static let j = PhysicalKey(code: 38), k = PhysicalKey(code: 40), l = PhysicalKey(code: 37)
    public static let m = PhysicalKey(code: 46), n = PhysicalKey(code: 45), o = PhysicalKey(code: 31)
    public static let p = PhysicalKey(code: 35), q = PhysicalKey(code: 12), r = PhysicalKey(code: 15)
    public static let s = PhysicalKey(code: 1), t = PhysicalKey(code: 17), u = PhysicalKey(code: 32)
    public static let v = PhysicalKey(code: 9), w = PhysicalKey(code: 13), x = PhysicalKey(code: 7)
    public static let y = PhysicalKey(code: 16), z = PhysicalKey(code: 6)
    public static let left = PhysicalKey(code: 123), right = PhysicalKey(code: 124)
    public static let down = PhysicalKey(code: 125), up = PhysicalKey(code: 126)
}

public struct Modifiers: OptionSet, Hashable, Codable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let shift = Modifiers(rawValue: 1)
    public static let control = Modifiers(rawValue: 2)
    public static let option = Modifiers(rawValue: 4)
    public static let command = Modifiers(rawValue: 8)

    /// From NSEvent.ModifierFlags / CGEventFlags raw bits.
    public init(cocoaFlags: UInt) {
        var m: Modifiers = []
        if cocoaFlags & 0x20000 != 0 { m.insert(.shift) }
        if cocoaFlags & 0x40000 != 0 { m.insert(.control) }
        if cocoaFlags & 0x80000 != 0 { m.insert(.option) }
        if cocoaFlags & 0x100000 != 0 { m.insert(.command) }
        self = m
    }
}

public struct ConfigError: Error, Equatable {
    public var line: Int?
    public var message: String
    /// §21.1: ZE401 TOML syntax · ZE402 a value (range, format; the default) · ZE403 a key conflict.
    public var code: ErrorCode
    public init(line: Int? = nil, message: String, code: ErrorCode = .ze402) {
        self.line = line; self.message = message; self.code = code
    }
}

public struct KeyChord: Hashable, Codable, Sendable {
    public let modifiers: Modifiers
    public let key: PhysicalKey
    public init(modifiers: Modifiers, key: PhysicalKey) { self.modifiers = modifiers; self.key = key }

    /// v1 grammar: one or more modifiers plus a key, joined by "+".
    public static func parse(_ text: String) throws(ConfigError) -> KeyChord {
        // split on "+" but keep a literal trailing "+" impossible: "+" is not a v1 key name
        let parts = text.split(separator: "+", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespaces).lowercased()
        }
        guard parts.count >= 2 else {
            throw ConfigError(message: "chord '\(text)' needs a modifier (modifier+key)")
        }
        var mods: Modifiers = []
        for p in parts.dropLast() {
            switch p {
            case "ctrl", "control": mods.insert(.control)
            case "alt", "opt", "option": mods.insert(.option)
            case "cmd", "command": mods.insert(.command)
            case "shift": mods.insert(.shift)
            default: throw ConfigError(message: "unknown modifier '\(p)' in chord '\(text)'")
            }
        }
        guard let key = PhysicalKey(name: parts[parts.count - 1]) else {
            throw ConfigError(message: "unknown key '\(parts[parts.count - 1])' in chord '\(text)'")
        }
        return KeyChord(modifiers: mods, key: key)
    }

    public var text: String {
        var s: [String] = []
        if modifiers.contains(.control) { s.append("ctrl") }
        if modifiers.contains(.option) { s.append("alt") }
        if modifiers.contains(.shift) { s.append("shift") }
        if modifiers.contains(.command) { s.append("cmd") }
        s.append(key.name)
        return s.joined(separator: "+")
    }
}

extension PresetKey {
    public var physicalKey: PhysicalKey {
        switch self {
        case .one: .digit1
        case .two: .digit2
        case .three: .digit3
        case .q: .q
        case .w: .w
        case .e: .e
        case .a: .a
        case .s: .s
        case .d: .d
        case .z: .z
        case .x: .x
        case .c: .c
        }
    }

    public init?(physicalKey: PhysicalKey) {
        guard let k = PresetKey.allCases.first(where: { $0.physicalKey == physicalKey }) else { return nil }
        self = k
    }
}

private let digitKeys: [PhysicalKey] = [
    .digit0, .digit1, .digit2, .digit3, .digit4, .digit5, .digit6, .digit7, .digit8, .digit9,
]

/// Digits 1-9 only; 0 is not a zone.
public func zoneNumber(for key: PhysicalKey) -> Int? {
    guard let i = digitKeys.firstIndex(of: key), i >= 1 else { return nil }
    return i
}

/// Digits 0-9; 0 means the current monitor.
public func monitorNumber(for key: PhysicalKey) -> Int? { digitKeys.firstIndex(of: key) }

public enum Direction: String, CaseIterable, Codable, Sendable { case west, south, north, east }
public enum AnimationMode: String, Codable, Sendable { case ghost, live, none }

/// Window hint labels (§16.4, §17.6): the keys of `[focus_control] labels`, assigned front-to-back. The
/// static API describes the default list `12345qwertasdfgzxcvb`; the machine uses the configured list.
public enum HintLabels {
    public static let defaultText = "12345qwertasdfgzxcvb"
    public static let maxCount = 20
    public static let keys: [PhysicalKey] = defaultText.map { PhysicalKey(name: String($0))! }

    public static func index(of key: PhysicalKey) -> Int? { keys.firstIndex(of: key) }

    /// The label drawn for hint `index`; "" outside `keys`.
    public static func text(at index: Int) -> String {
        keys.indices.contains(index) ? keys[index].name : ""
    }

    /// `text` → one key per character (case-insensitive), 1–`maxCount` distinct keys; the error says why not.
    public static func parse(_ text: String) throws(ConfigError) -> [PhysicalKey] {
        guard !text.isEmpty else { throw ConfigError(message: "must not be empty") }
        guard text.count <= maxCount else { throw ConfigError(message: "has \(text.count) keys, at most \(maxCount)") }
        var out: [PhysicalKey] = []
        for ch in text {
            guard let key = PhysicalKey(name: String(ch)) else { throw ConfigError(message: "'\(ch)' is not a key zonepad knows") }
            guard !out.contains(key) else { throw ConfigError(message: "'\(ch)' appears twice") }
            out.append(key)
        }
        return out
    }
}
