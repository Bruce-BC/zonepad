import CoreGraphics
import Foundation
@_exported import ZonepadCore

public enum ZonepadKitVersion {
    public static let value = "0.1.0"
    /// The year the bundle was built (`ZonepadBuildYear`, written by `scripts/build-app.sh`); without the key (tests,
    /// `swift run`) the first copyright year, never the clock.
    public static var buildYear: Int {
        if let s = Bundle.main.object(forInfoDictionaryKey: "ZonepadBuildYear") as? String, let y = Int(s) { return y }
        return CopyrightNotice.zonepad.since
    }
    /// `zonepad --version` (spec §29.2): the version, then the short copyright line.
    public static func versionOutput(buildYear: Int = ZonepadKitVersion.buildYear) -> String {
        value + "\n" + CopyrightNotice.zonepad.shortLine(buildYear: buildYear)
    }
}

/// A single on-screen window controlled through Accessibility (AX coordinates, y down).
public protocol WindowPort: AnyObject {
    var frame: Rect? { get }
    var isFullScreen: Bool { get }
    /// §16.22: `AXFullScreen` as read; nil = it cannot be read (`isFullScreen` then says false).
    var fullScreenAttribute: Bool? { get }
    var isResizable: Bool { get }
    var pid: Int32 { get }
    func setFrame(_: Rect)
    func setOrigin(x: Double, y: Double)
    func focus()
    /// Asks the window to leave native full screen (AXFullScreen = false); takes effect asynchronously.
    func exitFullScreen()
    /// §30.10 ①: asks the window to enter native full screen (AXFullScreen = true) on the monitor it is on now;
    /// takes effect asynchronously.
    func enterFullScreen()
    /// §16.21 ZP-58 fix 2: one frame application as separate AX size / position requests in `order`;
    /// `afterStep` (nil = nothing) runs right after each request (the trace reads the frame there).
    func setFrame(_: Rect, order: FrameOrder, afterStep: ((FrameStep) -> Void)?)
    /// The final frame of a placement (the size rule: resizable → frame, otherwise origin only). Movers call it
    /// once, at the end of a move; `PlacementService` hands movers a window whose version lands through its
    /// verified path (§16.21: enhanced-UI bypass, order, verify and correct).
    func applyFinal(_: Rect)
    /// §16.21 fix 1: the owning app's `AXEnhancedUserInterface`; nil = absent or unreadable.
    var appEnhancedUserInterface: Bool? { get }
    func setAppEnhancedUserInterface(_ on: Bool)
    /// The same on-screen window (another port object for it included).
    func isSameWindow(as other: WindowPort) -> Bool
}

extension WindowPort {
    public var fullScreenAttribute: Bool? { isFullScreen }

    public func applyFinal(_ target: Rect) {
        if isResizable { setFrame(target) } else { setOrigin(x: target.x, y: target.y) }
    }
}

/// §16.21 ZP-58: the AX requests of one frame application.
public enum FrameStep: String, Sendable { case size, position }

/// §16.21 ZP-58 fix 2 (C3): the order of a frame application's requests.
public enum FrameOrder: String, Sendable {
    /// size → position → size (same monitor): the first size lets a big window fit, the last fixes clamping.
    case sizeFirst = "size-position-size"
    /// position → size → position (another monitor): the window reaches the target monitor before it is resized,
    /// so neither request is clamped to the monitor it leaves.
    case positionFirst = "position-size-position"
    /// §30.11 R5: a window whose size stays (a hotswap's size-kept window) — one position request, no in-between frame.
    case positionOnly = "position"

    public var steps: [FrameStep] {
        switch self {
        case .sizeFirst: [.size, .position, .size]
        case .positionFirst: [.position, .size, .position]
        case .positionOnly: [.position]
        }
    }
}

/// §16.21 ZP-58 fix 4 (C4): how the session's target window was found, or why none was.
public enum CaptureSource: String, Sendable { case focused, main, frontmost }
public enum CaptureFailure: String, Sendable {
    case noApp = "no-app", noWindow = "no-window", timeout, noFrame = "no-frame"
}

