import Foundation
import ZonepadCore

/// §16.6b: the commit `scripts/build-app.sh` stamps into Info.plist as `ZonepadBuildCommit`.
public enum BuildInfo {
    public static let plistKey = "ZonepadBuildCommit"
    /// The stamped commit, or nil when the bundle has none (`swift run`, tests).
    public static func commit(_ info: [String: Any]?) -> String? {
        guard let c = info?[plistKey] as? String, !c.isEmpty else { return nil }
        return c
    }
    /// The running bundle's stamp.
    public static var current: String? { commit(Bundle.main.infoDictionary) }
    /// The doctor's first line.
    public static func line(_ commit: String?) -> String { "build: \(commit ?? "unknown")" }
}

public final class CommandHandler {
    let service: PlacementService
    let reload: () -> ZonepadResponse
    let doctor: () -> ZonepadResponse
    let quit: () -> Void
    /// Injected so tests never read `Bundle.main`; nil → `build: unknown`.
    let buildCommit: String?
    /// ZP-57 step 0: runs `debug mc-dump` and calls back (on main) when done; nil = not wired.
    let missionControlDump: ((MCDumpOptions, @escaping (ZonepadResponse) -> Void) -> Void)?
    /// §18: the license gate and `zonepad license …`; nil = no gate (tests that do not look at it).
    let license: LicenseService?
    /// §16.17: opens the split editor for a slot (`zonepad preset edit <key>`); nil = not wired.
    let openSplitEditor: ((PresetKey) -> Void)?
    /// §16.18: `layouts.toml`, where `zonepad monitors order` keeps the order; nil = not kept.
    let layoutsURL: URL?
    /// §26.1 ZP-67: `zonepad support` opens this page with `openURL`; nil = `support link not set`.
    let donationURL: URL?
    /// Opens a link in the default browser (the app: `NSWorkspace.open`); nil = links cannot be opened here.
    let openURL: ((URL) -> Void)?
    /// §21.3 ZP-72: how the previous run ended (`RunMarker.previous`); nil = not known here (no `last_exit:` line).
    public var lastExit: (() -> PreviousRun?)?
    /// §21.4 ZP-73: builds the report zip (`since` seconds, `out` folder or nil = default) and shows it; nil = not wired.
    public var makeReport: ((TimeInterval, URL?) -> ZonepadResponse)?
    /// §24.1 ZP-85: opens the settings window (main); nil = not wired.
    public var openSettings: (() -> Void)?
    /// §25.4 ZP-93: `zonepad debug qc-windows` — the app's runner (main; replies when done); nil = not wired.
    public var qcWindows: (([QCKind], @escaping (ZonepadResponse) -> Void) -> Void)?
    /// §26.6: `zonepad support ko-fi` opens this page; nil = `ko-fi link not set`.
    public var koFiURL: URL? = ZonepadSupportConfig.koFiURL
    /// §24.5 ZP-89: `config.toml`, where `zonepad language en|ko` writes `[general] language`; nil = cannot set.
    public var configURL: URL?

    public init(service: PlacementService, reload: @escaping () -> ZonepadResponse,
                doctor: @escaping () -> ZonepadResponse, quit: @escaping () -> Void, buildCommit: String? = nil,
                missionControlDump: ((MCDumpOptions, @escaping (ZonepadResponse) -> Void) -> Void)? = nil,
                license: LicenseService? = nil, openSplitEditor: ((PresetKey) -> Void)? = nil, layoutsURL: URL? = nil,
                donationURL: URL? = ZonepadSupportConfig.donationURL, openURL: ((URL) -> Void)? = nil) {
        self.service = service; self.reload = reload; self.doctor = doctor; self.quit = quit
        self.buildCommit = buildCommit
        self.missionControlDump = missionControlDump
        self.license = license
        self.openSplitEditor = openSplitEditor
        self.layoutsURL = layoutsURL
        self.donationURL = donationURL
        self.openURL = openURL
    }

    /// Requests that reply later (the probe waits for Mission Control, license actions wait for the provider);
    /// the socket answers them via `handle(_:reply:)`.
    public static func repliesLater(_ request: ZonepadRequest) -> Bool {
        switch request {
        case .debugMissionControlDump, .license(.activate), .license(.deactivate), .debugQCWindows: return true
        default: return false
        }
    }

