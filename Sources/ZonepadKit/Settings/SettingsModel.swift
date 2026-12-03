import Foundation
import ZonepadCore

/// A place keyboard focus can stop in the settings window (§24.3: every field reachable by tab).
public enum SettingsStop: Hashable {
    /// A registry entry (`SettingEntry.id`).
    case field(String)
    /// 「Start at login」 (macOS login items, not a config key).
    case loginItem
    /// The monitor order list (`layouts.toml`, §16.18).
    case orderList
    case button(SettingsButton)
}

public enum SettingsButton: String, CaseIterable {
    case previewNumbers, makeReport, revealConfig, sponsors, koFi
    /// §29.3 ZP-107: opens the bundled `ThirdPartyNotices.txt` in the default text editor.
    case acknowledgements
    /// §29.2 ZP-106: the author's GitHub address on the About line, a stop so it opens without the mouse.
    case copyrightLink
    /// §25.5 ZP-94 (Advanced): the conflict check and 「prefix 눌러 보기」.
    case checkConflicts, testPrefix
}

/// What the settings window needs from the running app; the defaults do nothing (tests).
public struct SettingsEnvironment {
    /// The displays now, in no particular order (the model orders them like the app).
    public var displays: () -> [DisplayInfo] = { [] }
    /// Right after a write: the app reads the files again (the file watcher would too, a moment later).
    public var reload: () -> Void = {}
    /// A menu / CLI value over the config value for this key, as a note (nil = none).
    public var overrideNote: (String) -> String? = { _ in nil }
    /// Saving a key in the window drops the menu / CLI override of what changed (`old` → `new`, the key's values in
    /// the file): the config value is the value again. Returns how to put the override back (undo), nil = none.
    public var clearOverride: (_ id: String, _ old: SettingValue, _ new: SettingValue) -> (() -> Void)? = { _, _, _ in nil }
    public var loginItemEnabled: () -> Bool = { false }
    /// nil = done, else the error.
    public var setLoginItem: (Bool) -> String? = { _ in nil }
    public var openURL: (URL) -> Void = { _ in }
    public var revealConfig: () -> Void = {}
    public var makeReport: () -> Void = {}
    public var previewNumbers: () -> Void = {}
    /// §25.5: the conflict check on this Mac (read only, off main); the findings come on main. nil = not in this process.
    public var checkConflicts: ((@escaping ([ConflictFinding]) -> Void) -> Void)?
    /// §25.5 step 4: arms the tap's probe; the result comes on main. false = the tap cannot hear keys now (no
    /// Accessibility permission, tap stopped). nil = not in this process.
    public var testPrefix: ((@escaping (PrefixProbe.Result) -> Void) -> Bool)?
    /// true while a chord is recorded: the event tap lets zonepad's chords through to the window.
    public var setRecording: (Bool) -> Void = { _ in }
    public var beep: () -> Void = {}
    public var sponsorsURL: URL? = ZonepadSupportConfig.githubSponsorsURL
    public var koFiURL: URL? = ZonepadSupportConfig.koFiURL
    /// §29.3: the bundled `ThirdPartyNotices.txt`; nil (tests, `swift run`) hides 「Acknowledgements」.
    public var acknowledgementsURL: URL?
    public var version: String = ZonepadKitVersion.value
    public var buildCommit: String? = nil
    public init() {}
}

/// spec §24 ZP-85–88: the settings window's state and its keyboard — every key the window handles goes through
/// `handle(_:_:)`, so the whole window is driven (and tested) without a mouse. Writes `config.toml` line by line
/// (`ConfigEditor`, validated by the app's parser first) and `layouts.toml` (`LayoutsFile`, like the overlay editors).
/// Main thread only.
public final class SettingsModel: ObservableObject {
    public enum Interaction: Equatable {
        case browsing
        /// Typing into a text field; `text` holds what is typed.
        case editingText(TextTarget)
        /// Recording a chord or key(s) for the field; the keys recorded so far (a key list takes several).
        case recording(id: String, keys: [String])
        /// The in-window split editor (§24.4) for a slot — the same Core `SplitEditor` the overlay editor drives.
        case splitEditor(PresetKey, SplitEditor)
    }

    public enum TextTarget: Equatable {
        case field(String)
        /// A favourite at `index`, nil = a new one.
        case favorite(Int?)
        case slotName(PresetKey)
    }

    public let configURL: URL
    public let layoutsURL: URL
    public var environment: SettingsEnvironment
    /// cmd+w / esc while browsing.
    public var onClose: () -> Void = {}

    @Published public private(set) var tab: SettingsTab = .general
    @Published public private(set) var focusIndex = 0
    @Published public private(set) var interaction: Interaction = .browsing
    /// The text field's content while `editingText`.
    @Published public var text = ""
    @Published public private(set) var fieldErrors: [SettingsStop: ConfigError] = [:]
    @Published public private(set) var message: String?
    /// The file's own error (it was edited by hand): the app keeps the previous settings.
    @Published public private(set) var fileError: ConfigError?
    @Published public private(set) var configuration: ZonepadConfiguration = .defaults
    @Published public private(set) var configText = ""
    /// The parser's warnings for the file (a default that stepped aside, …).
    @Published public private(set) var warnings: [String] = []
    @Published public private(set) var layouts = LayoutsFile.Contents()
    @Published public private(set) var displays: [DisplayInfo] = []
    // list selections
    @Published public private(set) var favoriteIndex = 0
    @Published public private(set) var slot: PresetKey = .one
    @Published public private(set) var orderIndex = 0
    /// §25.5: what a button found (conflict check, prefix test), shown under it.
    @Published public private(set) var buttonNotes: [SettingsButton: [String]] = [:]

