import Foundation
import ZonepadCore
@testable import ZonepadKit

final class FakeWindow: WindowPort {
    var frame: Rect?
    var isFullScreen = false
    var isResizable = true
    var pid: Int32
    var setFrameCalls: [Rect] = []
    var setOriginCalls: [(Double, Double)] = []
    var focusCalls = 0
    var exitFullScreenCalls = 0
    /// Runs inside `exitFullScreen` (e.g. to leave full screen and jump to the windowed frame).
    var onExitFullScreen: (() -> Void)?
    /// Runs inside `setFrame` (e.g. to advance a fake clock as a slow AX call would).
    var onSetFrame: ((Rect) -> Void)?
    init(frame: Rect?, pid: Int32 = 100) { self.frame = frame; self.pid = pid }
    func setFrame(_ r: Rect) { setFrameCalls.append(r); frame = r; onSetFrame?(r) }
    func setOrigin(x: Double, y: Double) {
        setOriginCalls.append((x, y))
        if var f = frame { f.x = x; f.y = y; frame = f }
    }
    func focus() { focusCalls += 1 }
    func exitFullScreen() { exitFullScreenCalls += 1; onExitFullScreen?() }
    var touched: Bool { !setFrameCalls.isEmpty || !setOriginCalls.isEmpty || focusCalls > 0 }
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
    func focusedWindow() -> WindowPort? { onFocusedWindow?(); return focused }
    func frontWindow(ofApp name: String) -> WindowPort? { apps[name] }
    func window(for snapshot: WindowSnapshot) -> WindowPort? {
        windows.first { $0.snapshot.id == snapshot.id }?.window
    }
    /// true = the listed frames follow the windows' current frames (a real window list after a move).
    var liveFrames = false
    func visibleWindows() -> [WindowSnapshot] {
        onVisibleWindows?()
        return windows.map { entry in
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

/// Collects delayed work; `runAll()` drains it in order, including work scheduled while draining.
final class ManualScheduler {
    var pending: [(delay: Double, work: () -> Void)] = []
    func schedule(_ delay: Double, _ work: @escaping () -> Void) { pending.append((delay, work)) }
    func runAll(limit: Int = 1000) {
        var n = 0
        while !pending.isEmpty, n < limit { let next = pending.removeFirst(); next.work(); n += 1 }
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