public enum WindowCapture {
    case captured(WindowPort, source: CaptureSource)
    /// `pid` nil = no app to ask.
    case failed(pid: Int32?, reason: CaptureFailure)

    public var window: WindowPort? {
        if case .captured(let w, _) = self { return w }
        return nil
    }
}

/// One AX attribute read that yields a window: found, not there, or the app did not answer in time.
public enum WindowLookup {
    case found(WindowPort), absent, timedOut
}

/// The app that owns the keyboard focus, through its AX application element.
public protocol AppPort: AnyObject {
    var pid: Int32 { get }
    func focusedWindow() -> WindowLookup
    func mainWindow() -> WindowLookup
    /// The front-most `AXStandardWindow` (not minimized) of `AXWindows`.
    func frontmostStandardWindow() -> WindowLookup
}

extension WindowCapture {
    /// AXFocusedWindow → AXMainWindow → the front-most standard window; a window counts only with a readable frame.
    public static func resolve(_ app: AppPort) -> WindowCapture {
        var sawTimeout = false, sawFrameless = false
        for (source, lookup) in [(CaptureSource.focused, app.focusedWindow), (.main, app.mainWindow),
                                 (.frontmost, app.frontmostStandardWindow)] {
            switch lookup() {
            case .found(let w):
                if w.frame != nil { return .captured(w, source: source) }
                sawFrameless = true
            case .timedOut: sawTimeout = true
            case .absent: break
            }
        }
        return .failed(pid: app.pid, reason: sawTimeout ? .timeout : sawFrameless ? .noFrame : .noWindow)
    }
}

/// `zonepad debug window` (§16.21 step 0): what AX says about the focused app and its window. Never a title.
public struct WindowDebugInfo: Equatable, Sendable {
    public enum Lookup: String, Sendable { case yes, no, timeout }
    public var appName: String
    public var pid: Int32
    public var focusedWindow: Lookup
    public var mainWindow: Lookup
    public var standardWindows: Int
    public var sizeSettable: Bool?
    public var positionSettable: Bool?
    public var enhancedUserInterface: Bool?
    public var frame: Rect?
    /// How a session would capture the target now (`focused` / `main` / `frontmost`, or `failed (<reason>)`).
    public var capture: String
    public init(appName: String, pid: Int32, focusedWindow: Lookup, mainWindow: Lookup, standardWindows: Int,
                sizeSettable: Bool?, positionSettable: Bool?, enhancedUserInterface: Bool?, frame: Rect?, capture: String) {
        self.appName = appName; self.pid = pid; self.focusedWindow = focusedWindow; self.mainWindow = mainWindow
        self.standardWindows = standardWindows; self.sizeSettable = sizeSettable; self.positionSettable = positionSettable
        self.enhancedUserInterface = enhancedUserInterface; self.frame = frame; self.capture = capture
    }

    public var text: String {
        func yn(_ b: Bool?) -> String { b.map { $0 ? "yes" : "no" } ?? "unknown" }
        return [
            "app: \(appName) (pid \(pid))",
            "AXFocusedWindow: \(focusedWindow.rawValue)",
            "AXMainWindow: \(mainWindow.rawValue)",
            "standard windows: \(standardWindows)",
            "size settable: \(yn(sizeSettable))",
            "position settable: \(yn(positionSettable))",
            "AXEnhancedUserInterface: \(enhancedUserInterface.map { $0 ? "true" : "false" } ?? "absent")",
            "frame: \(frame.map(PlacementTrace.text) ?? "none")",
            "capture: \(capture)",
        ].joined(separator: "\n")
    }
}

public protocol AccessibilityPort: AnyObject {
    func isTrusted() -> Bool
    func isSecureInputActive() -> Bool
    /// The focused window, with the §16.21 fallback (AXFocusedWindow → AXMainWindow → front-most standard window).
    func focusedWindow() -> WindowPort?
    /// Like `focusedWindow()`, saying how the window was found or why none was (§16.21 C4).
    func focusedWindowCapture() -> WindowCapture
    /// `zonepad debug window`; nil = no focused app.
    func debugWindowInfo() -> WindowDebugInfo?
    func frontWindow(ofApp name: String) -> WindowPort?
    func window(for: WindowSnapshot) -> WindowPort?
    /// Visible windows, front-to-back.
    func visibleWindows() -> [WindowSnapshot]
    /// §23.3: every window that exists, also on other Spaces and minimized ones (the lock scan after a restart).
    func allWindows() -> [WindowSnapshot]
    func moveCursor(toX: Double, y: Double)
}

