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

private final class SendableBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

/// Wires Config → Service → Session → Tap + SocketListener + MenuBar. Everything runs on the main thread.
final class AppController: NSObject, NSApplicationDelegate {
    private var store: ConfigurationStore!
    private var accessibility = SystemAccessibility()
    private var service: PlacementService!
    private var overlay: OverlayController!
    private var session: SessionController!
    private var tap: EventTapController!
    private var listener: SocketListener?
    private var menu: MenuBarController!
    private var permissionTimer: Timer?
    private var tickTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // normal first-launch UX: macOS shows its own Accessibility prompt once if not yet trusted
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)

        store = ConfigurationStore(url: ConfigurationLoader.defaultURL) { [weak self] result, _ in
            self?.configurationChanged(result)
        }
        store.reload()
        let config = store.current
        service = PlacementService(accessibility: accessibility, displays: SystemDisplays(), feedback: SystemFeedback(),
                                   mover: ImmediateMover(), configuration: config)
        overlay = OverlayController(configuration: config)
        session = SessionController(service: service, overlay: overlay, feedback: service.feedback,
                                    clock: MonotonicClock.now, configuration: config)
        session.schedule = { DispatchQueue.main.async(execute: $0) }
        tap = EventTapController { [weak self] event in
            guard let self else { return false }
            let swallow = self.session.handle(event)
            self.rescheduleTick()
            return swallow
        }
        tap.onDisabled = { [weak self] in self?.session.reset(); self?.rescheduleTick() }
        menu = MenuBarController(onReload: { [weak self] in self?.store.reload() },
                                 onOpenConfig: { [weak self] in self?.openConfig() },
                                 onQuit: { NSApp.terminate(nil) })
        startSocket()
        store.startWatching()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.overlay.screensChanged()  // displays themselves are re-read at every action (ZP-03)
        }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.checkPermissions() }
        RunLoop.main.add(timer, forMode: .common)
        permissionTimer = timer
        checkPermissions()
    }

    func applicationWillTerminate(_ notification: Notification) {
        tap?.stop()
        listener?.stop()
        store?.stopWatching()
    }

    // MARK: - permission & Secure Input (§7.2)

    private func checkPermissions() {
        let trusted = AXIsProcessTrusted()
        if trusted {
            if !tap.isRunning { tap.stop(); tap.start() }
        } else if tap.isRunning || !session.isIdle {
            tap.stop()  // release the keyboard at once when trust is lost
            session.reset()
            rescheduleTick()
        }
        refreshMenu(trusted: trusted)
    }

    private func rescheduleTick() {
        tickTimer?.invalidate()
        tickTimer = nil
        guard let deadline = session.deadline else { return }
        let delay = max(0, Double(deadline - MonotonicClock.now()) / 1000)
        let t = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            self?.session.tick()
            self?.rescheduleTick()
        }
        RunLoop.main.add(t, forMode: .common)
        tickTimer = t
    }

    // MARK: - configuration (§5.8)

    private func configurationChanged(_ result: Result<ZonepadConfiguration, ConfigError>) {
        if case .success(let c) = result {
            session?.updateConfiguration(c)
            overlay?.configuration = c
        }
        refreshMenu(trusted: AXIsProcessTrusted())
    }

    private func refreshMenu(trusted: Bool) {
        menu?.update(AppStatus(trusted: trusted, secureInput: IsSecureEventInputEnabled(), configError: store.lastError))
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

    private func startSocket() {
        let handler = CommandHandler(service: service, reload: { [weak self] in self?.reloadResponse() ?? Self.gone },
                                     doctor: { [weak self] in self?.doctorResponse() ?? Self.gone },
                                     quit: { DispatchQueue.main.async { NSApp.terminate(nil) } })
        let box = SendableBox(handler)
        let path = SocketTransport.defaultPath()
        let l = SocketListener(path: path) { request in
            DispatchQueue.main.sync { box.value.handle(request) }
        }
        do {
            try l.start()
            listener = l
        } catch {
            if case .io(let m) = error, m == "already running" {
                FileHandle.standardError.write(Data("zonepad: another instance is running (\(path))\n".utf8))
                DispatchQueue.main.async { NSApp.terminate(nil) }
            } else {
                FileHandle.standardError.write(Data("zonepad: CLI socket unavailable: \(error)\n".utf8))
            }
        }
    }

    private static let gone = ZonepadResponse(ok: false, message: "zonepad is shutting down")

    private func reloadResponse() -> ZonepadResponse {
        switch store.reload() {
        case .success:
            let extra = store.warnings.map { "\nwarning: \($0)" }.joined()
            return ZonepadResponse(ok: true, message: "reloaded \(store.url.path)" + extra)
        case .failure(let e):
            return ZonepadResponse(ok: false, message: "\(AppStatus.configErrorText(e)): \(e.message) — previous configuration kept")
        }
    }

    private func doctorResponse() -> ZonepadResponse {
        var lines = ["zonepad doctor (app)"]
        lines.append("Accessibility: \(AXIsProcessTrusted() ? "trusted" : "not trusted")")
        lines.append("Secure Input: \(IsSecureEventInputEnabled() ? "on" : "off")")
        lines.append("event tap: \(tap.isRunning ? "running" : "stopped")")
        if let e = store.lastError {
            lines.append("config: \(AppStatus.configErrorText(e)): \(e.message) (\(store.url.path)) — previous configuration in use")
        } else {
            lines.append("config: ok (\(store.url.path))")
        }
        lines += store.warnings.map { "config warning: \($0)" }
        let conflicts = ShortcutAudit.conflicts(configuration: store.current, system: SystemShortcuts.current())
        lines += conflicts.isEmpty ? ["conflicts: none"] : conflicts.map { "conflict: \($0.binding) \($0.chord.text) with \($0.with)" }
        return ZonepadResponse(ok: true, message: lines.joined(separator: "\n"))
    }
}