    /// Like `handle(_:)`, but `debug mc-dump` and `license activate | deactivate` reply when done (on main)
    /// instead of blocking main.
    public func handle(_ request: ZonepadRequest, reply: @escaping (ZonepadResponse) -> Void) {
        if case .license(let command) = request, command != .status, LicenseState.isRequired, let license {
            Task {
                let outcome = command == .deactivate ? await license.deactivate() : await license.activate(key: Self.key(command))
                var message = outcome.message
                if outcome.limitReached, let portal = ZonepadLicenseConfig.portalURL { message += "\nManage devices: \(portal.absoluteString)" }
                let response = ZonepadResponse(ok: outcome.ok, message: message)
                DispatchQueue.main.async { reply(response) }
            }
            return
        }
        if case .debugQCWindows(let kinds) = request {  // §25.4: opens, places and compares, then replies
            guard let run = qcWindows else { reply(ZonepadResponse(ok: false, message: "qc-windows needs the running app")); return }
            guard service.accessibility.isTrusted() else { reply(Self.notTrusted); return }
            run(kinds, reply)
            return
        }
        guard case .debugMissionControlDump(let options) = request, let probe = missionControlDump else {
            reply(handle(request)); return
        }
        guard service.accessibility.isTrusted() else { reply(Self.notTrusted); return }
        probe(options, reply)
    }

    /// §16.2 doctor line: the last prefix's event → first overlay frame committed. `delayedMs` > 0: the overlay
    /// was held back by `overlay_delay_ms`, which the measured time does not include.
    public static func prefixLatencyLine(_ ms: Int?, delayedMs: Int = 0) -> String {
        guard let ms else { return "prefix → overlay: not measured yet" }
        return "prefix → overlay: \(ms) ms" + (delayedMs > 0 ? " (delayed \(delayedMs) ms by overlay_delay_ms, not included)" : "")
    }

    /// §16.24 ZP-98: the refusal of an old 4-way digit address, with the new letters.
    public static func oldQuarterAddress(_ text: String, _ old: QuarterKeys.OldAddress) -> String {
        "\(text): the 4-way split's zones are 1 2 q w since v1.1 — \(old.note) (try \(old.suggestion)); nothing placed"
    }

    /// §24 doctor line: the values the settings window changes most (prefix, animation), as in effect.
    public static func settingsLine(_ c: ZonepadConfiguration) -> String {
        "settings: prefix \(c.prefix.text) · animation \(c.animationMode.rawValue) \(c.animationDurationMs) ms"
            + " · window mode \(c.windowMode.rawValue) · on_occupied \(c.pinningOnOccupied.rawValue)"
    }

    /// §16.12 doctor line: whether the wildcard flow is on.
    public static func wildcardLine(_ c: ZonepadConfiguration) -> String { "wildcard: \(c.wildcardEnabled ? "on" : "off")" }

    /// §23.6 doctor line: the one mode (every monitor) and whether the mouse is listened to (only while magnet or
    /// locked). `source`: `config` (config.toml's `[window_mode]`) or `saved` (set from the menu, the CLI or `mode_cycle`).
    public static func windowModeLine(_ mode: WindowMode, source: String, mouse: Bool) -> String {
        "mode: \(mode.rawValue) (\(source)) · mouse: \(mouse ? "listening" : "off")"
    }

    /// §20.1 doctor line under the conflicts: alt+letter global chords block macOS special characters; nil = none.
    public static func specialCharacterLine(_ c: ZonepadConfiguration) -> String? {
        let chords = ShortcutAudit.specialCharacterChords(configuration: c)
        guard !chords.isEmpty else { return nil }
        return "warning: alt+letter chords block typing macOS special characters (alt+h = ˙, alt+j = ∆): "
            + chords.map { "\($0.binding) \($0.chord.text)" }.joined(separator: ", ") + " — change or remove them in config.toml"
    }

    private static func key(_ c: LicenseCommand) -> String {
        if case .activate(let k) = c { return k }
        return ""
    }

    /// §18.8: tiling requests refused after the trial without a key (CLI exit 3).
    static let licenseRequired = ZonepadResponse(
        ok: false, message: "license required — trial over; zonepad license activate <key>",
        exitCode: ZonepadResponse.licenseRequiredExitCode, code: .ze604)

    /// §16.18: `[monitors] order` set in config.toml (anything but "custom") locks the order editor.
    static let monitorOrderLocked = ZonepadResponse(
        ok: false, message: "[monitors] order is set in config.toml, which wins over the editor; remove it (or set "
            + "order = \"custom\") to use monitors order")

    private var tilingAllowed: Bool { license?.allowsTiling ?? true }

    static let notTrusted = ZonepadResponse(
        ok: false, message: "Accessibility permission is not granted; enable zonepad in System Settings > Privacy & Security > Accessibility",
        code: .ze101)