extension AccessibilityPort {
    public func allWindows() -> [WindowSnapshot] { visibleWindows() }
}

public protocol DisplayPort: AnyObject {
    func displays() -> [DisplayInfo]
}

public protocol FeedbackPort: AnyObject {
    func beep()
}

public protocol WindowMover: AnyObject {
    /// `from`: the window's frame now. `visualFrom`: where the move starts on screen when that is not the
    /// window itself (the preview plate, §5.10 「손가락을 떼면 판이 있는 자리로 창 이동」); nil = `from`.
    func move(_ window: WindowPort, to target: Rect, from: Rect?, visualFrom: Rect?)
    /// Ends a running animation at its final state at once (the real frame is set). Call before reading
    /// window state that an animation may still change, and before quitting.
    func settleAll()
    /// Like `settleAll`, only for an animation of `window` (another window's move runs on, DIRECTIVES §7 ②).
    func settle(_ window: WindowPort)
    /// True while a move animation is still in flight (the window's real frame is not final yet).
    var isMoving: Bool { get }
    /// §16.22 해석 B: the refused window is pushed to `pushed` and comes back to `home` (its frame); movers without
    /// an animation do nothing.
    func bounce(_ window: WindowPort, from home: Rect, to pushed: Rect)
    /// §17.8 (2026-12-03): moves between `beginGroup` and `endGroup` start together (a multi-mapping batch lands all
    /// its windows at once). Movers without an animation move each window at once anyway.
    func beginGroup()
    /// §30.11 R3: `landingTogether` = the group's windows are set only once every one has arrived, all in one
    /// main-thread turn, behind their plates, which then fade together (a hotswap). Movers without plates ignore it.
    func beginGroup(landingTogether: Bool)
    func endGroup()
}

public extension WindowMover {
    func beginGroup() {}
    func beginGroup(landingTogether: Bool) { beginGroup() }
    func endGroup() {}
}

extension WindowMover {
    public var isMoving: Bool { false }
    public func settle(_ window: WindowPort) {}
    public func bounce(_ window: WindowPort, from home: Rect, to pushed: Rect) {}
    public func move(_ window: WindowPort, to target: Rect, from: Rect?) {
        move(window, to: target, from: from, visualFrom: nil)
    }
}

/// Applies the final frame at once (`applyFinal`: resizable → one `setFrame`; non-resizable → origin only).
public final class ImmediateMover: WindowMover {
    public init() {}
    public func move(_ window: WindowPort, to target: Rect, from: Rect?, visualFrom: Rect?) {
        window.applyFinal(target)
    }

    public func settleAll() {}  // nothing ever runs
}

/// One window hint label (§16.4): `label` drawn at the centre of `frame` (AX coordinates).
public struct HintMark: Equatable {
    public var label: String
    public var frame: Rect
    public init(label: String, frame: Rect) { self.label = label; self.frame = frame }
}

/// One card of the window picker (§17.3): `frame` = its grid place, `from` = the window's real frame it springs
/// from (both AX coordinates); `label` nil = beyond the label keys; `icon` / `preview` nil = not known (yet). `id` is
/// the window number, so a redraw (titles, previews, selection) keeps each card's layer. §17.8 reuses the cards:
/// `order` = selection order badge (top right) in the multi picker, `highlighted` = bright border (a picked card, or
/// the deck's head 「다음」), `alpha` = card opacity (default: 0.4 without a label, else 1; the deck's departing card
/// ends at 0); `solid` = a nearly opaque card (the deck's stacked cards must not show through each other).
public struct PickerCardView: Equatable {
    public var id: Int
    public var frame: Rect
    public var from: Rect
    public var label: String?
    public var title: String
    public var icon: CGImage?
    public var preview: CGImage?
    public var order: Int?
    public var highlighted: Bool
    public var alpha: Double
    public var solid: Bool
    public init(id: Int, frame: Rect, from: Rect, label: String?, title: String, icon: CGImage?, preview: CGImage?,
                order: Int? = nil, highlighted: Bool = false, alpha: Double? = nil, solid: Bool = false) {
        self.id = id; self.frame = frame; self.from = from; self.label = label; self.title = title
        self.icon = icon; self.preview = preview
        self.order = order; self.highlighted = highlighted; self.solid = solid
        self.alpha = alpha ?? (label == nil ? PickerCardView.unlabeledAlpha : 1)
    }
    /// §17.3: a card beyond the label keys is drawn dimmed.
    public static let unlabeledAlpha = 0.4
}

