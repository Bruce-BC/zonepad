import Foundation
import ZonepadCore

/// spec §24 settings window: every string the window shows that is not a registry title or help line, in one place
/// §24.5 ZP-89: every text comes from the string table (`L10n`), so a language change shows at the next render.
enum SettingsText {
    static var windowTitle: String { L10n.t("settings.windowTitle") }

    static func tabTitle(_ tab: SettingsTab) -> String {
        switch tab {
        case .general: return L10n.t("settings.tab.general")
        case .keys: return L10n.t("settings.tab.keys")
        case .layouts: return L10n.t("settings.tab.layouts")
        case .windowModes: return L10n.t("settings.tab.windowModes")
        case .monitors: return L10n.t("settings.tab.monitors")
        case .appearance: return L10n.t("settings.tab.appearance")
        case .advanced: return L10n.t("settings.tab.advanced")
        case .support: return L10n.t("settings.tab.support")
        }
    }

    static func tabSymbol(_ tab: SettingsTab) -> String {
        switch tab {
        case .general: return "gearshape"
        case .keys: return "keyboard"
        case .layouts: return "rectangle.split.2x2"
        case .windowModes: return "macwindow.on.rectangle"
        case .monitors: return "display.2"
        case .appearance: return "paintpalette"
        case .advanced: return "wrench.and.screwdriver"
        case .support: return "heart"
        }
    }

    // fields that are not config keys
    static var loginItemTitle: String { L10n.t("settings.loginItem.title") }
    static var loginItemHelp: String { L10n.t("settings.loginItem.help") }
    static var orderListTitle: String { L10n.t("settings.order.title") }
    static var orderListHelp: String { L10n.t("settings.order.help") }
    static var orderLockedHelp: String { L10n.t("settings.order.lockedHelp") }

    static func buttonTitle(_ b: SettingsButton) -> String {
        switch b {
        case .previewNumbers: return L10n.t("settings.button.previewNumbers.title")
        case .makeReport: return L10n.t("settings.button.makeReport.title")
        case .revealConfig: return L10n.t("settings.button.revealConfig.title")
        case .sponsors: return L10n.t("settings.button.sponsors.title")
        case .koFi: return L10n.t("settings.button.koFi.title")
        case .acknowledgements: return L10n.t("settings.button.acknowledgements.title")
        case .copyrightLink: return L10n.t("settings.button.copyrightLink.title")
        case .checkConflicts: return L10n.t("settings.button.checkConflicts.title")
        case .testPrefix: return L10n.t("settings.button.testPrefix.title")
        }
    }

    static func buttonLabel(_ b: SettingsButton) -> String {
        switch b {
        case .previewNumbers: return L10n.t("settings.button.previewNumbers.label")
        case .makeReport: return L10n.t("settings.button.makeReport.label")
        case .revealConfig: return L10n.t("settings.button.revealConfig.label")
        case .sponsors: return L10n.t("settings.button.sponsors.label")
        case .koFi: return L10n.t("settings.button.koFi.label")
        case .acknowledgements: return L10n.t("settings.button.acknowledgements.label")
        case .copyrightLink: return L10n.t("settings.button.copyrightLink.label")
        case .checkConflicts: return L10n.t("settings.button.checkConflicts.label")
        case .testPrefix: return L10n.t("settings.button.testPrefix.label")
        }
    }

    static func buttonHelp(_ b: SettingsButton) -> String {
        switch b {
        case .previewNumbers: return L10n.t("settings.button.previewNumbers.help")
        case .makeReport: return L10n.t("settings.button.makeReport.help")
        case .revealConfig: return L10n.t("settings.button.revealConfig.help")
        case .sponsors: return L10n.t("settings.button.sponsors.help")
        case .koFi: return L10n.t("settings.button.koFi.help")
        case .acknowledgements: return L10n.t("settings.button.acknowledgements.help")
        case .copyrightLink: return L10n.t("settings.button.copyrightLink.help")
        case .checkConflicts: return L10n.t("settings.button.checkConflicts.help")
        case .testPrefix: return L10n.t("settings.button.testPrefix.help")
        }
    }