    /// One switch; requests that touch windows check the Accessibility permission first.
    public func handle(_ request: ZonepadRequest) -> ZonepadResponse {
        switch request {
        case .reload: return reload()
        case .doctor:  // §16.6b: `build: <commit>` always heads the output
            var r = doctor()
            r.message = BuildInfo.line(buildCommit) + "\n" + r.message
            if let previous = lastExit?() { r.message += "\n" + previous.doctorLine }  // §21.3
            if !LicenseState.isRequired {
                r.message += "\n" + LicenseService.notRequiredLine  // §26.2: the free build wires no service
            } else if let license {
                r.message += "\n" + license.doctorLine
            }
            return r
        case .license(let command):  // activate / deactivate reply through `handle(_:reply:)`
            // §26.2 ZP-66: the free build answers every license command with the not-required line, exit 0
            guard LicenseState.isRequired else { return ZonepadResponse(ok: true, message: LicenseService.notRequiredLine) }
            guard let license else { return ZonepadResponse(ok: false, message: "license is not available in this process") }
            guard command == .status else {
                return ZonepadResponse(ok: false, message: "license \(command == .deactivate ? "deactivate" : "activate") replies later")
            }
            return ZonepadResponse(ok: true, message: license.doctorLine)
        case .quit: quit(); return ZonepadResponse(ok: true, message: "quitting")
        case .support: return open(donationURL, notSet: ZonepadSupportConfig.notSetMessage)
        case .supportKoFi: return open(koFiURL, notSet: ZonepadSupportConfig.koFiNotSetMessage)
        case .settings:  // §24.1: no permission or license needed
            guard let openSettings else { return ZonepadResponse(ok: false, message: "the settings window is not available in this process") }
            openSettings()
            return ZonepadResponse(ok: true, message: "settings window open")
        case .language(let language):  // §24.5: no permission or license needed
            return changeLanguage(language)
        case .report(let since, let out):  // §21.4: no permission, license or network involved
            guard let makeReport else { return ZonepadResponse(ok: false, message: "report is not available in this process") }
            return makeReport(since, out.map { URL(fileURLWithPath: $0, isDirectory: true) })
        case .list(.presets): return list(.presets)  // configuration only: no permission needed
        case .list(.favorites): return list(.favorites)
        case .pin(let c): return pin(c)
        case .pinMode(let policy): return pinMode(policy)
        case .mode(let mode): return windowMode(mode)
        case .modeReset:
            service.modes.resetModes()
            return windowMode(nil)
        case .unlock:  // §23.3
            guard service.accessibility.isTrusted() else { return Self.notTrusted }
            guard let window = service.accessibility.focusedWindow() else {
                return ZonepadResponse(ok: false, message: "no focused window", code: .ze103)
            }
            return service.modes.unlock(window)
                ? ZonepadResponse(ok: true, message: "unlocked")
                : ZonepadResponse(ok: false, message: "the focused window is not locked")
        case .place(let text, let app):
            guard tilingAllowed else { return Self.licenseRequired }
            guard service.accessibility.isTrusted() else { return Self.notTrusted }
            guard let address = ZoneAddress.parse(text) else {
                return ZonepadResponse(ok: false, message: "invalid address: \(text)")
            }
            // §16.24 ZP-98: a script written for the old 12/34 grid must not land in another zone without a word
            if let old = QuarterKeys.oldAddress(text, presets: service.configuration.presets) {
                return ZonepadResponse(ok: false, message: Self.oldQuarterAddress(text, old))
            }
            let window = app.map { service.accessibility.frontWindow(ofApp: $0) } ?? service.captureFocusedWindow()
            // §16.20 / §16.11: the reply names every zone the window covers, in the grid's letters (`2.q.1w` → `2.q.12qw`)
            let grid = service.configuration.presets[address.preset]
            var covered = address
            if let all = grid?.enclosingZones(for: address.zones) { covered.zones = all }
            let shown = covered.text(using: grid)
            switch service.place(address, window: window) {
            case .placed: return ZonepadResponse(ok: true, message: "placed \(shown)")
            case .movedOnly: return ZonepadResponse(ok: true, message: "window is not resizable; moved only")
            case .exitingFullScreen: return ZonepadResponse(ok: true, message: "leaving full screen, then placing \(shown)")
            case .exitingTargetFullScreen(let n):  // §16.22: placed asynchronously once the app has left
                return ZonepadResponse(ok: true, message: "leaving full screen on monitor \(n), then placing \(shown)")
            case .refusedTargetFullScreen(let n):
                return ZonepadResponse(ok: false, message: "target monitor \(n) is showing a full-screen app (target_fullscreen = refuse)")
            case .noWindow:
                return ZonepadResponse(ok: false, message: app.map { "no window for app \($0)" } ?? "no focused window",
                                       code: .ze103)
            case .failed(let m): return ZonepadResponse(ok: false, message: m)
            }
        case .focusDirection(let d):
            guard tilingAllowed else { return Self.licenseRequired }
            guard service.accessibility.isTrusted() else { return Self.notTrusted }
            return service.focus(d)
                ? ZonepadResponse(ok: true, message: "focused \(d.rawValue)")
                : ZonepadResponse(ok: false, message: "no window to the \(d.rawValue)")
        case .focusMonitor(let n):
            guard tilingAllowed else { return Self.licenseRequired }
            guard service.accessibility.isTrusted() else { return Self.notTrusted }
            return service.focusMonitor(.index(n), from: service.accessibility.focusedWindow())
                ? ZonepadResponse(ok: true, message: "focused monitor \(n)")
                : ZonepadResponse(ok: false, message: "no window on monitor \(n)")
        case .list(let kind):
            guard service.accessibility.isTrusted() else { return Self.notTrusted }
            return list(kind)
        case .debugQCWindows:  // §25.4: answered by `handle(_:reply:)` once the run is done
            return ZonepadResponse(ok: false, message: "qc-windows needs the running app")
        case .debugMissionControlDump:  // answered by `handle(_:reply:)`; here only when no probe is wired
            return ZonepadResponse(ok: false, message: "debug mc-dump is not available in this build")
        case .editPreset(let key):
            return editPreset(key)
        case .monitorOrder(let numbers):
            return changeMonitorOrder(numbers)
        case .monitorOrderReset:
            return changeMonitorOrder(nil)
        case .debugWindow:  // §16.21 step 0: never a window title
            guard service.accessibility.isTrusted() else { return Self.notTrusted }
            guard let info = service.accessibility.debugWindowInfo() else {
                return ZonepadResponse(ok: false, message: "no focused app")
            }
            return ZonepadResponse(ok: true, message: info.text)
        }
    }

