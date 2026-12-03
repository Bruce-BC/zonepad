import Foundation

/// spec §25.5 ZP-94: the kinds of clash with another key remapper or window manager.
public enum ConflictKind: String, CaseIterable, Codable, Sendable {
    /// K1 the same chord taken first · K2 keys rewritten before zonepad sees them · K3 the same window moved by two tools
    /// · K4 another event tap / input interceptor · K5 Secure Input · K6 a macOS system shortcut.
    case k1 = "K1", k2 = "K2", k3 = "K3", k4 = "K4", k5 = "K5", k6 = "K6"
}

/// High = blocks a core zonepad action with default settings · medium = only with some settings · info = installed only.
public enum ConflictRisk: String, CaseIterable, Codable, Sendable, Comparable {
    case high, medium, info
    private var rank: Int { [.high: 0, .medium: 1, .info: 2][self] ?? 2 }
    public func title(in language: Language? = nil) -> String {
        switch self {
        case .high: return L10n.t("conflict.risk.high", in: language)
        case .medium: return L10n.t("conflict.risk.medium", in: language)
        case .info: return L10n.t("conflict.risk.info", in: language)
        }
    }
    public static func < (a: ConflictRisk, b: ConflictRisk) -> Bool { a.rank < b.rank }
}

/// What to do about a finding (the text is in the string table: `conflict.advice.<raw>`).
public enum ConflictAdvice: String, CaseIterable, Codable, Sendable {
    /// change zonepad's chord in Settings → Keys, or the other tool's
    case changeChord
    /// a remapper rewrites a key zonepad uses
    case checkRemap
    /// an auto-tiler / window tool moves the same windows
    case oneWindowTool
    /// another input interceptor: watch for missed keys
    case watchKeys
    /// Secure Input: zonepad cannot receive keys while it is on
    case secureInput
    /// a macOS shortcut: turn it off in System Settings → Keyboard → Keyboard Shortcuts, or change zonepad's chord
    case systemShortcut
    /// macOS edge-drag tiling with the magnet mode
    case edgeTiling
    /// installed, not running: nothing to do now
    case installedOnly
    /// a config file whose tool is not running (installed only, or left behind)
    case notRunning
    /// a running tool with hotkeys of its own zonepad cannot read
    case checkHotkeys
    /// a config file binds the chord only inside one of its modes
    case modalOnly

    /// The advice in the language in effect (`in: .en` for doctor); `source` = the tool's or file's name.
    public func text(_ source: String, in language: Language? = nil) -> String {
        switch self {
        case .changeChord: return L10n.t("conflict.advice.changeChord", source, in: language)
        case .checkRemap: return L10n.t("conflict.advice.checkRemap", source, in: language)
        case .oneWindowTool: return L10n.t("conflict.advice.oneWindowTool", source, in: language)
        case .watchKeys: return L10n.t("conflict.advice.watchKeys", source, in: language)
        case .secureInput: return L10n.t("conflict.advice.secureInput", source, in: language)
        case .systemShortcut: return L10n.t("conflict.advice.systemShortcut", in: language)
        case .edgeTiling: return L10n.t("conflict.advice.edgeTiling", in: language)
        case .installedOnly: return L10n.t("conflict.advice.installedOnly", in: language)
        case .notRunning: return L10n.t("conflict.advice.notRunning", source, in: language)
        case .checkHotkeys: return L10n.t("conflict.advice.checkHotkeys", source, in: language)
        case .modalOnly: return L10n.t("conflict.advice.modalOnly", source, in: language)
        }
    }
}

/// One known tool (§25.5 table). Bundle ids and process names as the tools ship them; `defaultChords` = what it takes
/// with its default settings (used only when its own config file was not read).
public struct KnownConflict: Equatable, Sendable {
    public var name: String
    public var bundleIDs: [String]
    /// For tools without a bundle (yabai, skhd): the running process's executable name.
    public var processNames: [String]
    public var kinds: [ConflictKind]
    public var defaultChords: [KeyChord]
    /// Moves windows by itself with default settings (an auto-tiler): a K3 clash at once = high.
    public var tilesByDefault: Bool
    /// The config file names (`ForeignConfigFile.name`) that replace `defaultChords` when read.
    public var configFiles: [String]

    public init(_ name: String, bundleIDs: [String] = [], processNames: [String] = [], kinds: [ConflictKind],
                defaultChords: [String] = [], tilesByDefault: Bool = false, configFiles: [String] = []) {
        self.name = name; self.bundleIDs = bundleIDs; self.processNames = processNames; self.kinds = kinds
        self.defaultChords = defaultChords.compactMap { try? KeyChord.parse($0) }
        self.tilesByDefault = tilesByDefault; self.configFiles = configFiles
    }

    public var primaryKind: ConflictKind { kinds.first ?? .k1 }
}