    // §25.5 ZP-94: the conflict check and the prefix test (Advanced)
    static var conflictsUnavailable: String { L10n.t("settings.conflicts.unavailable") }
    static var probeUnavailable: String { L10n.t("settings.probe.unavailable") }
    static var probeTapOff: String { L10n.t("settings.probe.tapOff") }
    static var conflictsChecking: String { L10n.t("settings.conflicts.checking") }

    /// A summary, then `<risk> · <source> <chord> — <advice>` per finding, in `language` (nil = the one in effect).
    static func conflictLines(_ findings: [ConflictFinding], in language: Language? = nil) -> [String] {
        guard !findings.isEmpty else { return [L10n.t("conflict.none", in: language)] }
        let n = { (r: ConflictRisk) in findings.filter { $0.risk == r }.count }
        let summary = L10n.t("conflict.summary", findings.count, n(.high), n(.medium), n(.info), in: language)
        return [summary] + findings.map { f in
            "\(f.risk.title(in: language)) · \(f.source)" + (f.chord.map { " \($0.text)" } ?? "")
                + " — \(f.advice.text(f.source, in: language))"
        }
    }

    static func probeWaiting(_ prefix: KeyChord) -> String {
        L10n.t("settings.probe.waiting", prefix.text, Int(PrefixProbe.timeout))
    }

    static func probeResult(_ result: PrefixProbe.Result, expected: KeyChord) -> String {
        switch result {
        case .received(let chord) where chord == expected: return L10n.t("settings.probe.ok", chord.text)
        case .received(let chord): return L10n.t("settings.probe.different", chord.text, expected.text)
        case .nothing: return L10n.t("settings.probe.nothing", Int(PrefixProbe.timeout), expected.text)
        }
    }

    static var supportLine: String { L10n.t("settings.supportLine") }
    /// §29.2: the same in every language (the copyright line is not translated, §24.5).
    static func copyrightLine(buildYear: Int = ZonepadKitVersion.buildYear) -> String { CopyrightNotice.zonepad.shortLine(buildYear: buildYear) }
    static var copyrightLink: String { CopyrightNotice.zonepad.linkText }
    static var copyrightURL: URL? { URL(string: CopyrightNotice.zonepad.url) }
    static var supportNoLinks: String { L10n.t("settings.supportNoLinks") }
    static func versionLine(version: String, build: String?) -> String {
        L10n.t("settings.versionLine", version, build ?? L10n.t("settings.unknown"))
    }

    // values
    static var off: String { L10n.t("settings.off") }
    static var pressChord: String { L10n.t("settings.pressChord") }
    static var pressKey: String { L10n.t("settings.pressKey") }
    static func pressKeys(_ done: Int, of count: Int) -> String { L10n.t("settings.pressKeys", done + 1, count) }
    static var directionNames: [String] {
        [L10n.t("settings.direction.west"), L10n.t("settings.direction.south"), L10n.t("settings.direction.north"),
         L10n.t("settings.direction.east")]
    }
    static var addFavorite: String { L10n.t("settings.addFavorite") }
    static var favoritePlaceholder: String { L10n.t("settings.favoritePlaceholder") }
    static var emptySlot: String { L10n.t("settings.emptySlot") }
    /// A file name, the same in every language.
    static let inConfigFile = "config.toml"
    static var setMarker: String { L10n.t("settings.setMarker") }

    /// A choice chip: the monitor-order rules and the languages are named; the window modes take the menu's names;
    /// other config values show as written (help lines name them the same way in both languages).
    static func choiceTitle(_ value: String) -> String {
        switch value {
        case "custom": return L10n.t("settings.choice.custom")
        case "left-to-right": return L10n.t("settings.choice.leftToRight")
        case "top-to-bottom": return L10n.t("settings.choice.topToBottom")
        case "uuids": return L10n.t("settings.choice.uuids")
        case "en": return Language.en.name  // §24.5: each language in its own name
        case "ko": return Language.ko.name
        default:
            if let mode = WindowMode(rawValue: value) { return mode.title }
            return value.prefix(1).uppercased() + value.dropFirst()
        }
    }

