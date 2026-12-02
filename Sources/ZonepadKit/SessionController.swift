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
    /// Effect side (main in the app): runs each time a configuration takes effect, i.e. only while idle.
    public var configurationApplied: ((ZonepadConfiguration) -> Void)?

    private var machine: InputMachine
    /// Latest configuration received; the machine and the service apply it only when idle.
    private var latest: ZonepadConfiguration
    // effect-side state: touched only inside scheduled blocks
    private var target: WindowPort?
    private var scene: OverlayScene?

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
        let count = machine.stage == .idle ? 0 : (displayCount.value ?? service.displays.displays().count)
        let result = machine.handle(event, monitorCount: count)
        if !result.effects.isEmpty {
            let effects = result.effects
            let config = machine.configuration
            schedule { [weak self] in self?.run(effects, configuration: config) }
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
    public func reset() {
        machine = InputMachine(configuration: latest)
        let config = latest
        schedule { [weak self] in
            guard let self else { return }
            self.endSession(configuration: config)
        }
    }

    // MARK: - effects

    private func run(_ effects: [InputEffect], configuration: ZonepadConfiguration) {
        var rejected: Set<Int>?
        for effect in effects {
            switch effect {
            case .beginSession:
                // a running window animation ends at its final state before the new target is read (§5.10)
                (service.mover as? AnimationCoordinator)?.settleAll()
                target = service.accessibility.focusedWindow()
                scene = nil
                if displayCount.value != nil { refreshDisplayCount() }
            case .showObservation:
                show(.observation(displays: service.orderedDisplays()))
            case .showPresets(let choice):
                guard let display = display(for: choice) else { feedback.beep(); hide(); continue }
                show(.presets(display: display, presets: configuration.presets))
            case .showZones(let choice, let preset):
                guard let s = zonesScene(choice, preset, lit: [], pending: [], configuration: configuration) else {
                    feedback.beep(); hide(); continue
                }
                show(s)
            case .preview(let choice, let preset, let zones, let pending):
                guard let s = zonesScene(choice, preset, lit: zones, pending: pending, configuration: configuration) else { continue }
                show(s)
            case .hideOverlay:
                hide()
            case .reject(let reason):
                feedback.beep()
                if case .notRectangle(let zones) = reason { rejected = zones }
            case .place(let address):
                _ = service.place(address, window: target)
            case .focusMonitor(let choice):
                _ = service.focusMonitor(choice, from: target)
            case .focus(let direction):
                _ = service.focus(direction)
            case .endSession:
                endSession(configuration: configuration)
            }
        }
        // the red mark lands on the scene shown after the reject (the machine re-emits `.showZones`)
        if let rejected, case .zones(let d, let g, let f, let lit, let pending, _) = scene {
            show(.zones(display: d, grid: g, frames: f, lit: lit, pending: pending, rejected: rejected))
        }
    }

    private func endSession(configuration: ZonepadConfiguration) {
        target = nil
        hide()
        apply(configuration)
    }

    private func apply(_ configuration: ZonepadConfiguration) {
        service.configuration = configuration
        configurationApplied?(configuration)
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
