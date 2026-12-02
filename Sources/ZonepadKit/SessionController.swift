import Foundation
import ZonepadCore

/// Thread-safe display count read by `handle()` off the main thread (nil = not cached).
public final class DisplayCountCache: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Int?
    public init() {}
    public var value: Int? {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}

/// What the effect side knows about the running session, read by `handle()` on the input thread (spec §16).
/// The effect side writes it: the current monitor once the target is captured at `.beginSession`, the recent
/// presets (§16.9) at `.beginSession` and after each placement. Later v1.1 tasks extend it.
public final class SessionContextCache: @unchecked Sendable {
    public struct Values: Equatable, Sendable {
        /// 1-based index of the monitor holding the captured window; nil before capture or without a window.
        public var currentMonitor: Int?
        public var recentPresets: [Int: PresetKey] = [:]
        public var lastPreset: PresetKey?
        public init() {}
    }
    private let lock = NSLock()
    private var stored = Values()
    public init() {}
    public var value: Values {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
    /// Read-modify-write under one lock.
    public func update(_ body: (inout Values) -> Void) {
        lock.lock(); defer { lock.unlock() }
        body(&stored)
    }
    public func context(monitorCount: Int) -> InputContext {
        let v = value
        return InputContext(monitorCount: monitorCount, currentMonitor: v.currentMonitor,
                            recentPresets: v.recentPresets, lastPreset: v.lastPreset)
    }
}

/// Runs the keyboard flow: `InputMachine` decides synchronously (swallow or pass), the resulting
/// effects (AX, overlay, beeps) run through `schedule` so an event-tap callback never blocks on them.
/// The target window is captured once at `.beginSession` and never re-queried during a session (§5.2).
///
/// Threading: `handle`, `tick`, `reset` and `updateConfiguration` are confined to one thread (the tap
/// thread in the app); effect blocks run wherever `schedule` sends them (main in the app). `handle`
/// makes no AppKit/AX call when `displayCount` is cached.
public final class SessionController {
    public let service: PlacementService
    let overlay: OverlayPort
    let feedback: FeedbackPort
    let clock: () -> Millis

    /// Runs effect work in order; inline by default (tests), `DispatchQueue.main.async` in the app.
    public var schedule: (@escaping () -> Void) -> Void = { $0() }
    /// When set, `handle` reads the monitor count from here instead of querying `DisplayPort`.
    public let displayCount = DisplayCountCache()
    /// Session context `handle` passes to the machine; written on the effect side.
    public let context = SessionContextCache()
    /// Effect side (main in the app): runs each time a configuration takes effect, i.e. only while idle.
    public var configurationApplied: ((ZonepadConfiguration) -> Void)?
    /// Zone preview plate (§5.4 미리보기 판); nil = no plate (tests that do not look at it). Effect side.
    public var plate: PlatePort?
    /// macOS 「동작 줄이기」 for the plate (read at each use). Effect side.
    public var motion: MotionSettings = SystemMotionSettings()
    /// Effect side → input thread: runs a block where `handle` runs (inline by default, `tap.perform` in the
    /// app). Used when the effect side cannot carry a stage out, so the machine does not keep swallowing keys.
    public var performOnInputThread: (@escaping () -> Void) -> Void = { $0() }

    private var machine: InputMachine
    /// Latest configuration received; the machine and the service apply it only when idle.
    private var latest: ZonepadConfiguration
    /// Input thread: counts sessions, so a cancel request from an older session's effects is ignored.
    private var sessionSerial = 0
    // effect-side state: touched only inside scheduled blocks
    private var target: WindowPort?
    /// The captured window's frame, resizability and full-screen state, read once per session at the first preview.
    private var targetGeometry: (frame: Rect, resizable: Bool, fullScreen: Bool)??
    private var scene: OverlayScene?
    /// Frame this session last gave the plate; nil = the session shows no plate.
    private var plateTarget: Rect?

    public init(service: PlacementService, overlay: OverlayPort, feedback: FeedbackPort,
                clock: @escaping () -> Millis, configuration: ZonepadConfiguration) {
        self.service = service; self.overlay = overlay; self.feedback = feedback; self.clock = clock
        self.machine = InputMachine(configuration: configuration)
        self.latest = configuration
        service.configuration = configuration
    }

    public var deadline: Millis? { machine.deadline }
    public var isIdle: Bool { machine.stage == .idle }