    // hints (the bottom bar)
    static var hintBrowse: String { L10n.t("settings.hint.browse") }
    /// On a list, shift+x is refused (one shift away from x = remove one item): the whole list resets with cmd+delete.
    static var hintBrowseList: String { L10n.t("settings.hint.browseList") }
    static var listResetNeedsCommand: String { L10n.t("settings.listResetNeedsCommand") }
    static func hint(for kind: SettingKind) -> String {
        switch kind {
        case .bool: return L10n.t("settings.hint.bool")
        case .int, .double: return L10n.t("settings.hint.number")
        case .choice, .monitorOrder: return L10n.t("settings.hint.choice")
        case .chord, .key, .keyList: return L10n.t("settings.hint.record")
        case .text, .chordList: return L10n.t("settings.hint.text")
        case .addressList: return L10n.t("settings.hint.addresses")
        case .presetTables: return L10n.t("settings.hint.presets")
        case .alias: return ""
        }
    }
    static var hintOrder: String { L10n.t("settings.hint.order") }
    static var hintButton: String { L10n.t("settings.hint.button") }
    static var hintEditing: String { L10n.t("settings.hint.editing") }
    static var hintRecording: String { L10n.t("settings.hint.recording") }
    static func hintSplit(_ stage: SplitEditorStage) -> String {
        switch stage {
        case .size: return L10n.t("settings.hint.split.size")
        case .paint: return L10n.t("settings.hint.split.paint")
        case .weights: return L10n.t("settings.hint.split.weights")
        }
    }
    static func splitStageTitle(_ stage: SplitEditorStage) -> String {
        switch stage {
        case .size: return L10n.t("settings.split.size")
        case .paint: return L10n.t("settings.split.paint")
        case .weights: return L10n.t("settings.split.weights")
        }
    }
    static func splitEditorTitle(_ key: PresetKey, name: String) -> String { L10n.t("settings.split.editing", key.rawValue, name) }