    /// §16.17: the editor opens in the app (keyboard from there on); a key config.toml sets is refused here.
    private func editPreset(_ key: PresetKey) -> ZonepadResponse {
        guard tilingAllowed else { return Self.licenseRequired }
        guard service.accessibility.isTrusted() else { return Self.notTrusted }
        if service.configuration.presetsInConfigFile.contains(key) {
            return ZonepadResponse(ok: false, message: "presets.\(key.rawValue) is set in config.toml, which wins over the editor; "
                                   + "edit it there or remove it to use the editor")
        }
        guard let open = openSplitEditor else { return ZonepadResponse(ok: false, message: "the split editor is not available") }
        open(key)
        return ZonepadResponse(ok: true, message: "split editor open for \(key.rawValue) — a d columns · w s rows · space next · esc back "
                               + "(nothing opens while a zonepad session is on screen)")
    }

    /// §16.18: `numbers` = today's monitor numbers in the new order (pressed first, the rest after in their order);
    /// nil = reset to the base order. Saved to `layouts.toml`, used at once.
    private func changeMonitorOrder(_ numbers: [Int]?) -> ZonepadResponse {
        let c = service.configuration
        if c.monitorOrderInConfigFile {
            return Self.monitorOrderLocked
        }
        let displays = service.orderedDisplays()
        var order: MonitorOrder?
        if let numbers {
            var editor = MonitorOrderEditor(current: displays)
            for n in numbers {
                guard editor.press(n) else { return ZonepadResponse(ok: false, message: "no monitor \(n) (monitors 1–\(displays.count))") }
            }
            order = .uuids(editor.finish())
        }
        if let url = layoutsURL {
            do { try LayoutsFile.update(url: url) { $0.order = order } } catch {
                return ZonepadResponse(ok: false, message: "cannot write \(url.path): \(error)")
            }
        }
        service.configuration.monitorOrder = order ?? c.monitorBaseOrder
        _ = reload()  // the app's configuration (and the running session's next one) follows the file
        let lines = service.orderedDisplays().enumerated().map { "\($0.offset + 1)  \($0.element.name ?? "-")  \($0.element.id)" }
        return ZonepadResponse(ok: true, message: (numbers == nil ? "monitor order reset" : "monitor order saved") + "\n"
                               + lines.joined(separator: "\n"))
    }