public enum KnownConflicts {
    /// §25.5 K1–K5. Kept short and checked in QC (`docs/qc/TEMPLATE-matrix.md`): a wrong id only misses a warning.
    public static let all: [KnownConflict] = [
        // K1 the same chord first
        KnownConflict("AltTab", bundleIDs: ["com.lwouis.alt-tab-macos"], kinds: [.k1], defaultChords: ["alt+tab"]),
        KnownConflict("AeroSpace", bundleIDs: ["bobko.aerospace"], kinds: [.k1, .k3], defaultChords: ["alt+tab"],
                      tilesByDefault: true, configFiles: [ForeignConfigFile.aerospace.name]),
        KnownConflict("Raycast", bundleIDs: ["com.raycast.macos"], kinds: [.k1, .k3]),
        KnownConflict("Alfred", bundleIDs: ["com.runningwithcrayons.Alfred"], kinds: [.k1], defaultChords: ["alt+space"]),
        KnownConflict("Keyboard Maestro", bundleIDs: ["com.stairways.keyboardmaestro.engine",
                                                      "com.stairways.keyboardmaestro.editor"], kinds: [.k1]),
        KnownConflict("BetterTouchTool", bundleIDs: ["com.hegenberg.BetterTouchTool"], kinds: [.k1, .k3]),
        // K2 keys rewritten first
        KnownConflict("Karabiner-Elements", bundleIDs: ["org.pqrs.Karabiner-Menu", "org.pqrs.Karabiner-Elements.Settings",
                                                        "org.pqrs.Karabiner-NotificationWindow"],
                      processNames: ["karabiner_console_user_server"], kinds: [.k2],
                      configFiles: [ForeignConfigFile.karabiner.name]),
        KnownConflict("Hyperkey", bundleIDs: ["com.knollsoft.Hyperkey"], kinds: [.k2]),
        KnownConflict("Superkey", bundleIDs: ["com.knollsoft.Superkey"], kinds: [.k2]),
        // K3 the same windows
        KnownConflict("yabai", processNames: ["yabai"], kinds: [.k3], tilesByDefault: true),
        KnownConflict("Amethyst", bundleIDs: ["com.amethyst.Amethyst"], kinds: [.k3, .k1], tilesByDefault: true),
        KnownConflict("Rectangle", bundleIDs: ["com.knollsoft.Rectangle"], kinds: [.k3, .k1]),
        KnownConflict("Rectangle Pro", bundleIDs: ["com.knollsoft.Hookshot"], kinds: [.k3, .k1]),
        KnownConflict("Magnet", bundleIDs: ["id.arunt.magnet"], kinds: [.k3, .k1]),
        KnownConflict("Moom", bundleIDs: ["com.manytricks.Moom"], kinds: [.k3, .k1]),
        KnownConflict("Loop", bundleIDs: ["com.MrKai77.Loop"], kinds: [.k3, .k1]),
        KnownConflict("BetterSnapTool", bundleIDs: ["com.hegenberg.BetterSnapTool"], kinds: [.k3, .k1]),
        // K4 other event taps
        KnownConflict("Hammerspoon", bundleIDs: ["org.hammerspoon.Hammerspoon"], kinds: [.k4, .k1],
                      configFiles: [ForeignConfigFile.hammerspoon.name]),
        KnownConflict("skhd", processNames: ["skhd"], kinds: [.k4, .k1], configFiles: [ForeignConfigFile.skhd.name]),
        KnownConflict("Homerow", bundleIDs: ["com.superultra.Homerow"], kinds: [.k4]),
        KnownConflict("Shortcat", bundleIDs: ["com.sproutcube.Shortcat"], kinds: [.k4]),
        // K5 Secure Input
        KnownConflict("1Password", bundleIDs: ["com.1password.1password", "com.agilebits.onepassword7"], kinds: [.k5]),
    ]

    /// The tool a running or installed app is; nil = not one zonepad knows.
    public static func match(bundleID: String?, processName: String?) -> KnownConflict? {
        all.first { k in
            (bundleID.map { k.bundleIDs.contains($0) } ?? false) || (processName.map { k.processNames.contains($0) } ?? false)
        }
    }
}

/// The documented config files zonepad reads (read only; nothing but overlapping chords is kept).
public enum ForeignConfigFile: String, CaseIterable, Sendable {
    case skhd, aerospace, karabiner, hammerspoon

    /// The file name shown in findings.
    public var name: String {
        switch self {
        case .skhd: return ".skhdrc"
        case .aerospace: return ".aerospace.toml"
        case .karabiner: return "karabiner.json"
        case .hammerspoon: return "init.lua"
        }
    }

    /// Where it lives, relative to the home folder; the first that exists is read.
    public var homePaths: [String] {
        switch self {
        case .skhd: return [".config/skhd/skhdrc", ".skhdrc"]  // skhd's own order (review M5)
        case .aerospace: return [".aerospace.toml", ".config/aerospace/aerospace.toml"]
        case .karabiner: return [".config/karabiner/karabiner.json"]
        case .hammerspoon: return [".hammerspoon/init.lua"]
        }
    }

    public var kind: ConflictKind {
        switch self {
        case .skhd, .aerospace, .hammerspoon: return .k1
        case .karabiner: return .k2
        }
    }
}