    // messages (the status line)
    /// A failure (red in the status line): the texts that start with 「Not saved」 or 「Cannot」 in either language.
    static func isFailure(_ message: String) -> Bool {
        message.hasPrefix(L10n.t("settings.failure.notSaved")) || message.hasPrefix(L10n.t("settings.failure.cannot"))
    }
    static func saved(_ id: String) -> String { L10n.t("settings.saved", id) }
    static var undone: String { L10n.t("settings.undone") }
    static var nothingToUndo: String { L10n.t("settings.nothingToUndo") }
    static func refused(_ e: ConfigError) -> String { L10n.t("settings.refused", e.code.rawValue, e.message) }
    static func writeFailed(_ path: String, _ error: String) -> String { L10n.t("settings.writeFailed", path, error) }
    static func fileError(_ e: ConfigError) -> String {
        L10n.t("settings.fileError", e.line.map { L10n.t("settings.fileErrorLine", $0) } ?? "", e.code.rawValue, e.message)
    }
    /// The file itself does not parse (edited by hand): no field is to blame.
    static func fileBroken(_ e: ConfigError) -> String {
        L10n.t("settings.fileBroken", e.code.rawValue, e.line.map { L10n.t("settings.fileBrokenLine", $0) } ?? "", e.message)
    }
    static var noChange: String { L10n.t("settings.noChange") }
    static var thisSetting: String { L10n.t("settings.thisSetting") }
    static func formNotEditable(_ id: String) -> String { L10n.t("settings.formNotEditable", id) }
    /// The file on disk is not what this write produced (another save came right after): it is left as it is.
    static func readBackDiffers(_ path: String) -> String { L10n.t("settings.readBackDiffers", path) }
    static func undoRefused(_ e: ConfigError) -> String { L10n.t("settings.undoRefused", e.code.rawValue, e.message) }
    static func undoChangedOutside(_ file: String) -> String { L10n.t("settings.undoChangedOutside", file) }
    /// N9: what saving in the window drops — only the key (or the monitor) that changed.
    static func pinsOverrideNote(on: Bool) -> String {
        L10n.t("settings.pinsOverrideNote", L10n.t(on ? "settings.on" : "settings.offLower"))
    }
    static func occupiedOverrideNote(_ mode: String) -> String { L10n.t("settings.occupiedOverrideNote", mode) }
    static var modeOverrideNote: String { L10n.t("settings.modeOverrideNote") }
    static func systemChord(_ chord: String) -> String { L10n.t("settings.systemChord", chord) }
    static var needsModifier: String { L10n.t("settings.needsModifier") }
    static var unknownKey: String { L10n.t("settings.unknownKey") }
    static func slotLocked(_ k: PresetKey) -> String { L10n.t("settings.slotLocked", k.rawValue) }
    static func slotSaved(_ k: PresetKey) -> String { L10n.t("settings.slotSaved", k.rawValue) }
    static func slotCleared(_ k: PresetKey) -> String { L10n.t("settings.slotCleared", k.rawValue) }
    static func slotCopied(_ from: PresetKey, _ to: PresetKey) -> String { L10n.t("settings.slotCopied", from.rawValue, to.rawValue) }
    static var noFreeSlot: String { L10n.t("settings.noFreeSlot") }
    static var orderLocked: String { L10n.t("settings.orderLocked") }
    static var orderSaved: String { L10n.t("settings.orderSaved") }
    static var orderReset: String { L10n.t("settings.orderReset") }
    /// §16.24 ZP-98: a typed favourite in the old 4-way digits (preset 3 is the default 12/qw grid).
    static func oldQuarterAddress(_ s: String, _ note: String, _ suggestion: String) -> String {
        L10n.t("settings.oldQuarterAddress", s, note, suggestion)
    }
    static func invalidAddress(_ s: String) -> String { L10n.t("settings.invalidAddress", s) }
    static func loginFailed(_ m: String) -> String { L10n.t("settings.loginFailed", m) }
    static func notWholeNumber(_ s: String) -> String { L10n.t("settings.notWholeNumber", s) }
    static func notNumber(_ s: String) -> String { L10n.t("settings.notNumber", s) }
}

extension SettingsText {
    /// A section header as drawn: small capitals in English; Korean as the table writes it (upper-casing would only hit
    /// the English words inside it).
    static func sectionHeader(_ title: String) -> String {
        L10n.language == .en ? title.uppercased() : title
    }

    /// Section titles inside a tab: a stop starts its section; stops without one stay in the section before.
    static func section(_ stop: SettingsStop) -> String? {
        switch stop {
        case .field("prefix"): return L10n.t("settings.section.session")
        case .field("placement.target_fullscreen"): return L10n.t("settings.section.placement")
        case .field("look.native"): return L10n.t("settings.section.windowPicker")
        case .field("multi.enabled"): return L10n.t("settings.section.multi")
        case .field("general.language"): return L10n.t("settings.section.language")
        case .field("focus_control.prefix"): return L10n.t("settings.section.globalChords")
        case .field("keys.confirm"): return L10n.t("settings.section.sessionKeys")
        case .field("focus_control.labels"): return L10n.t("settings.section.windowLabels")
        case .field("reserved"): return L10n.t("settings.section.doctor")
        case .field("window_mode.default"): return L10n.t("settings.section.modes")
        case .field("pinning.on_occupied"): return L10n.t("settings.section.pinnedZones")
        case .field("animation.mode"): return L10n.t("settings.section.animation")
        case .field("overlay.dim"): return L10n.t("settings.section.overlay")
        case .field("pinning.enabled"): return L10n.t("settings.section.behaviour")
        case .field("debug.placement_trace"): return L10n.t("settings.section.diagnostics")
        default: return nil
        }
    }
}