    /// §24.5 ZP-89: `language status` names the language in effect; `language en|ko` writes `[general] language` to
    /// config.toml (the line goes for the default, English) the way the settings window does, then reloads — menus,
    /// overlay notes and the settings window follow at once. The reply itself is English.
    private func changeLanguage(_ language: Language?) -> ZonepadResponse {
        guard let language else {
            let l = service.configuration.language
            return ZonepadResponse(ok: true, message: "language: \(l.rawValue) (\(L10n.t(l == .ko ? "language.ko" : "language.en", in: .en)))")
        }
        guard let url = configURL, let entry = SettingsRegistry.entry("general.language") else {
            return ZonepadResponse(ok: false, message: "the language cannot be set in this process")
        }
        let old = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let op: ConfigEditor.Operation = entry.literal(for: .text(language.rawValue))
            .map { .set(table: "general", key: "language", literal: $0) } ?? .remove(table: "general", key: "language")
        switch ConfigEditor.edit(old, [op], validate: { (t: String) throws(ConfigError) in _ = try ConfigurationLoader.parse(t) }) {
        case .failure(let e):
            return ZonepadResponse(ok: false, message: "not saved — \(e.message)", code: e.code)
        case .success(let text):
            if text != old {
                do {
                    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try text.write(to: url, atomically: true, encoding: .utf8)
                } catch {
                    return ZonepadResponse(ok: false, message: "cannot write \(url.path): \(error)")
                }
            }
        }
        let r = reload()
        guard r.ok else { return r }
        return ZonepadResponse(ok: true, message: "language: \(language.rawValue)")
    }

    /// §26.1 ZP-67 · §26.6: opens a donation page once; no permission, license or network check of its own.
    private func open(_ url: URL?, notSet: String) -> ZonepadResponse {
        guard let url else { return ZonepadResponse(ok: false, message: notSet) }
        guard let openURL else { return ZonepadResponse(ok: false, message: "cannot open links in this process: \(url.absoluteString)") }
        openURL(url)
        return ZonepadResponse(ok: true, message: url.absoluteString)
    }

    private func pin(_ command: PinCommand) -> ZonepadResponse {
        let pins = service.pins
        switch command {
        case .on: pins.enabledOverride = true
        case .off: pins.enabledOverride = false
        case .clear: pins.clear()
        case .status: break
        }
        let enabled = pins.isEnabled(service.configuration)
        let source = pins.enabledOverride == nil ? "config" : "menu/cli"
        let message: String
        if command == .clear {
            message = "cleared"
        } else {
            message = "pinning: \(enabled ? "on" : "off") (\(source))\npinned: \(service.livePinCount())"
        }
        return ZonepadResponse(ok: true, message: message)
    }

    /// §16.23 ZP-69: `pin mode swap|overlap|block` overrides `[pinning] on_occupied` until the app restarts (like
    /// `pin on|off`); `status` (nil) only reports. With pinning off there are no pins, so the mode changes nothing.
    private func pinMode(_ policy: OccupiedPolicy?) -> ZonepadResponse {
        let pins = service.pins
        if let policy { pins.occupiedOverride = policy }
        let source = pins.occupiedOverride == nil ? "config" : "cli"
        var message = "on_occupied: \(pins.occupiedPolicy(service.configuration).rawValue) (\(source))"
        if !pins.isEnabled(service.configuration) { message += "\npinning is off: nothing is pinned, so the mode has no effect" }
        return ZonepadResponse(ok: true, message: message)
    }

    /// §23.1 ZP-80 · §23.6 ZP-99: `mode <m>` sets the one mode of every monitor and saves it (`modes.json`, kept
    /// across restarts until set back or `mode --reset`); `status` (nil) only reports. Either way: the mode, its source.
    private func windowMode(_ mode: WindowMode?) -> ZonepadResponse {
        let modes = service.modes
        if let mode { modes.setMode(mode) }
        let lines = [MenuBarIcon.modeLine(modes.mode, in: .en) + " (\(modes.source))", "locked windows: \(modes.locks.locks.count)"]
        return ZonepadResponse(ok: true, message: lines.joined(separator: "\n"))
    }

    private func list(_ kind: ListKind) -> ZonepadResponse {
        do {
            let json = try service.listJSON(kind)
            return ZonepadResponse(ok: true, message: service.listText(kind), json: json)
        } catch {
            return ZonepadResponse(ok: false, message: "cannot encode \(kind.rawValue): \(error)")
        }
    }
}