    /// Tests: runs right after a write, before the read-back (another save in between).
    var afterWrite: ((URL) -> Void)?
    /// Earlier contents of the files this window wrote (nil = the file did not exist), newest last.
    private var undoStack: [UndoStep] = []

    public static let orderChoices = ["custom", "left-to-right", "top-to-bottom"]

    /// The preset card's layout (§16.17): `1 2 3 / q w e / a s d / z x c`.
    public static let slotGrid: [[PresetKey]] = [[.one, .two, .three], [.q, .w, .e], [.a, .s, .d], [.z, .x, .c]]

    public init(configURL: URL, layoutsURL: URL? = nil, environment: SettingsEnvironment = SettingsEnvironment()) {
        self.configURL = configURL
        self.layoutsURL = layoutsURL ?? ConfigurationLoader.layoutsURL(besides: configURL)
        self.environment = environment
        refresh()
    }

    // MARK: - reading

    /// Reads both files again (after a write, an external edit, or when the window shows).
    public func refresh() {
        do {
            // a file that exists but cannot be read is the loader's 「cannot read」, never a missing file (N1)
            configText = try ConfigurationLoader.readText(configURL) ?? ""
            var (c, w) = try ConfigurationLoader.parseUnmerged(configText)
            layouts = (try? LayoutsFile.load(url: layoutsURL)) ?? LayoutsFile.Contents()
            _ = ConfigurationLoader.merge(layouts, into: &c)
            configuration = c
            warnings = w + ConfigurationLoader.favouritesWarnings(c)  // on the merged presets (Task 3j review M1)
            fileError = nil
        } catch {
            fileError = error  // the last good values stay on screen
        }
        displays = environment.displays()
        clampSelections()
    }

    public func value(_ id: String) -> SettingValue {
        SettingsRegistry.entry(id)?.value(in: configuration) ?? .text("")
    }

    /// The parser's note when this key's default stepped aside for a chord the file sets (its value is off then).
    public func stepAsideNote(_ id: String) -> String? {
        warnings.first { $0.hasPrefix("\(id): ") }
    }

    /// The key has a line in `config.toml` (or a value other than the default, in a form the line editor does not see).
    public func isSet(_ id: String) -> Bool {
        guard let e = SettingsRegistry.entry(id) else { return false }
        if case .presetTables = e.kind { return !configuration.presetsInConfigFile.isEmpty }
        return ConfigEditor.value(in: configText, table: e.table, key: e.key) != nil || e.value(in: configuration) != e.defaultValue
    }

    public func overrideNote(_ id: String) -> String? { environment.overrideNote(id) }

    /// Monitors in zonepad's order now (the order list).
    public var orderedDisplays: [DisplayInfo] { MonitorOrdering.ordered(displays, order: configuration.monitorOrder) }

    /// The order list is locked while `[monitors] order` is a fixed rule (§16.18 ruling).
    public var orderLocked: Bool { configuration.monitorOrderInConfigFile }

    // MARK: - stops

    public func stops(_ tab: SettingsTab) -> [SettingsStop] {
        var out = SettingsRegistry.entries(in: tab).map { SettingsStop.field($0.id) }
        switch tab {
        case .general:
            out.insert(.loginItem, at: min(2, out.count))
        case .monitors:
            out += [.orderList, .button(.previewNumbers)]
        case .advanced:
            out += [.button(.makeReport), .button(.revealConfig), .button(.checkConflicts), .button(.testPrefix)]
        case .support:
            if environment.sponsorsURL != nil { out.append(.button(.sponsors)) }
            if environment.koFiURL != nil { out.append(.button(.koFi)) }
            out.append(.button(.copyrightLink))
            if environment.acknowledgementsURL != nil { out.append(.button(.acknowledgements)) }
        default: break
        }
        return out
    }

    public var currentStops: [SettingsStop] { stops(tab) }

    public var focusedStop: SettingsStop? {
        let s = currentStops
        return s.indices.contains(focusIndex) ? s[focusIndex] : nil
    }

    public func select(tab: SettingsTab) {
        commitOrCancelBeforeLeaving()
        self.tab = tab
        focusIndex = 0
    }

    public func focus(_ stop: SettingsStop) {
        guard let i = currentStops.firstIndex(of: stop) else { return }
        commitOrCancelBeforeLeaving()
        focusIndex = i
    }

    private func moveFocus(_ delta: Int) {
        let n = currentStops.count
        guard n > 0 else { return }
        focusIndex = ((focusIndex + delta) % n + n) % n
    }

    // MARK: - keyboard (§24.3)

