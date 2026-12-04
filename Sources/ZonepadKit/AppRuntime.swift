import AppKit
import ApplicationServices
import Carbon.HIToolbox
import ZonepadCore

/// macOS shortcuts from `com.apple.symbolichotkeys` for the doctor's conflict audit.
public enum SystemShortcuts {
    public static func current() -> [SystemShortcut] {
        guard let dict = UserDefaults(suiteName: "com.apple.symbolichotkeys")?.dictionary(forKey: "AppleSymbolicHotKeys")
        else { return [] }
        return SystemShortcut.parse(symbolicHotKeys: dict)
    }
}

/// Menu-bar app entry (`.accessory`: no Dock icon). Never call from tests: it prompts for Accessibility.
public enum AppRuntime {
    public static func run() -> Never {
        let app = NSApplication.shared
        let controller = AppController()
        app.delegate = controller
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(controller) { app.run() }
        exit(0)
    }
}

/// Lets the socket thread reach the controller without keeping it alive.
/// One reply handed from main to a waiting socket thread.
private final class ReplyBox: @unchecked Sendable {
    private let lock = NSLock()
    private let ready = DispatchSemaphore(value: 0)
    private var value: ZonepadResponse?

    func put(_ r: ZonepadResponse) {
        lock.lock(); let first = value == nil; if first { value = r }; lock.unlock()
        if first { ready.signal() }
    }

    func wait(seconds: TimeInterval) -> ZonepadResponse? {
        guard ready.wait(timeout: .now() + seconds) == .success else { return nil }
        lock.lock(); defer { lock.unlock() }
        return value
    }
}

/// §24.3: whether the settings window is recording a chord — set on main, read on the tap thread.
private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    var value: Bool {
        get { lock.lock(); defer { lock.unlock() }; return flag }
        set { lock.lock(); flag = newValue; lock.unlock() }
    }
}

private final class WeakBox<T: AnyObject>: @unchecked Sendable {
    weak var value: T?
    init(_ value: T) { self.value = value }
}

/// What the tap thread last told main about the permission and Secure Input.
private struct PermissionState: Equatable {
    var trusted: Bool
    var secureInput: Bool
}

