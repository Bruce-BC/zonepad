import CoreGraphics
import Foundation
@_exported import ZonepadCore

public enum ZonepadKitVersion { public static let value = "0.1.0" }

/// A single on-screen window controlled through Accessibility (AX coordinates, y down).
public protocol WindowPort: AnyObject {
    var frame: Rect? { get }
    var isFullScreen: Bool { get }
    var isResizable: Bool { get }
    var pid: Int32 { get }
    func setFrame(_: Rect)
    func setOrigin(x: Double, y: Double)
    func focus()
    /// Asks the window to leave native full screen (AXFullScreen = false); takes effect asynchronously.
    func exitFullScreen()
}

public protocol AccessibilityPort: AnyObject {
    func isTrusted() -> Bool
    func isSecureInputActive() -> Bool
    func focusedWindow() -> WindowPort?
    func frontWindow(ofApp name: String) -> WindowPort?
    func window(for: WindowSnapshot) -> WindowPort?
    /// Visible windows, front-to-back.
    func visibleWindows() -> [WindowSnapshot]
    func moveCursor(toX: Double, y: Double)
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
    /// True while a move animation is still in flight (the window's real frame is not final yet).
    var isMoving: Bool { get }
}

extension WindowMover {
    public var isMoving: Bool { false }
    public func move(_ window: WindowPort, to target: Rect, from: Rect?) {
        move(window, to: target, from: from, visualFrom: nil)
    }
}

/// Applies the size rule at once: resizable → one `setFrame`; non-resizable → origin only.
public final class ImmediateMover: WindowMover {
    public init() {}
    public func move(_ window: WindowPort, to target: Rect, from: Rect?, visualFrom: Rect?) {
        if window.isResizable {
            window.setFrame(target)
        } else {
            window.setOrigin(x: target.x, y: target.y)
        }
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

/// What the overlay shows (AX coordinates). `lit` empty = the whole selected display is lit (§5.5 table).
/// Zones: `locked` = zones covered by a pinned window (§16.6, drawn dimmer with a lock instead of the number);
/// `caption` = the favourite name plate at the top of the display (§16.3, e.g. `★1 1.3.12`).
/// Observation: `wildcard` = the monitor the first tab jumps to (§16.12, `⇥ tab` keycap under its number while no
/// cursor is shown); `cursor` = the monitor cursor (§16.14, ring + lock-on). Presets: `cursor` = the arrow cursor
/// (§16.13). The zone cursor is the lit zone of a `.zones` preview. `deck` = the batch deck (§17.8), nil outside a batch.
public enum OverlayScene: Equatable {
    case observation(displays: [DisplayInfo], wildcard: Int? = nil, cursor: Int? = nil)
    case presets(display: DisplayInfo, presets: [PresetKey: PresetGrid], recent: PresetKey?, cursor: PresetKey? = nil)
    case zones(display: DisplayInfo, grid: PresetGrid, frames: [Int: Rect], lit: Set<Int>, pending: Set<Int>, rejected: Set<Int>,
               locked: Set<Int> = [], caption: String? = nil, deck: ZoneDeck? = nil)
    /// Window hint labels over every display (§16.4).
    case hints([HintMark])
    /// §17 ZP-40: the focus-control window picker — every display dimmed, each display's cards on it. `multi` = the
    /// §17.8 multi picker (order badges, picked cards highlighted).
    case windowPicker([PickerCardView], multi: Bool = false)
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
    /// Fades out over `fade` seconds; 0 = hidden at once.
    func hidePlate(fade: TimeInterval)
}