/// §20.2 ZP-57 stage A: one label over a real Mission Control thumbnail (`frame`, AX coordinates). `label` nil = beyond
/// the label keys; `order` = §17.8 selection order badge, `highlighted` = a picked thumbnail's border (multi picker);
/// `dimmed` = cannot be picked (beyond the labels, or in the multi picker a thumbnail no listed window matched).
public struct MCBadgeView: Equatable {
    public var frame: Rect
    public var label: String?
    public var order: Int?
    public var highlighted: Bool
    public var dimmed: Bool
    public init(frame: Rect, label: String?, order: Int? = nil, highlighted: Bool = false, dimmed: Bool = false) {
        self.frame = frame; self.label = label; self.order = order; self.highlighted = highlighted; self.dimmed = dimmed
    }
}

/// §17.8: the stacked cards at the right edge of the zone screen during a batch (AX coordinates). `cards` = the
/// visible windows still to place, head first (frames from `DeckLayout`); `more` = windows behind them (`+N` in
/// `badge`); `departing` = the card of the window just placed, flying to its zone (`frame` = the zone, `from` =
/// where the head card was) and fading out; `filled` = zones this batch filled on this screen, `filledIcons` =
/// the app icon of the window in each (drawn small on the dimmed zone).
public struct ZoneDeck: Equatable {
    public var cards: [PickerCardView]
    public var more: Int
    public var badge: Rect?
    public var departing: PickerCardView?
    public var filled: Set<Int>
    public var filledIcons: [Int: CGImage]
    public init(cards: [PickerCardView], more: Int = 0, badge: Rect? = nil, departing: PickerCardView? = nil,
                filled: Set<Int> = [], filledIcons: [Int: CGImage] = [:]) {
        self.cards = cards; self.more = more; self.badge = badge; self.departing = departing
        self.filled = filled; self.filledIcons = filledIcons
    }
}

/// §16.23 ZP-69: how the zone screen marks the zones in `locked` (a pinned window holds them), after `on_occupied`.
public enum PinMark: Equatable, Sendable {
    /// `block` (§16.6): dimmer, a lock instead of the number; the key beeps.
    case lock
    /// `swap`: the number with ⇄ — the two windows trade places.
    case swap
    /// `overlap`: the number with an overlap mark — placed on top.
    case overlap

    public init(_ policy: OccupiedPolicy) {
        switch policy {
        case .block: self = .lock
        case .swap: self = .swap
        case .overlap: self = .overlap
        }
    }
}