    /// One key down in the window. true = used (the window does not pass it on). A held key's repeats only move
    /// (focus, list selection, the split editor's cursor): they never write, record or confirm.
    @discardableResult
    public func handle(_ key: PhysicalKey, _ mods: Modifiers = [], isRepeat: Bool = false) -> Bool {
        if isRepeat, !repeatMoves(key, mods) {
            if case .editingText = interaction, ![.returnKey, .escape, .tab].contains(key) { return false }  // the field's
            return true  // swallowed: a held key writes, records or confirms once
        }
        switch interaction {
        case .recording(let id, let keys): return record(key, mods, id: id, keys: keys)
        case .splitEditor(let slot, let editor): return splitEditorKey(key, mods, slot: slot, editor: editor)
        case .editingText(let target):
            switch key {
            case .returnKey: commitText(target); return true
            case .escape: interaction = .browsing; return true
            case .tab: commitText(target); if interaction == .browsing { moveFocus(mods.contains(.shift) ? -1 : 1) }; return true
            default: return false  // typing goes to the text field
            }
        case .browsing: break
        }
        if mods.contains(.command) {
            if let n = monitorNumber(for: key), (1...SettingsTab.allCases.count).contains(n) {
                select(tab: SettingsTab.allCases[n - 1]); return true
            }
            switch key {
            case .w: onClose(); return true
            case .z: undo(); return true
            case .delete: resetFocused(); return true
            default: return false
            }
        }
        switch key {
        case .tab: moveFocus(mods.contains(.shift) ? -1 : 1); return true
        case .escape: onClose(); return true
        case .x where mods == .shift:  // §20.1: the left-hand cmd+delete — not on a list, where x removes one item
            if case .field(let id)? = focusedStop, SettingsRegistry.entry(id)?.kind.isList == true {
                message = SettingsText.listResetNeedsCommand; environment.beep(); return true
            }
            resetFocused(); return true
        default: break
        }
        guard let stop = focusedStop else { return false }
        message = nil
        switch stop {
        case .field(let id): return fieldKey(key, mods, id: id)
        case .loginItem:
            if key == .space || key == .returnKey { toggleLoginItem(); return true }
            return verticalFocus(key)
        case .orderList: return orderKey(key, mods)
        case .button(let b):
            if key == .space || key == .returnKey { press(b); return true }
            return verticalFocus(key)
        }
    }

    /// The keys whose repeats only move a cursor or the focus.
    private func repeatMoves(_ key: PhysicalKey, _ mods: Modifiers) -> Bool {
        guard mods.subtracting(.shift).isEmpty else { return false }
        let arrows: Set<PhysicalKey> = [.up, .down, .left, .right, .w, .a, .s, .d]
        switch interaction {
        case .recording, .editingText: return false
        case .splitEditor: return arrows.union([.q, .e]).contains(key)  // the editor writes only when it saves
        case .browsing:
            if [.tab, .up, .down, .w, .s].contains(key) { return true }  // w / s move only inside lists
            if case .field("presets.*")? = focusedStop { return arrows.contains(key) }
            return false
        }
    }

    /// ↑ ↓ on a field that is not a list move between fields, like tab.
    private func verticalFocus(_ key: PhysicalKey) -> Bool {
        switch key {
        case .up: moveFocus(-1); return true
        case .down: moveFocus(1); return true
        default: return false
        }
    }

    private func fieldKey(_ key: PhysicalKey, _ mods: Modifiers, id: String) -> Bool {
        guard let e = SettingsRegistry.entry(id) else { return false }
        let v = value(id)
        switch e.kind {
        case .bool:
            guard case .bool(let b) = v else { return false }
            if key == .space || key == .returnKey { set(id, .bool(!b)); return true }
            if key == .left || key == .a { if b { set(id, .bool(false)) }; return true }
            if key == .right || key == .d { if !b { set(id, .bool(true)) }; return true }
        case .int(let range, let step):
            guard case .int(let n) = v else { return false }
            if let dir = horizontal(key) { set(id, .int(min(max(n + dir * step, range.lowerBound), range.upperBound))); return true }
            if key == .returnKey || key == .space { startText(.field(id), String(n)); return true }
        case .double(let range, let step):
            guard case .double(let d) = v else { return false }
            if let dir = horizontal(key) {
                let next = ((d + Double(dir) * step) * 10_000).rounded() / 10_000
                set(id, .double(min(max(next, range.lowerBound), range.upperBound))); return true
            }
            if key == .returnKey || key == .space { startText(.field(id), ConfigEditor.number(d)); return true }
        case .choice(let choices):
            if let dir = horizontal(key) ?? (key == .space ? 1 : nil) { cycle(id, choices, v, dir); return true }
        case .monitorOrder:  // a UUID array written by hand is shown, never offered (it is left with ← →)
            if let dir = horizontal(key) ?? (key == .space ? 1 : nil) {
                cycle(id, Self.orderChoices, v, dir); return true
            }
        case .chord, .key, .keyList:
            if key == .space || key == .returnKey { startRecording(id); return true }
            if key == .delete || key == .x { clear(e); return true }  // x: §20.1 left hand, like the lists
        case .text:
            if key == .returnKey || key == .space { if case .text(let s) = v { startText(.field(id), s) }; return true }
            if key == .delete || key == .x { set(id, .text("")); return true }
        case .chordList:
            if key == .returnKey || key == .space { if case .list(let l) = v { startText(.field(id), l.joined(separator: ", ")) }; return true }
            if key == .delete || key == .x { set(id, .list([])); return true }
        case .addressList: return favoritesKey(key, mods)
        case .presetTables: return slotsKey(key, mods)
        case .alias: return false
        }
        return verticalFocus(key)
    }