    /// Returns whether the key event must be swallowed.
    @discardableResult
    public func handle(_ event: InputEvent) -> Bool {
        // monitor count only matters inside modal stages; idle keystrokes stay cheap
        let idle = machine.stage == .idle
        let count = idle ? 0 : (displayCount.value ?? service.displays.displays().count)
        let result = machine.handle(event, context: idle ? InputContext(monitorCount: 0) : context.context(monitorCount: count))
        if result.effects.contains(.beginSession) { sessionSerial += 1 }
        if !result.effects.isEmpty {
            let effects = result.effects
            let config = machine.configuration
            let serial = sessionSerial
            schedule { [weak self] in self?.run(effects, configuration: config, session: serial) }
        }
        return result.swallow
    }

    public func tick() { handle(.tick(at: clock())) }

    /// Re-reads the display count into the cache; call where `DisplayPort` may be queried (main).
    public func refreshDisplayCount() { displayCount.value = service.displays.displays().count }

    /// Applies at once when idle; during a session it waits until the session ends.
    public func updateConfiguration(_ configuration: ZonepadConfiguration) {
        latest = configuration
        machine.updateConfiguration(configuration)
        if machine.stage == .idle {
            schedule { [weak self] in self?.apply(configuration) }
        }
    }

    /// Back to idle without placing (event tap disabled, permission lost): a keyUp may have been lost.
    /// Keys whose keyDown was swallowed keep their keyUp swallowed.
    public func reset() {
        machine.reset(configuration: latest)
        let config = latest
        schedule { [weak self] in
            guard let self else { return }
            self.endSession(configuration: config)
        }
    }

    /// Input thread: ends session `serial` if it is still the running one (its effects found no target).
    private func cancel(session serial: Int) {
        guard serial == sessionSerial else { return }
        let effects = machine.cancel()
        guard !effects.isEmpty else { return }
        let config = machine.configuration
        schedule { [weak self] in self?.run(effects, configuration: config, session: serial) }
    }

    // MARK: - effects

    /// Effect side: nothing to show for this stage (no captured window for monitor `0`, display gone):
    /// beep, hide, and end the session on the input thread instead of letting it swallow keys until the timeout.
    private func abandon(session serial: Int) {
        feedback.beep()
        hide()
        performOnInputThread { [weak self] in self?.cancel(session: serial) }
    }

    private func run(_ effects: [InputEffect], configuration: ZonepadConfiguration, session serial: Int) {
        var rejected: Set<Int>?
        for effect in effects {
            switch effect {
            case .beginSession:
                // a running window animation ends at its final state before the new target is read (§5.10)
                service.mover.settleAll()
                hidePlate(configuration)
                service.plateReservedBySession = true
                target = service.accessibility.focusedWindow()
                targetGeometry = nil
                scene = nil
                if displayCount.value != nil { refreshDisplayCount() }
                let current = target.flatMap { service.currentMonitorIndex(of: $0) }
                context.update { $0.currentMonitor = current }
                refreshRecentPresets()
            case .showObservation:
                show(.observation(displays: service.orderedDisplays()))
            case .showPresets(let choice):
                hidePlate(configuration)
                guard let display = display(for: choice) else { abandon(session: serial); continue }
                // the tile marked `(tab)` is the preset the machine picks on tab (same rule, same context)
                let recent = context.context(monitorCount: 0).recentPreset(for: choice, presets: configuration.presets)
                show(.presets(display: display, presets: configuration.presets, recent: recent))
            case .showZones(let choice, let preset):
                hidePlate(configuration)  // nothing pressed yet: session start, or right after a reject
                guard let s = zonesScene(choice, preset, lit: [], pending: [], configuration: configuration) else {
                    abandon(session: serial); continue
                }
                show(s)
            case .preview(let choice, let preset, let zones, let pending):
                guard let s = zonesScene(choice, preset, lit: zones, pending: pending, configuration: configuration) else {
                    hidePlate(configuration); continue
                }
                show(s)
                updatePlate(choice, preset, zones: zones, configuration: configuration)
            case .hideOverlay:
                hidePlate(configuration)
                hide()
            case .reject(let reason):
                feedback.beep()
                if case .notRectangle(let zones) = reason { rejected = zones }
            case .place(let address):
                // the window goes where the plate is on screen now (§5.10); a ghost travel takes the plate over
                let visualFrom = plateTarget == nil ? nil : plate?.plateFrame
                hidePlate(configuration)
                service.plateReservedBySession = false  // the session's own move: the plate is free to travel
                _ = service.place(address, window: target, visualFrom: visualFrom)
                refreshRecentPresets()
            case .focusMonitor(let choice):
                _ = service.focusMonitor(choice, from: target)
            case .focus(let direction):
                _ = service.focus(direction)
            case .previewFavorite, .showHints, .focusHint:
                break  // v1.1 scenes and hint focus land with plan Task 3 (spec §16.3, §16.4)
            case .endSession:
                endSession(configuration: configuration)
            }
        }
        // the red mark lands on the scene shown after the reject (the machine re-emits `.showZones`)
        if let rejected, case .zones(let d, let g, let f, let lit, let pending, _) = scene {
            show(.zones(display: d, grid: g, frames: f, lit: lit, pending: pending, rejected: rejected))
        }
    }

