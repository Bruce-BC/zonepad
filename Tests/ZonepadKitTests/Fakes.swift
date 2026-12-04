import Foundation
import ZonepadCore
@testable import ZonepadKit

/// The app a fake window belongs to: its `AXEnhancedUserInterface` (nil = absent) and every value set on it.
final class FakeAppState {
    var enhancedUI: Bool?
    var enhancedUISets: [Bool] = []
    init(enhancedUI: Bool? = nil) { self.enhancedUI = enhancedUI }
}

final class FakeWindow: WindowPort {
    var frame: Rect?
    var isFullScreen = false
    /// §16.22: false = `AXFullScreen` cannot be read (`fullScreenAttribute` nil).
    var fullScreenReadable = true
    var fullScreenAttribute: Bool? { fullScreenReadable ? isFullScreen : nil }
    var isResizable = true
    var pid: Int32
    var setFrameCalls: [Rect] = []
    /// §16.21: the order of each `setFrame`, and every AX request in sequence.
    var setFrameOrders: [FrameOrder] = []
    var requests: [FrameStep] = []
    var setOriginCalls: [(Double, Double)] = []
    var focusCalls = 0
    var exitFullScreenCalls = 0
    /// Runs inside `exitFullScreen` (e.g. to leave full screen and jump to the windowed frame).
    var onExitFullScreen: (() -> Void)?
    /// Runs inside `setFrame` (e.g. to advance a fake clock as a slow AX call would).
    var onSetFrame: ((Rect) -> Void)?
    /// §16.21 behaviours (Chromium): the next N `setFrame` calls drop their size / position requests; with
    /// `applyDelay` + `scheduler` each request takes effect that many (scheduler) seconds later.
    var ignoreSizeCalls = 0
    var ignorePositionCalls = 0
    var applyDelay: Double?
    weak var scheduler: ManualScheduler?
    var app = FakeAppState()
    init(frame: Rect?, pid: Int32 = 100) { self.frame = frame; self.pid = pid }
    func setFrame(_ r: Rect) { setFrame(r, order: .sizeFirst, afterStep: nil) }
    func setFrame(_ r: Rect, order: FrameOrder, afterStep: ((FrameStep) -> Void)?) {
        setFrameCalls.append(r); setFrameOrders.append(order)
        let dropSize = ignoreSizeCalls > 0, dropPosition = ignorePositionCalls > 0
        if dropSize { ignoreSizeCalls -= 1 }
        if dropPosition { ignorePositionCalls -= 1 }
        for step in order.steps {
            requests.append(step)
            let dropped = step == .size ? dropSize : dropPosition
            if !dropped {
                let apply = { [weak self] in
                    guard let self, var f = self.frame else { return }
                    if step == .size { f.width = r.width; f.height = r.height } else { f.x = r.x; f.y = r.y }
                    self.frame = f
                }
                if let d = applyDelay, let scheduler { scheduler.schedule(d, apply) } else { apply() }
            }
            afterStep?(step)
        }
        onSetFrame?(r)
    }
    func setOrigin(x: Double, y: Double) {
        setOriginCalls.append((x, y))
        if var f = frame { f.x = x; f.y = y; frame = f }
    }
    func focus() { focusCalls += 1 }
    func exitFullScreen() { exitFullScreenCalls += 1; onExitFullScreen?() }
    var enterFullScreenCalls = 0
    /// The frame each `enterFullScreen` was asked at (where the window goes full screen).
    var enterFullScreenFrames: [Rect?] = []
    func enterFullScreen() { enterFullScreenCalls += 1; enterFullScreenFrames.append(frame); isFullScreen = true }
    var appEnhancedUserInterface: Bool? { app.enhancedUI }
    func setAppEnhancedUserInterface(_ on: Bool) { app.enhancedUISets.append(on); app.enhancedUI = on }
    func isSameWindow(as other: WindowPort) -> Bool { other === self }
    var touched: Bool { !setFrameCalls.isEmpty || !setOriginCalls.isEmpty || focusCalls > 0 }
}

/// §16.21 C4: an app whose AXFocusedWindow / AXMainWindow / standard window can each be missing or time out.
final class FakeApp: AppPort {
    var pid: Int32
    var focused: WindowLookup = .absent
    var main: WindowLookup = .absent
    var standard: WindowLookup = .absent
    init(pid: Int32 = 100) { self.pid = pid }
    func focusedWindow() -> WindowLookup { focused }
    func mainWindow() -> WindowLookup { main }
    func frontmostStandardWindow() -> WindowLookup { standard }
}