    private func horizontal(_ key: PhysicalKey) -> Int? {
        switch key {
        case .left, .a: return -1
        case .right, .d: return 1
        default: return nil
        }
    }

    private func cycle(_ id: String, _ choices: [String], _ v: SettingValue, _ dir: Int) {
        guard !choices.isEmpty else { return }
        let current: Int
        if case .text(let s) = v, let i = choices.firstIndex(of: s) { current = i } else { current = 0 }
        let next = ((current + dir) % choices.count + choices.count) % choices.count
        set(id, .text(choices[next]))
    }

    /// delete on a recorded field: an optional chord / key goes off (`""`), a required one back to its default.
    private func clear(_ e: SettingEntry) {
        switch e.kind {
        case .chord(true), .key(true): set(e.id, .text(""))
        default: reset(e.id)
        }
    }

    // MARK: - text entry

    private func startText(_ target: TextTarget, _ initial: String) {
        text = initial
        interaction = .editingText(target)
    }

    private func commitText(_ target: TextTarget) {
        let typed = text.trimmingCharacters(in: .whitespaces)
        interaction = .browsing
        switch target {
        case .field(let id):
            guard let e = SettingsRegistry.entry(id) else { return }
            switch e.kind {
            case .int:
                guard let n = Int(typed) else { fail(.field(id), ConfigError(message: SettingsText.notWholeNumber(typed))); return }
                set(id, .int(n))
            case .double:
                guard let d = Double(typed), d.isFinite else { fail(.field(id), ConfigError(message: SettingsText.notNumber(typed))); return }
                set(id, .double(d))
            case .chordList:
                set(id, .list(typed.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }))
            default:
                set(id, .text(typed))
            }
        case .favorite(let index):
            guard case .list(var list) = value("favorites.list") else { return }
            if typed.isEmpty { return }
            guard let address = ZoneAddress.parse(typed) else {
                fail(.field("favorites.list"), ConfigError(message: SettingsText.invalidAddress(typed))); return
            }
            if let old = QuarterKeys.oldAddress(typed, presets: configuration.presets) {  // §16.24: never another zone
                fail(.field("favorites.list"), ConfigError(message: SettingsText.oldQuarterAddress(typed, old.note, old.suggestion)))
                return
            }
            let shown = address.text(using: configuration.presets[address.preset])  // `2.q.1w`, the grid's letters
            if let index, list.indices.contains(index) { list[index] = shown } else { list.append(shown) }
            if set("favorites.list", .list(list)) { favoriteIndex = index ?? list.count - 1 }
        case .slotName(let key):
            guard let grid = configuration.presets[key], !typed.isEmpty,
                  let renamed = try? PresetGrid(name: typed, rows: grid.rowSpecs, columnWeights: grid.columnWeights,
                                                rowWeights: grid.rowWeights) else { return }
            writeLayouts(SettingsText.slotSaved(key)) { $0.presets[key] = renamed }
        }
    }

    /// The window closes: what was typed is saved, a recording ends (the event tap takes the chords again).
    public func endInteraction() { commitOrCancelBeforeLeaving() }

    /// Leaving a field (tab switch, mouse focus) saves what was typed (§24.2: no save button).
    private func commitOrCancelBeforeLeaving() {
        switch interaction {
        case .editingText(let target): commitText(target)
        case .recording: stopRecording()
        case .splitEditor: interaction = .browsing
        case .browsing: break
        }
    }

    // MARK: - recording (§24.3: space starts, the next chord is it, esc cancels, delete clears)

    private func startRecording(_ id: String) {
        interaction = .recording(id: id, keys: [])
        environment.setRecording(true)
    }

    private func stopRecording() {
        interaction = .browsing
        environment.setRecording(false)
    }

    /// The window lost the keyboard (another app, another window): a recording ends, so zonepad's chords are its own
    /// again — they would otherwise pass through to every app until the window comes back.
    public func cancelRecording() {
        if case .recording = interaction { stopRecording() }
    }

    /// Chords that belong to macOS or to every app (close, quit, switch apps, Spotlight, hide, minimise, the edit
    /// commands): never recorded — saving one would take it from every app.
    static func isSystemChord(_ c: KeyChord) -> Bool {
        let cmd: Modifiers = .command
        if c.modifiers == cmd || c.modifiers == [.command, .shift] {
            let keys: Set<PhysicalKey> = [.w, .q, .tab, .space, .h, .m, .grave, .c, .v, .x, .z, .a, .s, .n, .o, .p, .f, .t, PhysicalKey(code: 43)]  // 43 = comma (Settings)
            if keys.contains(c.key) { return true }
        }
        let others: [KeyChord] = [
            KeyChord(modifiers: [.command, .option], key: .escape),  // Force Quit
            KeyChord(modifiers: [.command, .option], key: .h),  // hide others
            KeyChord(modifiers: [.command, .option], key: .space),  // Finder search
            KeyChord(modifiers: [.command, .control], key: .q),  // lock screen
            KeyChord(modifiers: [.command, .control], key: .f),  // full screen
            KeyChord(modifiers: [.command, .control], key: .space),  // emoji
            KeyChord(modifiers: .control, key: .space),  // input source
        ]
        return others.contains(c)
    }

    private func record(_ key: PhysicalKey, _ mods: Modifiers, id: String, keys: [String]) -> Bool {
        guard let e = SettingsRegistry.entry(id) else { stopRecording(); return true }
        if mods.isEmpty || mods == [.shift] {
            if key == .escape { stopRecording(); return true }
            if key == .delete { stopRecording(); clear(e); return true }
        }
        guard PhysicalKey(name: key.name) != nil else { message = SettingsText.unknownKey; environment.beep(); return true }
        switch e.kind {
        case .chord:
            guard !mods.isDisjoint(with: [.control, .option, .command]) else {
                message = SettingsText.needsModifier; environment.beep(); return true
            }
            let chord = KeyChord(modifiers: mods, key: key)
            guard !Self.isSystemChord(chord) else {  // recording goes on
                message = SettingsText.systemChord(chord.text); environment.beep(); return true
            }
            stopRecording()
            set(id, .text(KeyChord(modifiers: mods, key: key).text))
        case .key:
            stopRecording()
            set(id, .text(key.name))
        case .keyList(let count):
            let next = keys + [key.name]
            if next.count < count { interaction = .recording(id: id, keys: next); return true }
            stopRecording()
            set(id, .list(next))
        default:
            stopRecording()
        }
        return true
    }

    // MARK: - writing

    /// Writes `value` for the key (the default removes its line). false = refused (the field shows the error) or failed.
    @discardableResult
    public func set(_ id: String, _ value: SettingValue) -> Bool {
        guard let e = SettingsRegistry.entry(id) else { return false }
        if let literal = e.literal(for: value) {
            return writeKey(e, [.set(table: e.table, key: e.key, literal: literal)]) { text, _ in
                ConfigEditor.value(in: text, table: e.table, key: e.key) == literal  // zonepad's own line took effect
            }
        }
        return reset(id)
    }

    /// cmd+delete (shift+x): the field back to its default — its line goes, and an alias of it too (`[multi] key`).
    @discardableResult
    public func reset(_ id: String) -> Bool {
        guard let e = SettingsRegistry.entry(id) else { return false }
        return writeKey(e, [.remove(table: e.table, key: e.key)]) { _, c in e.value(in: c) == e.defaultValue }
    }

    private func resetFocused() {
        guard case .field(let id)? = focusedStop, let e = SettingsRegistry.entry(id) else { return }
        switch e.kind {
        case .presetTables:  // every slot config.toml sets goes back to layouts.toml / the default
            let keys = configuration.presetsInConfigFile
            let ops = keys.map { ConfigEditor.Operation.removeTable("presets.\($0.rawValue)") }
            writeConfig(ops, stop: .field(id), entry: nil, done: SettingsText.saved(id)) { _, c in c.presetsInConfigFile.isEmpty }
        default: reset(id)
        }
    }

    /// `ops` on the key plus the removal of its aliases (`[multi] key` goes when `[keys] multi` is written).
    private func writeKey(_ e: SettingEntry, _ ops: [ConfigEditor.Operation],
                          took: @escaping (String, ZonepadConfiguration) -> Bool) -> Bool {
        var all = ops
        for alias in SettingsRegistry.entries {
            if case .alias(let of) = alias.kind, of == e.id { all.append(.remove(table: alias.table, key: alias.key)) }
        }
        return writeConfig(all, stop: .field(e.id), entry: e, done: SettingsText.saved(e.id), took: took)
    }

    /// Edits config.toml: refused while the file itself does not parse, when the parser refuses the result, and when
    /// the change would not take effect (the key is written in a form the line editor cannot change: a sub-table, an
    /// inline table, a dotted key). Nothing is written then, and 「Saved」 shows only for a write that changed the file.
    @discardableResult
    private func writeConfig(_ ops: [ConfigEditor.Operation], stop: SettingsStop, entry: SettingEntry?, done: String,
                             took: (String, ZonepadConfiguration) -> Bool) -> Bool {
        let old: String?
        let before: ZonepadConfiguration
        do {
            old = try ConfigurationLoader.readText(configURL)  // nil = no file; unreadable = refused, bytes untouched
            before = try ConfigurationLoader.parse(old ?? "").0
        } catch {
            message = SettingsText.fileBroken(error); environment.beep(); return false  // not the field's fault
        }
        var after = before
        let result = ConfigEditor.edit(old ?? "", ops) { (text: String) throws(ConfigError) in
            after = try ConfigurationLoader.parse(text).0
        }
        let text: String
        switch result {
        case .failure(let e):
            // the file parsed and zonepad's literals are valid TOML: a syntax error is the key's form in the file
            if e.code == .ze401 { refuseForm(stop) } else { fail(stop, e) }
            return false
        case .success(let t): text = t
        }
        guard took(text, after) else { refuseForm(stop); return false }
        fieldErrors[stop] = nil
        guard text != (old ?? "") else { message = SettingsText.noChange; return true }
        do {
            try Self.write(text, to: configURL)
            afterWrite?(configURL)
            // read back: what is on disk must be these bytes — if not, someone saved in between: their file stays
            // (nothing is put back over it), no undo step, the window shows the file as it is
            guard (try? Data(contentsOf: configURL)) == Data(text.utf8) else {
                message = SettingsText.readBackDiffers(configURL.path); environment.beep()
                environment.reload()
                refresh()
                return false
            }
        } catch {
            message = SettingsText.writeFailed(configURL.path, "\(error)"); environment.beep(); return false
        }
        environment.reload()
        var restore: [() -> Void] = []
        if let entry {
            let was = entry.value(in: before), now = entry.value(in: after)
            // §24 controller note: the window's value drops the menu / CLI override — only when the value changed
            if was != now, let back = environment.clearOverride(entry.id, was, now) { restore.append(back) }
        }
        if ops.contains(where: { if case .removeTable = $0 { return true }; return false }) {
            undoStack.append(.file(url: configURL, before: old, after: text, restore: restore))
        } else {
            let lines = ops.compactMap { op -> UndoStep.KeyLine? in
                switch op {
                case .set(let table, let key, _), .remove(let table, let key):
                    return UndoStep.KeyLine(table: table, key: key, literal: old.flatMap { ConfigEditor.value(in: $0, table: table, key: key) },
                                            written: ConfigEditor.value(in: text, table: table, key: key))
                case .removeTable: return nil
                }
            }
            undoStack.append(.keys(lines, created: old == nil, restore: restore))
        }
        message = done
        refresh()
        return true
    }

    private func refuseForm(_ stop: SettingsStop) {
        let name: String
        if case .field(let id) = stop { name = id } else { name = SettingsText.thisSetting }
        if let note = stepAsideNote(name) {  // N3: the default is off because a chord the user wrote has it
            message = note; environment.beep(); return
        }
        fieldErrors[stop] = ConfigError(message: SettingsText.formNotEditable(name), code: .ze401)
        message = SettingsText.formNotEditable(name)
        environment.beep()
    }

    private func fail(_ stop: SettingsStop, _ e: ConfigError) {
        fieldErrors[stop] = e
        message = SettingsText.refused(e)
        environment.beep()
    }

    /// Read, change, write `layouts.toml` (the same `LayoutsFile.update` the overlay editors use).
    @discardableResult
    private func writeLayouts(_ done: String, _ change: (inout LayoutsFile.Contents) -> Void) -> Bool {
        let old = try? String(contentsOf: layoutsURL, encoding: .utf8)
        do { try LayoutsFile.update(url: layoutsURL, change) } catch {
            message = SettingsText.writeFailed(layoutsURL.path, "\(error)"); environment.beep(); return false
        }
        let now = try? String(contentsOf: layoutsURL, encoding: .utf8)
        guard now != old else { message = SettingsText.noChange; return true }
        if let now { undoStack.append(.file(url: layoutsURL, before: old, after: now, restore: [])) }
        message = done
        environment.reload()
        refresh()
        return true
    }

    /// One write of this window, as undo puts it back.
    enum UndoStep {
        /// `literal` = before the write · `written` = what the write left (nil = no line): undo goes ahead only while
        /// the file still has `written` for every key.
        struct KeyLine { var table: String?; var key: String; var literal: String?; var written: String? }
        /// config.toml keys: each key's earlier literal (nil = no line) — put back on the file as it is now, so
        /// edits made outside the window since then stay.
        /// `created`: the write made the file — an undo that leaves it empty removes it.
        case keys([KeyLine], created: Bool, restore: [() -> Void])
        /// A whole file (layouts.toml, removed config tables): put back only while it is still what the window wrote.
        case file(url: URL, before: String?, after: String, restore: [() -> Void])
    }

    /// cmd+z: the last write of this window goes back (while the window is open), with the overrides it dropped.
    /// A refused undo keeps its step (M2): it can go through once the file can be read or written again.
    public func undo() {
        guard let last = undoStack.last else { message = SettingsText.nothingToUndo; return }
        let restore: [() -> Void]
        switch last {
        case .keys(let lines, let created, let r):
            restore = r
            let current: String
            do { current = try ConfigurationLoader.readText(configURL) ?? "" } catch {
                message = SettingsText.undoRefused(error); environment.beep(); return
            }
            // the same key changed outside the window since: undo would write over that edit (N4)
            guard lines.allSatisfy({ ConfigEditor.value(in: current, table: $0.table, key: $0.key) == $0.written }) else {
                message = SettingsText.undoChangedOutside(configURL.lastPathComponent); environment.beep(); return
            }
            let ops = lines.map { l -> ConfigEditor.Operation in
                l.literal.map { .set(table: l.table, key: l.key, literal: $0) } ?? .remove(table: l.table, key: l.key)
            }
            switch ConfigEditor.edit(current, ops, validate: { (t: String) throws(ConfigError) in _ = try ConfigurationLoader.parse(t) }) {
            case .failure(let e):
                message = SettingsText.undoRefused(e); environment.beep(); return
            case .success(let text):
                // the window made the file and nothing but its empty table headers are left: the file goes again
                let leftover = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
                if created, leftover.allSatisfy({ $0.isEmpty || ($0.hasPrefix("[") && $0.hasSuffix("]")) }) {
                    try? FileManager.default.removeItem(at: configURL)
                } else if text != current {
                    do { try Self.write(text, to: configURL) } catch {
                        message = SettingsText.writeFailed(configURL.path, "\(error)"); environment.beep(); return
                    }
                }
            }
        case .file(let url, let before, let after, let r):
            restore = r
            guard (try? String(contentsOf: url, encoding: .utf8)) == after else {
                message = SettingsText.undoChangedOutside(url.lastPathComponent); environment.beep(); return
            }
            do {
                if let before { try Self.write(before, to: url) } else { try FileManager.default.removeItem(at: url) }
            } catch {
                message = SettingsText.writeFailed(url.path, "\(error)"); environment.beep(); return
            }
        }
        undoStack.removeLast()
        environment.reload()
        restore.forEach { $0() }
        message = SettingsText.undone
        refresh()
    }

    /// Clears the undo history (the window closed).
    public func forgetUndo() { undoStack = [] }

    /// Atomic, through a symlink to its target (a dotfiles link stays a link).
    static func write(_ text: String, to url: URL) throws {
        let target = url.resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: target, options: .atomic)
    }

    // MARK: - non-config stops

    private func toggleLoginItem() {
        if let error = environment.setLoginItem(!environment.loginItemEnabled()) {
            message = SettingsText.loginFailed(error); environment.beep()
        }
        objectWillChange.send()
    }

    public func press(_ b: SettingsButton) {
        switch b {
        case .previewNumbers: environment.previewNumbers()
        case .makeReport: environment.makeReport()
        case .revealConfig: environment.revealConfig()
        case .sponsors: if let u = environment.sponsorsURL { environment.openURL(u) }
        case .koFi: if let u = environment.koFiURL { environment.openURL(u) }
        case .copyrightLink: if let u = SettingsText.copyrightURL { environment.openURL(u) }
        case .acknowledgements: if let u = environment.acknowledgementsURL { environment.openURL(u) }
        case .checkConflicts:
            guard let check = environment.checkConflicts else {
                buttonNotes[b] = [SettingsText.conflictsUnavailable]; return
            }
            buttonNotes[b] = [SettingsText.conflictsChecking]
            check { [weak self] findings in self?.buttonNotes[b] = SettingsText.conflictLines(findings) }
        case .testPrefix: testPrefix()
        }
    }

    /// §25.5 step 4: the next key zonepad's tap receives, compared with the prefix in effect.
    private func testPrefix() {
        guard let arm = environment.testPrefix else { buttonNotes[.testPrefix] = [SettingsText.probeUnavailable]; return }
        let expected = configuration.prefix
        buttonNotes[.testPrefix] = [SettingsText.probeWaiting(expected)]
        let armed = arm { [weak self] result in
            self?.buttonNotes[.testPrefix] = [SettingsText.probeResult(result, expected: expected)]
        }
        if !armed { buttonNotes[.testPrefix] = [SettingsText.probeTapOff] }
    }

    // MARK: - favourites list (§24.3: arrows · alt+↑/↓ move · delete; w / s only while the list has focus)

    public var favorites: [String] { if case .list(let l) = value("favorites.list") { return l }; return [] }

    private func favoritesKey(_ key: PhysicalKey, _ mods: Modifiers) -> Bool {
        var list = favorites
        let up = key == .up || key == .w, down = key == .down || key == .s
        if mods.contains(.option), up || down {
            guard list.indices.contains(favoriteIndex) else { return true }
            let to = favoriteIndex + (up ? -1 : 1)
            guard list.indices.contains(to) else { environment.beep(); return true }
            list.swapAt(favoriteIndex, to)
            if set("favorites.list", .list(list)) { favoriteIndex = to }
            return true
        }
        if up { favoriteIndex = max(0, favoriteIndex - 1); return true }
        if down { favoriteIndex = min(list.count, favoriteIndex + 1); return true }  // list.count = 「Add…」
        if key == .delete || key == .x {
            guard list.indices.contains(favoriteIndex) else { return true }
            list.remove(at: favoriteIndex)
            if set("favorites.list", .list(list)) { favoriteIndex = min(favoriteIndex, list.count) }
            return true
        }
        if key == .returnKey || key == .space {
            if list.indices.contains(favoriteIndex) { startText(.favorite(favoriteIndex), list[favoriteIndex]) }
            else { startText(.favorite(nil), "") }
            return true
        }
        return false
    }

    // MARK: - monitor order (§16.18 in the window)

    private func orderKey(_ key: PhysicalKey, _ mods: Modifiers) -> Bool {
        let list = orderedDisplays
        let up = key == .up || key == .w, down = key == .down || key == .s
        if mods.contains(.option), up || down {
            guard !orderLocked else { message = SettingsText.orderLocked; environment.beep(); return true }
            let to = orderIndex + (up ? -1 : 1)
            guard list.indices.contains(orderIndex), list.indices.contains(to) else { environment.beep(); return true }
            var ids = list.map(\.id)
            ids.swapAt(orderIndex, to)
            if writeLayouts(SettingsText.orderSaved, { $0.order = .uuids(ids) }) { orderIndex = to }
            return true
        }
        if up { orderIndex = max(0, orderIndex - 1); return true }
        if down { orderIndex = min(max(0, list.count - 1), orderIndex + 1); return true }
        if key == .x || key == .delete {
            guard !orderLocked else { message = SettingsText.orderLocked; environment.beep(); return true }
            writeLayouts(SettingsText.orderReset) { $0.order = nil }
            return true
        }
        return false
    }

    // MARK: - split slots and the in-window split editor (§24.4)

    public var presets: [PresetKey: PresetGrid] { configuration.presets }

    public func slotInConfig(_ key: PresetKey) -> Bool { configuration.presetsInConfigFile.contains(key) }

    private func slotsKey(_ key: PhysicalKey, _ mods: Modifiers) -> Bool {
        guard let (r, c) = Self.position(of: slot) else { return false }
        func go(_ dr: Int, _ dc: Int) -> Bool {
            let nr = r + dr, nc = c + dc
            guard Self.slotGrid.indices.contains(nr), Self.slotGrid[nr].indices.contains(nc) else { environment.beep(); return true }
            slot = Self.slotGrid[nr][nc]
            return true
        }
        switch key {
        case .up, .w: return go(-1, 0)
        case .down, .s: return go(1, 0)
        case .left, .a: return go(0, -1)
        case .right, .d: return go(0, 1)
        case .returnKey, .space: openSplitEditor(slot); return true
        case .x, .delete: clearSlot(slot); return true
        case .r:
            guard !slotInConfig(slot), let g = presets[slot] else { environment.beep(); return true }
            startText(.slotName(slot), g.name); return true
        case .v: copySlot(slot); return true
        default: return false
        }
    }

    static func position(of key: PresetKey) -> (Int, Int)? {
        for (r, row) in slotGrid.enumerated() { if let c = row.firstIndex(of: key) { return (r, c) } }
        return nil
    }

    public func selectSlot(_ key: PresetKey) { slot = key }

    /// The same editor the overlay opens: the slot's grid, or a new 1 × 1 named `custom-<key>`.
    public func openSplitEditor(_ key: PresetKey) {
        guard !slotInConfig(key) else { message = SettingsText.slotLocked(key); environment.beep(); return }
        slot = key
        interaction = .splitEditor(key, SplitEditor(existing: presets[key], name: "custom-\(key.rawValue)",
                                                    confirm: configuration.keys.confirm))
    }

    private func splitEditorKey(_ key: PhysicalKey, _ mods: Modifiers, slot: PresetKey, editor: SplitEditor) -> Bool {
        if mods.contains(.command) {
            if key == .w { interaction = .browsing; onClose() }
            return true
        }
        var e = editor
        switch e.handle(key, modifiers: mods) {
        case .changed: interaction = .splitEditor(slot, e)
        case .rejected: interaction = .splitEditor(slot, e); environment.beep()
        case .save(let grid):
            interaction = .browsing
            writeLayouts(SettingsText.slotSaved(slot)) { $0.presets[slot] = grid }
        case .clear:
            interaction = .browsing
            clearSlot(slot)
        case .exit:
            interaction = .browsing
        }
        return true
    }

    /// x: a custom slot empties, one of the nine goes back to its default; a slot config.toml sets loses its table.
    private func clearSlot(_ key: PresetKey) {
        if slotInConfig(key) {
            writeConfig([.removeTable("presets.\(key.rawValue)")], stop: .field("presets.*"), entry: nil,
                        done: SettingsText.slotCleared(key)) { _, c in !c.presetsInConfigFile.contains(key) }
            return
        }
        writeLayouts(SettingsText.slotCleared(key)) { $0.presets[key] = nil }
    }

    /// v: the slot's split into the first empty custom slot (z x c).
    private func copySlot(_ key: PresetKey) {
        guard let grid = presets[key] else { environment.beep(); return }
        guard let free = PresetKey.custom.first(where: { presets[$0] == nil && !slotInConfig($0) }) else {
            message = SettingsText.noFreeSlot; environment.beep(); return
        }
        if writeLayouts(SettingsText.slotCopied(key, free), { $0.presets[free] = grid }) { slot = free }
    }

    private func clampSelections() {
        favoriteIndex = min(favoriteIndex, favorites.count)
        orderIndex = min(orderIndex, max(0, orderedDisplays.count - 1))
        if focusIndex >= currentStops.count { focusIndex = max(0, currentStops.count - 1) }
    }
}

extension SettingKind {
    /// A field that is a list of items (`x` removes one item there; the whole list resets only with cmd+delete).
    var isList: Bool {
        switch self {
        case .addressList, .presetTables: return true
        default: return false
        }
    }
}