/// Wires Config → Service → Session → Tap + SocketListener + MenuBar.
/// Threads: the tap thread owns the event tap, `SessionController.handle/tick/reset/updateConfiguration`,
/// the deadline timer and the 1 s permission check; main owns AX/overlay effects, menu, config store
/// and CLI requests. Main-thread stalls (a hung app's AX) never delay keystrokes or the permission release.
final class AppController: NSObject, NSApplicationDelegate {
    private var store: ConfigurationStore!
    private var accessibility = SystemAccessibility()
    private var service: PlacementService!
    private var overlay: OverlayController!
    /// The preview / ghost plate; outlives window-mover rebuilds (main thread).
    private let plate = PlateController()
    /// §17.8 (2026-12-03): one more ghost plate for each further window of a multi-mapping batch that moves together.
    private var extraPlates: [PlateController] = []
    private var session: SessionController!
    private var tap: EventTapController!
    private var listener: SocketListener?
    /// Main thread; nil until launch has wired the service (requests wait on main until then).
    private var commands: CommandHandler?
    private var menu: MenuBarController!
    /// §18: trial and license records (0600 file, ZP-65), the tiling gate (main thread owns the dialogs).
    /// nil in the free build (§26.2 ZP-66): no store, no `license.json` read or write, no 24 h check, no gate.
    private var license: LicenseService?
    private var licenseTimer: Timer?
    /// Main thread: a license dialog is open (no second one on top); when the last trial-ended notice was shown.
    private var licenseDialogOpen = false
    private var lastTrialNotice: Date?
    /// Mode and duration the current window mover was built with (main thread).
    private var animationSetting: (mode: AnimationMode, durationMs: Int)?
    // tap thread only
    private var permissionTimer: Timer?
    private var tickTimer: Timer?
    private var permissionPosts = ChangeFilter<PermissionState>()
    /// tap thread: ZE202 logged for the current run of failed tap creations (once until a start succeeds).
    private var tapCreateFailureLogged = false
    /// tap thread: ZE101 / ZE203 once per change of their own state.
    private var permissionLog = PermissionLogFilter()
    /// §21.3 fix round 2: SIGTERM → the normal quit path (marker removed).
    private var termSource: DispatchSourceSignal?
    /// §21.2 ZP-71 app log (thread-safe), §21.3 ZP-72 run marker (main) and hang watchdog (tap thread).
    private let appLog = AppLog(build: BuildInfo.current, unified: true)
    private let runMarker = RunMarker()
    private var watchdog: HangWatchdog?
    /// Task 9 fix 1: notices the app shows unasked (ZE901, report failed, trial over) never block main.
    private let notices = PanelNoticePresenter()
    private var abnormalExitNotice: AbnormalExitNotice?
    /// §24 ZP-85: the settings window (main); `recording` lets zonepad's chords through while one is recorded.
    private var settings: SettingsWindowController?
    private let recording = LockedFlag()
    /// §25.5 step 4: 「prefix 눌러 보기」 — the tap hands it the next key press while armed.
    private let prefixProbe = PrefixProbe()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // a second instance quits before it prompts, takes the keyboard, adds a status item or starts timers
        guard startSocket() else { return }
        // §21.3: `kill` / an installer's SIGTERM quits like the menu (applicationWillTerminate removes the marker)
        termSource = TerminationSignal.install { NSApp.terminate(nil) }
        // §21.3: the marker of the previous run → how it ended; this run's marker is written now
        let previous = runMarker.begin(build: BuildInfo.current ?? "unknown", now: Date())
        let v = ProcessInfo.processInfo.operatingSystemVersion
        appLog.info([("event", "start"), ("version", ZonepadKitVersion.value),
                     ("macos", "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"), ("pid", String(getpid()))])
        if case .abnormal(let started, let build, let reports) = previous {
            appLog.error(.ze901, [("started", AppLog.isoFormatter.string(from: started)), ("previous_build", build),
                                  ("crash_reports", String(reports.count))]
                             + reports.map { ("crash_report", $0.path) })
        }
        // normal first-launch UX: macOS shows its own Accessibility prompt once if not yet trusted
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)

        store = ConfigurationStore(url: ConfigurationLoader.defaultURL) { [weak self] result, _ in
            self?.configurationChanged(result)
        }
        store.log = appLog  // §21.2: ZE4xx and reload lines
        store.reload()
        let config = store.current
        appLog.level = config.logLevel
        L10n.language = config.language  // §24.5 ZP-89: before any menu, overlay or notice text
        let licenseService = LicenseService.app()  // started; nil in the free build
        license = licenseService
        service = PlacementService(accessibility: accessibility, displays: SystemDisplays(), feedback: SystemFeedback(),
                                   mover: ImmediateMover(), configuration: config)
        service.log = appLog  // §21.1: ZE103 · ZE301–304 · ZE307
        service.foreignWindowTools = { ConflictScanner.runningWindowTools() }  // §25.5: named in ZE306
        applyAnimation(config)
        overlay = OverlayController(configuration: config)
        overlay.prepare()  // §16.2: panels exist before the first prefix
        session = SessionController(service: service, overlay: overlay, feedback: service.feedback,
                                    clock: MonotonicClock.now, configuration: config)
        session.schedule = { DispatchQueue.main.async(execute: $0) }
        session.plate = plate
        session.pickerSource = SystemWindowPickerSource()  // §17.4: icons, AX titles, previews only if already allowed
        session.missionControl = MissionControlBridge()  // §20.2 stage A: labels on the real Mission Control
        session.layoutsURL = store.layoutsURL  // §16.17 / §16.18: the editors save here; the store watches it
        // runs on main whenever a configuration takes effect, which the session allows only while idle:
        // the window mover and the overlay's look (dim, label white, delay) never change mid-session
        session.configurationApplied = { [weak self] c in
            self?.applyAnimation(c)
            self?.overlay.configuration = c
            // re-review 2 Minors 3 · 4: a pending notice's key hint follows the reload
            self?.abnormalExitNotice?.setKeyboard(keyName: c.keys.notice?.name, prefixTwice: !c.showOnPrefix)
            self?.service.modes.configurationChanged()  // §23.1 `[window_mode]`
        }
        session.refreshDisplayCount()  // from here on handle() reads the cache, never AppKit
        // §18.8: after the trial without a key, zonepad chords pass through (the tap stays up for the notice)
        if let licenseService {
            session.tilingAllowed = { licenseService.allowsTiling }  // tap thread; lock-protected
            session.onBlockedChord = { [weak self] in self?.showTrialEndedNotice() }
        }
        tap = EventTapController { [weak self] event in  // tap thread
            guard let self else { return false }
            if self.prefixProbe.intercept(event) { return true }  // §25.5: the settings window's prefix test
            let swallow = self.session.handle(event)
            self.rescheduleTick()
            return swallow
        }
        tap.onDisabled = { [weak self] in self?.session.reset(); self?.rescheduleTick() }  // tap thread
        tap.log = appLog  // ZE201
        // effect side (main) → tap thread, e.g. ending a session whose monitor `0` has no captured window
        session.performOnInputThread = { [weak self] block in
            guard let self, let tap = self.tap else { return }
            tap.perform { block(); self.rescheduleTick() }
        }
        menu = MenuBarController(onReload: { [weak self] in self?.store.reload() },
                                 onOpenConfig: { [weak self] in self?.openConfig() },
                                 onQuit: { NSApp.terminate(nil) },
                                 pinsEnabled: { [weak self] in
                                     guard let service = self?.service else { return false }
                                     return MenuBarController.pinMenuChecked(pins: service.pins,
                                                                             configuration: service.configuration)
                                 },
                                 onTogglePins: { [weak self] in
                                     guard let service = self?.service else { return }
                                     MenuBarController.togglePins(service.pins, configuration: service.configuration)
                                 })
        menu.license = licenseMenu()
        menu.onEditSplit = { [weak self] in self?.session.openSplitEditor(nil) }  // §16.17
        menu.onMonitorOrder = { [weak self] in self?.session.openMonitorOrder() }  // §16.18
        menu.donationURL = ZonepadSupportConfig.donationURL  // §26.6: from the bundled support.json; nil = hidden
        menu.koFiURL = ZonepadSupportConfig.koFiURL
        for problem in ZonepadSupportConfig.shipped.problems {  // a wrong value is hidden, and said once here
            appLog.info([("event", "support-link-hidden"), ("reason", problem)])
        }
        menu.onBugReport = { [weak self] in self?.bugReport(code: nil) }  // §21.4 「버그 보고…」
        // §21.3: the ZE901 notice is a non-modal panel that never takes the keyboard, plus a menu item until answered;
        // the keyboard answer is `[keys] notice` on the monitor numbers, then return (report) / x (close) / esc (back)
        let exitNotice = AbnormalExitNotice(presenter: notices, keyName: config.keys.notice?.name,
                                            prefixTwice: !config.showOnPrefix,
                                            makeReport: { [weak self] in self?.bugReport(code: .ze901) })
        abnormalExitNotice = exitNotice
        exitNotice.onPendingChange = { [weak self] pending in self?.session.context.update { $0.noticePending = pending } }
        session.answerNotice = { [weak exitNotice] wantsReport in exitNotice?.answer(wantsReport) }
        menu.abnormalExitPending = { [weak exitNotice] in exitNotice?.pending ?? false }
        menu.onAbnormalExitReport = { [weak exitNotice] in exitNotice?.reportFromMenu() }
        setUpWindowModes()
        setUpSettings()
        commands = makeCommandHandler()
        startLicenseChecks()
        store.startWatching()
        // §16.19 ZP-48 step 0: Space changes are logged for placements in flight when `[debug] placement_trace` is on
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            self?.service.spaceDidChange()
            self?.service.modes.spaceChanged()  // §23.3: a locked window back from another Space is checked
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            // displays themselves are re-read at every action (ZP-03); the count feeds the tap thread
            self?.overlay.screensChanged()
            self?.overlay.prepare()
            self?.plate.screensChanged()
            self?.extraPlates.forEach { $0.screensChanged() }
            self?.session.refreshDisplayCount()
            self?.service.modes.displaysChanged()  // §23.3: a detached monitor's locks go, the others move along
            self?.appLog.info([("event", "monitors-changed"), ("count", String(NSScreen.screens.count))])
        }
        // §21.3: main-thread hangs, watched from the tap thread
        let dog = HangWatchdog(log: appLog)
        dog.start(on: tap)
        watchdog = dog
        exitNotice.present(previous)  // §21.3: returns at once (non-modal); nothing for a clean exit
        tap.perform { [weak self] in
            guard let self else { return }
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.checkPermissions() }
            RunLoop.current.add(timer, forMode: .common)
            self.permissionTimer = timer
            self.checkPermissions()
        }
    }

    // MARK: - conflict check (§25.5 ZP-94)

    /// This Mac's sources with the window mode in effect (main thread: the mode is read here).
    private func conflictScanner() -> ConflictScanner {
        var s = ConflictScanner.live()
        let saved = service?.modes.source == "saved" ? service?.modes.mode : nil  // nil = the config's
        s.windowMode = { saved }
        return s
    }

    /// Checks off main, kept for doctor; the log gets one `conflict-check` line and one line per high finding
    /// (source, kind, chord — nothing else) only when the result changed (review M8 · M9).
    private lazy var conflicts = ConflictMonitor(log: { [appLog] report in
        appLog.info([("event", "conflict-check"), ("summary", report.summary)])
        for f in report.findings where f.risk == .high {
            appLog.info([("event", "conflict"), ("source", f.source), ("kind", f.kind.rawValue),
                         ("chord", f.chord?.text ?? "-"), ("binding", f.binding ?? "-")])
        }
    })

    // MARK: - settings window (§24)

    /// Main thread, at launch: the window is made when first opened (menu 「설정…」 `cmd+,`, `zonepad settings`).
    private func setUpSettings() {
        let flag = recording
        session.passThrough = { flag.value }  // tap thread
        var env = SettingsEnvironment()
        env.displays = { [weak self] in self?.service.displays.displays() ?? [] }
        env.reload = { [weak self] in self?.store.reload() }
        env.overrideNote = { [weak self] id in self.flatMap { Self.overrideNote(id, service: $0.service) } }
        env.clearOverride = { [weak self] id, old, new in
            guard let service = self?.service else { return nil }
            return Self.clearOverride(id, old: old, new: new, service: service)
        }
        env.loginItemEnabled = { LoginItem.isEnabled }
        env.setLoginItem = { LoginItem.setEnabled($0) }
        env.openURL = { NSWorkspace.shared.open($0) }
        env.acknowledgementsURL = Bundle.main.url(forResource: "ThirdPartyNotices", withExtension: "txt")  // §29.3
        env.revealConfig = { [weak self] in self?.revealConfig() }
        env.makeReport = { [weak self] in self?.bugReport(code: nil) }
        env.previewNumbers = { [weak self] in self?.previewMonitorNumbers() }
        env.setRecording = { flag.value = $0 }
        env.checkConflicts = { [weak self] done in
            guard let self else { return }
            self.conflicts.check(self.conflictScanner(), configuration: self.store.current, done: done)
        }
        env.testPrefix = { [weak self] done in  // review M6: no verdict while the tap cannot hear keys
            guard let self, AXIsProcessTrusted(), self.tap?.isRunning == true else { return false }
            self.prefixProbe.arm(done)
            return true
        }
        env.beep = { NSSound.beep() }
        env.buildCommit = BuildInfo.current
        let model = SettingsModel(configURL: store.url, layoutsURL: store.layoutsURL, environment: env)
        settings = SettingsWindowController(model: model)
        menu.onOpenSettings = { [weak self] in self?.settings?.show() }
        menu.onAbout = { [weak self] in self?.settings?.show(tab: .support) }  // §26.6: version, build, the links
    }

    /// §24 controller note: saving a key in the window makes config the value again — only that key (one monitor's
    /// mode, not every saved mode), only when its value changed (the model calls this after the reload). Returns how
    /// to put the override back for the window's undo.
    static func clearOverride(_ id: String, old: SettingValue, new: SettingValue, service: PlacementService) -> (() -> Void)? {
        let pins = service.pins
        switch id {
        case "pinning.enabled":
            guard let was = pins.enabledOverride else { return nil }
            pins.enabledOverride = nil
            return { pins.enabledOverride = was }
        case "pinning.on_occupied":
            guard let was = pins.occupiedOverride else { return nil }
            pins.occupiedOverride = nil
            return { pins.occupiedOverride = was }
        case "window_mode.default":
            return service.modes.dropSaved()
        default:
            return nil
        }
    }

    /// The note a settings field shows while the menu or the CLI holds another value.
    private static func overrideNote(_ id: String, service: PlacementService) -> String? {
        switch id {
        case "pinning.enabled":
            return service.pins.enabledOverride.map { SettingsText.pinsOverrideNote(on: $0) }
        case "pinning.on_occupied":
            return service.pins.occupiedOverride.map { SettingsText.occupiedOverrideNote($0.rawValue) }
        case "window_mode.default":
            return service.modes.source == "saved" ? SettingsText.modeOverrideNote : nil
        default:
            return nil
        }
    }

    /// 「Show monitor numbers」: the monitor numbers for a moment, only while no session is on screen.
    private func previewMonitorNumbers() {
        guard session.isIdle else { NSSound.beep(); return }
        overlay.show(.observation(displays: service.orderedDisplays()))
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.session.isIdle else { return }
            self.overlay.hide()
        }
    }

    private func revealConfig() {
        let url = store.url
        if FileManager.default.fileExists(atPath: url.path) { NSWorkspace.shared.activateFileViewerSelecting([url]); return }
        openConfig()
    }

    // MARK: - window modes (§23)

    /// Main thread, at launch: locks from `locks.json` and saved modes from `modes.json` (both kept across restarts), the
    /// AX watcher, the overlay for the drag preview and HUDs, the mouse tap (only while a monitor is magnet or locked),
    /// the menu's 「창 모드」 and 「이 창 고정 풀기」.
    private func setUpWindowModes() {
        let modes = service.modes
        modes.locks = LockStore(url: LockStore.defaultURL)
        modes.modeStore = WindowModeStore(url: WindowModeStore.defaultURL)
        modes.mouseButtonDown = WindowModeService.systemMouseButtonDown
        modes.liveDisplays = SystemDisplays.liveDisplays  // §23.3: CG's list, ahead of AppKit's screens notification
        // §23.3: a reconfiguration's begin flag holds lock checks before macOS moves windows (and before AppKit hears)
        CGDisplayRegisterReconfigurationCallback(Self.displayReconfigured, Unmanaged.passUnretained(self).toOpaque())
        displayCallbackRegistered = true
        modes.watcher = AXWindowWatcher()
        modes.overlay = overlay
        modes.overlayAvailable = { [weak self] in !(self?.service.plateReservedBySession ?? true) }
        modes.onChange = { [weak self] in self?.windowModesChanged() }
        tap.mouseHandler = { [weak self] input in  // tap thread → main
            DispatchQueue.main.async { self?.service.modes.drag.handle(input) }
        }
        menu.windowMode = { [weak self] in self?.service.modes.mode ?? .normal }
        menu.onSetMode = { [weak self] mode in self?.service.modes.setMode(mode) }
        menu.onUnlockWindow = { [weak self] in
            guard let self else { return }
            if !self.service.modes.unlock(self.accessibility.focusedWindow()) { self.service.feedback.beep() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification,
                                                          object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self?.service.appTerminated(pid: app.processIdentifier)
        }
        modes.start()
    }

    private var displayCallbackRegistered = false

    /// CG display reconfiguration (any thread): every step — the begin flag first — holds lock checks on main.
    private static let displayReconfigured: CGDisplayReconfigurationCallBack = { _, _, info in
        guard let info else { return }
        let runtime = Unmanaged<AppController>.fromOpaque(info).takeUnretainedValue()
        DispatchQueue.main.async { runtime.service?.modes.displaysWillChange() }
    }

    /// Main thread: the menu icon follows the modes (§23.5); the mouse tap is up only while needed (§23.4).
    private func windowModesChanged() {
        menu?.modesChanged()
        updateMouseTap()
    }

    private func updateMouseTap() {
        guard let tap, let service else { return }
        let on = service.modes.needsMouse && AXIsProcessTrusted()
        if !on, service.modes.drag.isMouseDown { service.modes.mouseStopped() }  // a press it saw is never released
        tap.perform { tap.setMouseListening(on) }
    }

    // MARK: - license (§18)

    /// At launch and hourly: trial `lastSeen` forward, provider check every 24 h. None in the license-free build.
    private func startLicenseChecks() {
        guard LicenseState.isRequired, let service = license else { return }
        Task { await service.tick() }
        let timer = Timer(timeInterval: 3_600, repeats: true) { _ in Task { await service.tick() } }
        RunLoop.main.add(timer, forMode: .common)
        licenseTimer = timer
    }

    private func licenseMenu() -> LicenseMenu? {
        LicenseMenu.app(service: license, onEnterKey: { [weak self] in self?.enterLicenseKey() },
                        onDeactivate: { [weak self] in self?.deactivateLicense() }, portal: ZonepadLicenseConfig.portalURL)
    }

    /// Main thread.
    private func enterLicenseKey() {
        guard !licenseDialogOpen, let service = license else { return }
        licenseDialogOpen = true
        guard let key = LicenseDialogs.askKey(statusLine: service.menuLine) else { licenseDialogOpen = false; return }
        let box = WeakBox(self)
        Task {
            let outcome = await service.activate(key: key)
            DispatchQueue.main.async {
                box.value?.showLicenseOutcome(outcome, portal: ZonepadLicenseConfig.portalURL)
                box.value?.licenseDialogOpen = false
            }
        }
    }

    /// Main thread.
    private func deactivateLicense() {
        guard !licenseDialogOpen, let service = license else { return }
        licenseDialogOpen = true
        let box = WeakBox(self)
        Task {
            let outcome = await service.deactivate()
            DispatchQueue.main.async {
                box.value?.showLicenseOutcome(outcome, portal: nil)
                box.value?.licenseDialogOpen = false
            }
        }
    }

    /// Main thread (inside a main-queue block): non-modal, so the queue keeps running (review I1 remainder).
    private func showLicenseOutcome(_ outcome: LicenseOutcome, portal: URL?) {
        let shown = LicenseDialogs.notice(outcome, portal: portal)
        notices.show(shown.notice) { manage in
            if manage, let url = shown.portal { NSWorkspace.shared.open(url) }
        }
    }

    /// Main thread: a zonepad chord was let through after the trial — at most one notice an hour.
    private func showTrialEndedNotice() {
        guard !licenseDialogOpen else { return }
        if let last = lastTrialNotice, Date().timeIntervalSince(last) < 3_600 { return }
        lastTrialNotice = Date()
        licenseDialogOpen = true
        notices.show(LicenseDialogs.trialEnded) { [weak self] wantsKey in  // non-modal: it comes from a key press
            self?.licenseDialogOpen = false
            if wantsKey { self?.enterLicenseKey() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // §21.3: a normal quit (menu, `zonepad quit`, logout) removes the marker; only a second instance never wrote one
        if runMarker.previous != nil {
            appLog.info([("event", "quit")])
            runMarker.endCleanly()
        }
        watchdog?.stop()
        service?.mover.settleAll()  // a placement in flight still lands (`zonepad quit` / menu Quit mid-animation)
        service?.endLandings()  // §16.21: no correction after quit; enhanced UI turned back on where zonepad turned it off
        plate.hidePlate(fade: 0)
        extraPlates.forEach { $0.hidePlate(fade: 0) }
        tap?.stop()
        tap?.setMouseListening(false)
        if displayCallbackRegistered {
            CGDisplayRemoveReconfigurationCallback(Self.displayReconfigured, Unmanaged.passUnretained(self).toOpaque())
            displayCallbackRegistered = false
        }
        licenseTimer?.invalidate()
        listener?.stop()
        store?.stopWatching()
    }

    // MARK: - permission & Secure Input (§7.2) — tap thread

    private func checkPermissions() {
        let trusted = AXIsProcessTrusted()
        if trusted {
            if !tap.isRunning {
                tap.stop()
                if tap.start() { tapCreateFailureLogged = false }
                else if !tapCreateFailureLogged { tapCreateFailureLogged = true; appLog.error(.ze202) }  // §21.1
            }
        } else if tap.isRunning || !session.isIdle {
            tap.stop()  // release the keyboard at once when trust is lost, without waiting for main
            session.reset()
            rescheduleTick()
        }
        let secure = IsSecureEventInputEnabled()
        for code in permissionLog.codes(trusted: trusted, secureInput: secure) {  // §21.1: once per state change
            if code == .ze203 { appLog.warn(code, [("secure_input", "on")]) } else { appLog.error(code) }
        }
        // idle: no main-thread wakeup unless something the menu shows has changed
        guard permissionPosts.changed(PermissionState(trusted: trusted, secureInput: secure)) else { return }
        DispatchQueue.main.async { [weak self] in self?.refreshMenu(trusted: trusted, secureInput: secure) }
    }

    /// Tap thread only.
    private func rescheduleTick() {
        tickTimer?.invalidate()
        tickTimer = nil
        guard let deadline = session.deadline else { return }
        let delay = max(0, Double(deadline - MonotonicClock.now()) / 1000)
        let t = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            self?.session.tick()
            self?.rescheduleTick()
        }
        RunLoop.current.add(t, forMode: .common)
        tickTimer = t
    }

    // MARK: - configuration (§5.8)

    private func configurationChanged(_ result: Result<ZonepadConfiguration, ConfigError>) {
        // the session applies it when idle and hands it back through `configurationApplied` (mover, overlay)
        if case .success(let c) = result { appLog.level = c.logLevel }  // §21.2 `[debug] log_level`
        if case .success(let c) = result, c.language != L10n.language {  // §24.5 ZP-89: no restart
            L10n.language = c.language
            menu?.languageChanged()  // the icon's description and tooltip; the menu itself is rebuilt each time it opens
            abnormalExitNotice?.languageChanged()  // a notice on screen: title, text and buttons (review M3)
        }
        if case .success(let c) = result, let session, let tap { tap.perform { session.updateConfiguration(c) } }
        if case .success(let c) = result { conflicts.check(conflictScanner(), configuration: c) }  // §25.5: launch, settings change
        refreshMenu(trusted: AXIsProcessTrusted(), secureInput: IsSecureEventInputEnabled())
        settings?.refresh()  // §24.4: a hand edit shows in the open window (its error too)
    }

    /// Main thread, idle only: rebuilds the window mover when `animation.mode` / `duration_ms` change (§5.10).
    private func applyAnimation(_ c: ZonepadConfiguration) {
        defer {  // §32 ZP-110 (Advanced): plate cover and reveal fade follow every configuration, rebuilt mover or not
            plate.coverAlpha = c.plateCover
            for p in extraPlates { p.coverAlpha = c.plateCover }
            (service.mover as? AnimationCoordinator)?.revealFade = Double(c.revealFadeMs) / 1000
        }
        if let s = animationSetting, s.mode == c.animationMode, s.durationMs == c.animationDurationMs { return }
        service.mover.settleAll()
        animationSetting = (c.animationMode, c.animationDurationMs)
        service.mover = AnimationCoordinator(mode: c.animationMode, motion: SystemMotionSettings(),
                                             immediate: ImmediateMover(),
                                             ghost: GhostWindowAnimator(durationMs: c.animationDurationMs, plate: plate),
                                             live: LiveWindowAnimator(durationMs: c.animationDurationMs),
                                             bounce: LiveWindowAnimator(durationMs: RefusalBounce.legSpringMs),
                                             makeAnimator: { [weak self] mode in
            // §17.8: a batch's second, third … window travel beside the first (each its own ghost plate / frame clock)
            guard mode == .ghost, let self else { return LiveWindowAnimator(durationMs: c.animationDurationMs) }
            if self.extraPlates.count > 16 { self.extraPlates.removeFirst() }
            let plate = PlateController()
            plate.coverAlpha = self.plate.coverAlpha
            self.extraPlates.append(plate)
            return GhostWindowAnimator(durationMs: c.animationDurationMs, plate: plate)
        })
    }

    /// Main thread.
    private func refreshMenu(trusted: Bool, secureInput: Bool) {
        menu?.update(AppStatus(trusted: trusted, secureInput: secureInput, configError: store.lastError))
        service?.modes.permissionChanged()  // §23.3: locks get their AX watches once Accessibility is granted
        updateMouseTap()  // §23.4: the permission came or went
    }

    private func openConfig() {
        let url = store.url
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.open(url)
            return
        }
        var dir = url.deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: dir.path), dir.path != "/" { dir = dir.deletingLastPathComponent() }
        NSWorkspace.shared.activateFileViewerSelecting([dir])
    }

    // MARK: - CLI socket (§5.9)

    /// Starts the CLI socket before anything else. false = another instance owns it: this one terminates.
    /// Requests are answered on main once launch has set `commands`.
    private func startSocket() -> Bool {
        let box = WeakBox(self)
        let path = SocketTransport.defaultPath()
        let l = SocketListener(path: path) { request in
            guard CommandHandler.repliesLater(request) else {
                return DispatchQueue.main.sync { box.value?.commands?.handle(request) ?? Self.gone }
            }
            // ZP-57 step 0: the probe runs on main in steps; this socket thread waits for its reply
            let result = ReplyBox()
            DispatchQueue.main.async {
                guard let commands = box.value?.commands else { result.put(Self.gone); return }
                commands.handle(request) { result.put($0) }
            }
            return result.wait(seconds: Self.lateReplyTimeout)
                ?? ZonepadResponse(ok: false, message: "timed out waiting for the app; see ~/Library/Logs/Zonepad/")
        }
        do {
            try l.start()
            listener = l
        } catch {
            if case .io(let m) = error, m == "already running" {
                FileHandle.standardError.write(Data("zonepad: another instance is running (\(path))\n".utf8))
                DispatchQueue.main.async { NSApp.terminate(nil) }
                return false
            }
            FileHandle.standardError.write(Data("zonepad: CLI socket unavailable: \(error)\n".utf8))
        }
        return true
    }

    private func makeCommandHandler() -> CommandHandler {
        let handler = CommandHandler(service: service, reload: { [weak self] in self?.reloadResponse() ?? Self.gone },
                       doctor: { [weak self] in self?.doctorResponse() ?? Self.gone },
                       quit: { DispatchQueue.main.async { NSApp.terminate(nil) } }, buildCommit: BuildInfo.current,
                       missionControlDump: { [weak self] options, reply in
                           MissionControlProbe.run(options: options, buildCommit: BuildInfo.current, windows: {
                               guard let self else { return MCProbeWindowContext(windows: [], titles: [:], displays: []) }
                               let list = self.accessibility.visibleWindows()
                               return MCProbeWindowContext(windows: list, titles: SystemWindowPickerSource().titles(for: list),
                                                           displays: self.service.orderedDisplays())
                           }, completion: reply)
                       }, license: license,
                       openSplitEditor: { [weak self] key in self?.session.openSplitEditor(key) },  // §16.17
                       layoutsURL: store.layoutsURL,  // §16.18
                       openURL: { NSWorkspace.shared.open($0) })  // §26.1 ZP-67 `zonepad support`
        handler.lastExit = { [weak self] in self?.runMarker.previous }  // §21.3 doctor `last_exit:`
        handler.openSettings = { [weak self] in self?.settings?.show() }  // §24.1 `zonepad settings`
        handler.configURL = store.url  // §24.5 `zonepad language en|ko`
        handler.qcWindows = { [weak self] kinds, reply in  // §25.4 `zonepad debug qc-windows`
            guard let self else { reply(Self.gone); return }
            let runner = QCRunner()
            runner.findWindow = { [weak self] pid in
                guard let ax = self?.accessibility, let snap = ax.visibleWindows().first(where: { $0.pid == pid }) else { return nil }
                return ax.window(for: snap)
            }
            runner.place = { [weak self] address, window in self?.service.place(address, window: window) ?? .noWindow }
            // the test windows' placements never become the user's `tab` or magnet base split (fix round 2 N2)
            runner.helperStarted = { [weak self] pid in self?.service.unrecordedPIDs.insert(pid) }
            runner.helperGone = { [weak self] pid in
                self?.service.unrecordedPIDs.remove(pid)
                self?.service.appTerminated(pid: pid)
            }
            runner.run(kinds) { results in
                reply(ZonepadResponse(ok: results.allSatisfy(\.passed), message: QCCheck.report(results)))
            }
        }
        handler.makeReport = { [weak self] since, out in  // §21.4 `zonepad report`
            guard let self else { return Self.gone }
            switch self.buildReport(since: since, out: out) {
            case .success(let r):
                NSWorkspace.shared.activateFileViewerSelecting([r.zip])
                return ZonepadResponse(ok: true, message: r.text)
            case .failure(let e):
                return ZonepadResponse(ok: false, message: "report failed: \(e.message)", code: .ze999)
            }
        }
        return handler
    }

    // MARK: - report (§21.4 · §21.5)

    /// Main thread. The zip with this app's doctor output and monitors in zonepad's order.
    private func buildReport(since: TimeInterval, out: URL?) -> Result<ReportResult, ReportError> {
        let builder = ReportBuilder(log: appLog.url, placementLog: PlacementTrace.defaultURL, configURL: store.url,
                                    marker: runMarker,
                                    doctor: { [weak self] in self?.commands?.handle(.doctor).message ?? "doctor unavailable" },
                                    environment: .current(build: BuildInfo.current, displays: service.orderedDisplays()))
        do { return .success(try builder.build(since: since, out: out)) }
        catch let e as ReportError { return .failure(e) }
        catch { return .failure(ReportError("\(error)")) }
    }

    /// Main thread: 「버그 보고…」 and the ZE901 notice — the zip shown in Finder, then the bug form with build, macOS
    /// and the code filled in when `[report] issues_repo` is set, else the guideline (issue link 예정 until §21.6).
    private func bugReport(code: ErrorCode?) {
        switch buildReport(since: ReportRequest.defaultSince, out: nil) {
        case .failure(let e):
            notices.show(DiagnosticDialogs.reportFailed(e.message)) { _ in }  // non-modal (Task 9 fix 1)
        case .success(let r):
            NSWorkspace.shared.activateFileViewerSelecting([r.zip])
            let v = ProcessInfo.processInfo.operatingSystemVersion
            if let url = IssueURL.make(repo: store.current.reportIssuesRepo, build: BuildInfo.current ?? "unknown",
                                       macOS: "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)", code: code) {
                NSWorkspace.shared.open(url)
            } else if let guide = Bundle.main.url(forResource: "BUG_REPORTING", withExtension: "md") {
                NSWorkspace.shared.open(guide)
            }
        }
    }

    private static let gone = ZonepadResponse(ok: false, message: "zonepad is shutting down")
    /// Under the CLI's own wait for `debug` requests (`CLIParser.lateReplyTimeout`).
    private static let lateReplyTimeout: TimeInterval = 25

    private func reloadResponse() -> ZonepadResponse {
        switch store.reload() {
        case .success:
            let extra = store.warnings.map { "\nwarning: \($0)" }.joined()
            return ZonepadResponse(ok: true, message: "reloaded \(store.url.path)" + extra)
        case .failure(let e):
            return ZonepadResponse(ok: false, message: "\(AppStatus.configErrorText(e, in: .en)): \(e.message) — previous configuration kept",
                                   code: e.code)
        }
    }

    private func doctorResponse() -> ZonepadResponse {
        var lines = ["zonepad doctor (app)"]
        lines.append("Accessibility: \(AXIsProcessTrusted() ? "trusted" : "not trusted")")
        lines.append("Secure Input: \(IsSecureEventInputEnabled() ? "on" : "off")")
        lines.append("event tap: \(tap.isRunning ? "running" : "stopped")")
        lines.append(CommandHandler.prefixLatencyLine(session.lastPrefixLatencyMs, delayedMs: session.lastPrefixDelayMs))
        lines.append(CommandHandler.wildcardLine(store.current))
        lines.append(CommandHandler.settingsLine(store.current))  // §24: what the settings window changed, in effect
        lines.append(CommandHandler.windowModeLine(service.modes.mode, source: service.modes.source,
                                                   mouse: tap.isMouseListening))  // §23
        if let e = store.lastError {
            lines.append("config: \(AppStatus.configErrorText(e, in: .en)) \(e.code.rawValue): \(e.message) (\(store.url.path)) — previous configuration in use")
        } else {
            lines.append("config: ok (\(store.url.path))")
        }
        lines += store.warnings.map { "config warning: \($0)" }
        let conflicts = ShortcutAudit.conflicts(configuration: store.current, system: SystemShortcuts.current())
        lines += conflicts.isEmpty ? ["conflicts: none"] : conflicts.map { "conflict: \($0.binding) \($0.chord.text) with \($0.with)" }
        // §25.5 ZP-94: other key remappers and window managers (the list: `zonepad doctor --conflicts`)
        lines.append(self.conflicts.doctorLine)  // the latest off-main result; a fresh one for the next doctor (review M8)
        self.conflicts.check(conflictScanner(), configuration: store.current, rescanInstalled: false)
        if let w = CommandHandler.specialCharacterLine(store.current) { lines.append(w) }  // §20.1
        return ZonepadResponse(ok: true, message: lines.joined(separator: "\n"))
    }
}