final class FakeAccessibility: AccessibilityPort {
    var trusted = true
    var secureInput = false
    var focused: FakeWindow?
    var apps: [String: FakeWindow] = [:]
    var windows: [(snapshot: WindowSnapshot, window: FakeWindow)] = []
    var cursorMoves: [(Double, Double)] = []
    var onFocusedWindow: (() -> Void)?
    var onVisibleWindows: (() -> Void)?
    func isTrusted() -> Bool { trusted }
    func isSecureInputActive() -> Bool { secureInput }
    /// §16.21: when set, the focused window is found through the capture fallback of this app instead of `focused`.
    var focusedApp: FakeApp?
    var debugInfo: WindowDebugInfo?
    func focusedWindow() -> WindowPort? { focusedWindowCapture().window }
    func focusedWindowCapture() -> WindowCapture {
        onFocusedWindow?()
        if let app = focusedApp { return WindowCapture.resolve(app) }
        if let focused { return .captured(focused, source: .focused) }
        return .failed(pid: nil, reason: .noApp)
    }
    func debugWindowInfo() -> WindowDebugInfo? { debugInfo }
    func frontWindow(ofApp name: String) -> WindowPort? { apps[name] }
    /// §16.22: listed windows AX cannot reach (`window(for:)` finds nothing), by id.
    var unreachable: Set<Int> = []
    /// §30.11 R2: every `window(for:)` asked, by window id.
    var lookups: [Int] = []
    func window(for snapshot: WindowSnapshot) -> WindowPort? {
        lookups.append(snapshot.id)
        guard !unreachable.contains(snapshot.id) else { return nil }
        return windows.first { $0.snapshot.id == snapshot.id }?.window
    }
    /// true = the listed frames follow the windows' current frames (a real window list after a move).
    var liveFrames = false
    /// §23.3: windows not on the screen now (another Space, minimized) by id — absent from `visibleWindows`, listed by
    /// `allWindows`.
    var offScreen: Set<Int> = []
    func visibleWindows() -> [WindowSnapshot] {
        onVisibleWindows?()
        return allWindows().filter { !offScreen.contains($0.id) }
    }
    func allWindows() -> [WindowSnapshot] {
        windows.map { entry in
            var snap = entry.snapshot
            if liveFrames, let f = entry.window.frame { snap.frame = f }
            return snap
        }
    }
    func moveCursor(toX x: Double, y: Double) { cursorMoves.append((x, y)) }
    func add(id: Int, app: String = "App", pid: Int32? = nil, _ w: FakeWindow) {
        windows.append((WindowSnapshot(id: id, pid: pid ?? w.pid, app: app, title: "t\(id)", frame: w.frame!), w))
    }
}

final class FakeDisplays: DisplayPort {
    static let builtin = DisplayInfo(id: "B", frame: Rect(x: 1920, y: 0, width: 1512, height: 982),
                                     visibleFrame: Rect(x: 1920, y: 25, width: 1512, height: 957))
    static let left = DisplayInfo(id: "L", frame: Rect(x: -1920, y: -200, width: 1920, height: 1080),
                                  visibleFrame: Rect(x: -1920, y: -175, width: 1920, height: 1055))
    static let mid = DisplayInfo(id: "M", frame: Rect(x: 0, y: 0, width: 1920, height: 1080),
                                 visibleFrame: Rect(x: 0, y: 25, width: 1920, height: 1055))
    var list: [DisplayInfo] = [builtin, mid, left]  // deliberately unordered
    func displays() -> [DisplayInfo] { list }
}

/// Collects delayed work on a virtual clock: `runAll()` drains it by due time (`now` + delay; ties in the order
/// scheduled), including work scheduled while draining — work scheduled one after another runs in that order.
final class ManualScheduler {
    var pending: [(delay: Double, due: Double, work: () -> Void)] = []
    /// The due time of the work running (or last run).
    private(set) var now = 0.0
    func schedule(_ delay: Double, _ work: @escaping () -> Void) { pending.append((delay, now + delay, work)) }
    func runAll(limit: Int = 1000) {
        var n = 0
        while n < limit, let i = pending.indices.min(by: { pending[$0].due < pending[$1].due }) {
            let next = pending.remove(at: i)
            now = max(now, next.due)
            next.work(); n += 1
        }
    }
}

final class FakeFeedback: FeedbackPort {
    var beeps = 0
    func beep() { beeps += 1 }
}

struct Rig {
    let ax = FakeAccessibility()
    let disp = FakeDisplays()
    let fb = FakeFeedback()
    let sched = ManualScheduler()
    let service: PlacementService
    init(config: ZonepadConfiguration = .defaults) {
        service = PlacementService(accessibility: ax, displays: disp, feedback: fb,
                                   mover: ImmediateMover(), configuration: config)
        let s = sched
        service.schedule = { delay, work in s.schedule(delay, work) }
        service.now = { s.now }
    }
    func handler() -> CommandHandler {
        CommandHandler(service: service, reload: { ZonepadResponse(ok: true, message: "reloaded") },
                       doctor: { ZonepadResponse(ok: true, message: "doctor") }, quit: {})
    }
    func expected(_ addr: String) -> Rect {
        let ordered = MonitorOrdering.ordered(disp.list, order: service.configuration.monitorOrder)
        return try! PlacementPlanner.target(for: ZoneAddress.parse(addr)!, displays: ordered,
                                            currentIndex: 2, configuration: service.configuration).frame
    }
}

/// Records plate calls. `plateFrame` is the last frame set (a settled plate) unless `presented` overrides it
/// (a plate caught mid-spring).
final class FakePlate: PlatePort {
    enum Event: Equatable {
        case show(Rect, appearFrom: Rect?, settling: TimeInterval)
        case travel(from: Rect, to: Rect)
        case hide(fade: TimeInterval)
    }
    /// §30.11 R4: `cover` of each travel.
    var covers: [Bool] = []
    func travel(from: Rect, to: Rect, settling: TimeInterval, cover: Bool, completion: @escaping () -> Void) {
        covers.append(cover)
        travel(from: from, to: to, settling: settling, completion: completion)
    }
    var events: [Event] = []
    var presented: Rect?
    private var current: Rect?
    private(set) var travelCompletion: (() -> Void)?
    var plateFrame: Rect? { current == nil ? nil : (presented ?? current) }
    func showPlate(_ frame: Rect, appearFrom: Rect?, settling: TimeInterval) {
        events.append(.show(frame, appearFrom: appearFrom, settling: settling)); current = frame
    }
    func travel(from: Rect, to: Rect, settling: TimeInterval, completion: @escaping () -> Void) {
        events.append(.travel(from: from, to: to)); current = to; presented = nil; travelCompletion = completion
    }
    func hidePlate(fade: TimeInterval) { events.append(.hide(fade: fade)); current = nil; presented = nil }
    var shownFrames: [Rect] { events.compactMap { if case .show(let r, _, _) = $0 { return r }; return nil } }
}