    /// Effect side: copies the service's recent presets (§16.9), keyed by the current monitor order.
    private func refreshRecentPresets() {
        let snapshot = service.recent.snapshot(orderedDisplayIDs: service.orderedDisplays().map(\.id))
        context.update { $0.recentPresets = snapshot.byIndex; $0.lastPreset = snapshot.last }
    }

    private func endSession(configuration: ZonepadConfiguration) {
        context.update { $0.currentMonitor = nil }  // the next session's window is not captured yet
        hidePlate(configuration)
        service.plateReservedBySession = false
        target = nil
        targetGeometry = nil
        hide()
        apply(configuration)
    }

    private func apply(_ configuration: ZonepadConfiguration) {
        service.configuration = configuration
        configurationApplied?(configuration)
    }

    // MARK: - preview plate (§5.4, §5.10)

    /// Spring only when the window move animates: `none` or Reduce Motion → set at once, hidden at once.
    private func platesSpring(_ configuration: ZonepadConfiguration) -> Bool {
        configuration.animationMode != .none && !motion.reduceMotion
    }

    /// The plate sits exactly where placement would put the window: the planner's target for the shown
    /// (rectangular) zones, or for a window that cannot be resized the target origin with its own size.
    /// Not shown while the overlay is held back by `overlay_delay_ms`.
    private func updatePlate(_ choice: MonitorChoice, _ preset: PresetKey, zones: Set<Int>,
                             configuration: ZonepadConfiguration) {
        guard let plate else { return }
        guard overlay.isPresented, !zones.isEmpty, let g = geometry(), !g.fullScreen else {
            hidePlate(configuration); return
        }
        let ordered = service.orderedDisplays()
        let current = MonitorOrdering.index(containing: (g.frame.midX, g.frame.midY), in: ordered)
        guard let t = try? PlacementPlanner.target(
            for: ZoneAddress(monitor: choice, preset: preset, zones: zones), displays: ordered,
            currentIndex: current, configuration: configuration).frame
        else { hidePlate(configuration); return }
        let frame = g.resizable ? t : Rect(x: t.x, y: t.y, width: g.frame.width, height: g.frame.height)
        if frame == plateTarget, plate.plateFrame != nil { return }  // same shape (e.g. a pending key); still on screen
        plateTarget = frame
        let settling = platesSpring(configuration) ? Double(configuration.animationDurationMs) / 1000 : 0
        plate.showPlate(frame, appearFrom: g.frame, settling: settling)
    }

    private func hidePlate(_ configuration: ZonepadConfiguration) {
        guard plateTarget != nil else { return }
        plateTarget = nil
        plate?.hidePlate(fade: platesSpring(configuration) ? 0.1 : 0)
    }

    private func geometry() -> (frame: Rect, resizable: Bool, fullScreen: Bool)? {
        if let cached = targetGeometry { return cached }
        let g = target.flatMap { w in w.frame.map { (frame: $0, resizable: w.isResizable, fullScreen: w.isFullScreen) } }
        targetGeometry = .some(g)
        return g
    }

    private func show(_ s: OverlayScene) {
        scene = s
        overlay.show(s)
    }

    private func hide() {
        scene = nil
        overlay.hide()
    }

    private func display(for choice: MonitorChoice) -> DisplayInfo? {
        let ordered = service.orderedDisplays()
        let index: Int?
        switch choice {
        case .index(let i): index = i
        case .current: index = target.flatMap { service.currentMonitorIndex(of: $0) }
        }
        guard let i = index, i >= 1, i <= ordered.count else { return nil }
        return ordered[i - 1]
    }

    private func zonesScene(_ choice: MonitorChoice, _ preset: PresetKey, lit: Set<Int>, pending: Set<Int>,
                            configuration: ZonepadConfiguration) -> OverlayScene? {
        guard let display = display(for: choice), let grid = configuration.presets[preset] else { return nil }
        var frames: [Int: Rect] = [:]
        for zone in grid.zones {
            guard let cells = grid.cells(of: zone) else { continue }
            frames[zone] = LayoutEngine.frame(for: cells, in: grid, usable: display.visibleFrame, gap: configuration.gap)
        }
        return .zones(display: display, grid: grid, frames: frames, lit: lit, pending: pending, rejected: [])
    }
}