/// What the overlay shows (AX coordinates). `lit` empty = the whole selected display is lit (§5.5 table).
/// Zones: `locked` = zones covered by a pinned window (§16.6), drawn after `pinMark` (§16.23: a lock instead of the
/// number under `block`, the number with ⇄ / an overlap mark under `swap` / `overlap`);
/// `caption` = the favourite name plate at the top of the display (§16.3, e.g. `★1 1.3.12`).
/// Observation: `wildcard` = the monitor the first tab jumps to (§16.12, `⇥ tab` keycap under its number while no
/// cursor is shown); `cursor` = the monitor cursor (§16.14, ring + lock-on). Presets: `cursor` = the arrow cursor
/// (§16.13); `swap` = the monitors of a held hotswap chord (§30.7, ⇄ under their numbers). The zone cursor is the lit
/// zone of a `.zones` preview. `deck` = the batch deck (§17.8), nil outside a batch.
public enum OverlayScene: Equatable {
    case observation(displays: [DisplayInfo], wildcard: Int? = nil, cursor: Int? = nil, swap: [Int] = [])
    case presets(display: DisplayInfo, presets: [PresetKey: PresetGrid], recent: PresetKey?, cursor: PresetKey? = nil)
    case zones(display: DisplayInfo, grid: PresetGrid, frames: [Int: Rect], lit: Set<Int>, pending: Set<Int>, rejected: Set<Int>,
               locked: Set<Int> = [], caption: String? = nil, deck: ZoneDeck? = nil, pinMark: PinMark = .lock)
    /// Window hint labels over every display (§16.4).
    case hints([HintMark])
    /// §17 ZP-40: the focus-control window picker — every display dimmed, each display's cards on it. `multi` = the
    /// §17.8 multi picker (order badges, picked cards highlighted).
    case windowPicker([PickerCardView], multi: Bool = false)
    /// §20.2 ZP-57 stage A: the labels over the real Mission Control — nothing dimmed (Mission Control is the picture),
    /// only the badges and, in the multi picker, the selection marks.
    case missionControl([MCBadgeView], multi: Bool = false)
    /// §16.17 ZP-46: the preset card asking which slot to edit (empty `z x c` as dashed tiles), on `display`.
    case splitSlots(display: DisplayInfo, presets: [PresetKey: PresetGrid])
    /// §16.17: the split editor drawn over `display` at its real proportions (cells, cursor, selection, red problems).
    case splitEditor(display: DisplayInfo, preset: PresetKey, editor: SplitEditor)
    /// §16.18 ZP-47: the order editor — every monitor's number now, and the new number of those pressed.
    case monitorOrder(displays: [DisplayInfo], editor: MonitorOrderEditor)
    /// §23: a small capsule on `display` — the `mode_cycle` HUD (`Mode: Magnet`) or, with `lock`, 「고정됨」 while a
    /// locked window is dragged. Nothing dimmed.
    case hud(display: DisplayInfo, text: String, lock: Bool)
}

public protocol OverlayPort: AnyObject {
    func show(_ scene: OverlayScene)
    func hide()
    /// Whether the overlay is on screen now (false while `overlay_delay_ms` still holds it back).
    var isPresented: Bool { get }
    /// §16.2: pushes what `show` set up to the screen now (draws the labels and commits the transaction) instead
    /// of at the end of the run-loop turn, so a slow AX call right after it cannot hold the first frame back.
    func flush()
}

extension OverlayPort {
    public func flush() {}
}

/// The translucent window-shaped plate shared by the zone preview (§5.4 미리보기 판) and the `ghost`
/// travel (§5.10). AX coordinates. Main thread only.
public protocol PlatePort: AnyObject {
    /// Where the plate is on screen now (mid-spring included); nil when hidden.
    var plateFrame: Rect? { get }
    /// Zone preview, ordered just below the overlay so zone labels stay on top: springs to `frame` from
    /// where the plate is on screen or, when hidden, from `appearFrom`. `settling` 0 = set at once.
    func showPlate(_ frame: Rect, appearFrom: Rect?, settling: TimeInterval)
    /// Ghost travel, ordered above the fading overlay: springs `from` → `to`; `completion` once at the
    /// spring's end (at once when `settling` is 0); dropped if the plate is hidden or taken over first.
    func travel(from: Rect, to: Rect, settling: TimeInterval, completion: @escaping () -> Void)
    /// §30.11 R4: `cover` = over the travel's last `coverRamp` seconds the plate thickens (fill 22 % → 60 %) and
    /// stays so until hidden, hiding the window's frame writes beneath it.
    func travel(from: Rect, to: Rect, settling: TimeInterval, cover: Bool, completion: @escaping () -> Void)
    /// Fades out over `fade` seconds; 0 = hidden at once.
    func hidePlate(fade: TimeInterval)
}

public extension PlatePort {
    func travel(from: Rect, to: Rect, settling: TimeInterval, cover: Bool, completion: @escaping () -> Void) {
        travel(from: from, to: to, settling: settling, completion: completion)
    }
}
