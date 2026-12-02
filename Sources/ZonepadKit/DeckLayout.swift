import ZonepadCore

/// §17.8 ZP-55: where the batch deck's cards sit on the zone screen — pure geometry, no drawing (the look lives in
/// `DeckPainter` / `PickerCardStyle`, so it can be restyled without touching this).
public struct DeckGeometry: Equatable, Sendable {
    /// Visible cards, head first (AX coordinates, y down): the head is the biggest and in front.
    public var cards: [Rect]
    /// Windows behind the visible cards (shown as `+N`).
    public var more: Int
    /// The `+N` pill under the last visible card; nil when `more` is 0.
    public var badge: Rect?
}

public enum DeckLayout {
    /// §17.8 「visibleFrame 오른쪽 여백 24 pt」.
    public static let rightInset = 24.0
    /// Head card width: this share of the visible width, within `headWidthRange`; height = width × `aspect`.
    static let headWidthShare = 0.14
    static let headWidthRange = 180.0...300.0
    static let aspect = 0.75
    /// Each card behind is this much smaller than the one before (of the head size) and peeks out this share of
    /// the head height below it.
    static let shrinkStep = 0.07
    static let peekShare = 0.13
    static let badgeSize = (width: 48.0, height: 26.0), badgeGap = 8.0

    /// Cards for `count` windows on a display whose usable area is `frame`: at most `visible` (≥ 1) cards, right
    /// edge `rightInset` inside `frame`, centred on one vertical line, the stack centred vertically and scaled down
    /// when the display is too short for it.
    public static func layout(count: Int, visible: Int, in frame: Rect) -> DeckGeometry {
        let n = min(max(count, 0), max(visible, 1))
        guard n > 0 else { return DeckGeometry(cards: [], more: 0, badge: nil) }
        let more = count - n
        var w = min(max(frame.width * headWidthShare, headWidthRange.lowerBound), headWidthRange.upperBound)
        var h = w * aspect
        let badgeExtra = more > 0 ? badgeGap + badgeSize.height : 0
        // stack height = head + one peek per card behind (+ the badge); shrink to 90 % of the display's height
        let stack = { (h: Double) in h + Double(n - 1) * h * peekShare }
        let room = frame.height * 0.9 - badgeExtra
        if stack(h) > room, room > 0 {
            let scale = room / stack(h)
            w *= scale; h *= scale
        }
        let midX = frame.maxX - rightInset - w / 2
        let total = stack(h) + badgeExtra
        let headTop = frame.midY - total / 2
        let headBottom = headTop + h
        let cards: [Rect] = (0..<n).map { k in
            let s = 1 - shrinkStep * Double(k)
            let cw = w * s, ch = h * s
            let bottom = headBottom + Double(k) * h * peekShare
            return Rect(x: midX - cw / 2, y: bottom - ch, width: cw, height: ch)
        }
        var badge: Rect?
        if more > 0, let last = cards.last {
            badge = Rect(x: midX - badgeSize.width / 2, y: last.maxY + badgeGap, width: badgeSize.width, height: badgeSize.height)
        }
        return DeckGeometry(cards: cards, more: more, badge: badge)
    }

    /// The `+N` text.
    public static func badgeText(more: Int) -> String { "+\(more)" }
}
