import Foundation
import ZonepadCore

/// spec §24 settings window: every string the window shows that is not a registry title or help line, in one place
/// (Task 11b §24.5 moves them to the string table, English default / Korean).
enum SettingsText {
    static let windowTitle = "zonepad Settings"

    static func tabTitle(_ tab: SettingsTab) -> String {
        switch tab {
        case .general: return "General"
        case .keys: return "Keys"
        case .layouts: return "Layouts"
        case .windowModes: return "Window modes"
        case .monitors: return "Monitors"
        case .appearance: return "Appearance"
        case .advanced: return "Advanced"
        case .support: return "Support"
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
    static let loginItemTitle = "Start at login"
    static let loginItemHelp = "Open zonepad when you log in (macOS login items)."
    static let orderListTitle = "Order"
    static let orderListHelp = "The numbers the monitors get. Saved to layouts.toml."
    static let orderLockedHelp = "Locked: Monitor numbers is set to a fixed rule. Choose custom to edit the order."

    static func buttonTitle(_ b: SettingsButton) -> String {
        switch b {
        case .previewNumbers: return "Monitor numbers on screen"
        case .makeReport: return "Bug report"
        case .revealConfig: return "Config file"
        case .sponsors: return "GitHub Sponsors"
        case .koFi: return "Ko-fi"
        }
    }

    static func buttonLabel(_ b: SettingsButton) -> String {
        switch b {
        case .previewNumbers: return "Show"
        case .makeReport: return "Make report…"
        case .revealConfig: return "Show in Finder"
        case .sponsors: return "Sponsor…"
        case .koFi: return "Buy me a coffee…"
        }
    }

    static func buttonHelp(_ b: SettingsButton) -> String {
        switch b {
        case .previewNumbers: return "Every monitor shows its number for a moment."
        case .makeReport: return "Logs, doctor and config in a zip you can attach to an issue. Nothing is sent."
        case .revealConfig: return "For advanced users: ~/.config/zonepad/config.toml (this window writes it for you)."
        case .sponsors: return "Opens GitHub Sponsors in your browser."
        case .koFi: return "Opens Ko-fi in your browser, no account needed."
        }
    }

    static let supportLine = "Free. If it saves you a reach for the mouse, you can buy me a coffee."
    static let supportNoLinks = "Support links are not set in this build."
    static func versionLine(version: String, build: String?) -> String { "zonepad \(version) · build \(build ?? "unknown")" }

    // values
    static let off = "Off"
    static let pressChord = "Press a chord…"
    static let pressKey = "Press a key…"
    static func pressKeys(_ done: Int, of count: Int) -> String { "Press key \(done + 1) of \(count)…" }
    static let directionNames = ["west", "south", "north", "east"]
    static let defaultChoice = "Default"
    static let addFavorite = "Add favourite…"
    static let favoritePlaceholder = "monitor.preset.zones, e.g. 1.3.12"
    static let noFavorites = "No favourites yet."
    static let emptySlot = "empty"
    static let inConfigFile = "config.toml"
    static let setMarker = "changed"

    static func choiceTitle(_ value: String) -> String {
        switch value {
        case "custom": return "Custom"
        case "left-to-right": return "Left to right"
        case "top-to-bottom": return "Top to bottom"
        case "uuids": return "UUID list"
        case "en": return Language.en.name  // §24.5: each language in its own name
        case "ko": return Language.ko.name
        default: return value.prefix(1).uppercased() + value.dropFirst()
        }
    }

    // hints (the bottom bar)
    static let hintBrowse = "tab/⇧tab move · ⌘1–8 tabs · ⇧X/⌘⌫ reset · ⌘Z undo · esc close"
    /// On a list, shift+x is refused (one shift away from x = remove one item): the whole list resets with cmd+delete.
    static let hintBrowseList = "tab/⇧tab move · ⌘1–8 tabs · ⌘⌫ reset all · ⌘Z undo · esc close"
    static let listResetNeedsCommand = "Not reset — on a list, ⌘⌫ resets the whole list (x removes one item)"
    static func hint(for kind: SettingKind) -> String {
        switch kind {
        case .bool: return "space toggle"
        case .int, .double: return "←→ change · return type"
        case .choice, .monitorOrder: return "←→ choose"
        case .chord, .key, .keyList: return "space record · x/⌫ clear"
        case .text, .chordList: return "return edit · x/⌫ clear"
        case .addressList: return "↑↓ select · ⌥↑↓ move · x/⌫ remove · return edit/add"
        case .presetTables: return "wasd select · return edit · r rename · v copy · x clear"
        case .alias: return ""
        }
    }
    static let hintOrder = "↑↓ select · ⌥↑↓ move · x/⌫ automatic"
    static let hintButton = "space press"
    static let hintEditing = "return save · esc cancel · tab save and next"
    static let hintRecording = "esc cancel · delete clear"
    static func hintSplit(_ stage: SplitEditorStage) -> String {
        switch stage {
        case .size: return "a d columns · w s rows · space paint · x clear slot · esc close"
        case .paint: return "wasd move · ⇧ extend · 1–9 zone · x empty · space weights · esc back"
        case .weights: return "wasd cell · q e narrower/wider (⇧ rows) · space save · esc back"
        }
    }
    static func splitStageTitle(_ stage: SplitEditorStage) -> String {
        switch stage {
        case .size: return "Size"
        case .paint: return "Zones"
        case .weights: return "Weights"
        }
    }
    static func splitEditorTitle(_ key: PresetKey, name: String) -> String { "Editing slot \(key.rawValue) — \(name)" }

    // messages (the status line)
    static func saved(_ id: String) -> String { "Saved \(id)" }
    static let undone = "Undone"
    static let nothingToUndo = "Nothing to undo"
    static func refused(_ e: ConfigError) -> String { "Not saved — \(e.code.rawValue): \(e.message)" }
    static func writeFailed(_ path: String, _ error: String) -> String { "Cannot write \(path): \(error)" }
    static func fileError(_ e: ConfigError) -> String {
        "config.toml has an error\(e.line.map { " on line \($0)" } ?? "") (\(e.code.rawValue)): \(e.message) — the app keeps the previous settings"
    }
    /// The file itself does not parse (edited by hand): no field is to blame.
    static func fileBroken(_ e: ConfigError) -> String {
        "Not saved — config.toml itself has an error (\(e.code.rawValue)\(e.line.map { ", line \($0)" } ?? "")): \(e.message) — "
            + "fix the file first (Advanced → Show config file)"
    }
    static let noChange = "No change"
    static func formNotEditable(_ id: String) -> String {
        "Not saved — \(id) is written as a sub-table, an inline table or a dotted key in config.toml; "
            + "the window cannot change that form — edit config.toml directly"
    }
    /// The file on disk is not what this write produced (another save came right after): it is left as it is.
    static func readBackDiffers(_ path: String) -> String {
        "Not saved as shown — \(path) changed right after this write (another save?); that version was kept, nothing was put back, "
            + "and this change is not on the undo list"
    }
    static func undoRefused(_ e: ConfigError) -> String { "Cannot undo — \(e.code.rawValue): \(e.message)" }
    static func undoChangedOutside(_ file: String) -> String {
        "Cannot undo — \(file) changed outside the window since; edit it directly"
    }
    /// N9: what saving in the window drops — only the key (or the monitor) that changed.
    static func pinsOverrideNote(on: Bool) -> String {
        "Menu/CLI: \(on ? "on" : "off") until zonepad restarts — changing it here drops that menu value"
    }
    static func occupiedOverrideNote(_ mode: String) -> String {
        "CLI: \(mode) until zonepad restarts — changing it here drops that CLI value"
    }
    static let modeOverrideNote = "Mode set from the menu / CLI (modes.json) — changing it here drops the menu mode"
    static func systemChord(_ chord: String) -> String { "\(chord) belongs to macOS or every app — choose another chord" }
    static let needsModifier = "Hold ctrl, alt or cmd with the key"
    static let unknownKey = "zonepad cannot use this key"
    static func slotLocked(_ k: PresetKey) -> String {
        "Slot \(k.rawValue) is set in config.toml, which wins — x removes it from config.toml"
    }
    static func slotSaved(_ k: PresetKey) -> String { "Saved slot \(k.rawValue) to layouts.toml" }
    static func slotCleared(_ k: PresetKey) -> String { "Cleared slot \(k.rawValue)" }
    static func slotCopied(_ from: PresetKey, _ to: PresetKey) -> String { "Copied \(from.rawValue) to \(to.rawValue)" }
    static let noFreeSlot = "No free custom slot (z x c) — clear one first"
    static let orderLocked = "The order is fixed by Monitor numbers — choose custom first"
    static let orderSaved = "Monitor order saved"
    static let orderReset = "Monitor order back to automatic"
    /// §16.24 ZP-98: a typed favourite in the old 4-way digits (preset 3 is the default 12/qw grid).
    static func oldQuarterAddress(_ s: String, _ note: String, _ suggestion: String) -> String {
        "'\(s)': the 4-way split's zones are 1 2 q w since v1.1 — \(note) (type \(suggestion))"
    }
    static func invalidAddress(_ s: String) -> String { "'\(s)' is not a zone address (monitor.preset.zones, e.g. 1.3.12)" }
    static func loginFailed(_ m: String) -> String { "Start at login could not be changed: \(m)" }
}

extension SettingsText {
    /// Section titles inside a tab: a stop starts its section; stops without one stay in the section before.
    static func section(_ stop: SettingsStop) -> String? {
        switch stop {
        case .field("prefix"): return "Session"
        case .field("placement.target_fullscreen"): return "Placement"
        case .field("look.native"): return "Window picker"
        case .field("multi.enabled"): return "Multi-mapping"
        case .field("focus_control.prefix"): return "Global chords"
        case .field("keys.confirm"): return "Keys inside a session"
        case .field("focus_control.labels"): return "Window labels"
        case .field("reserved"): return "Doctor"
        case .field("window_mode.default"): return "Modes"
        case .field("pinning.on_occupied"): return "Pinned zones"
        case .field("animation.mode"): return "Animation"
        case .field("overlay.dim"): return "Overlay"
        case .field("pinning.enabled"): return "Behaviour"
        case .field("debug.placement_trace"): return "Diagnostics"
        default: return nil
        }
    }
}
