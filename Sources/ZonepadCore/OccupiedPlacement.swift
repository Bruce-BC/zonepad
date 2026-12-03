/// §16.23 ZP-69: `[pinning] on_occupied` — what a placement onto a zone a pinned window holds (§16.6) does.
public enum OccupiedPolicy: String, Codable, Sendable, CaseIterable {
    /// Default: the two windows trade places (the pinned one takes the moving window's previous frame).
    case swap
    /// The moving window is placed on top; the pinned window stays underneath and both pins are kept.
    case overlap
    /// §16.6 as before: the zone shows a lock, its key beeps, a merge over it is refused.
    case block
}

/// §16.23: the pure part of a placement onto pinned zones — which pins the zones hit and what moves where.
public enum OccupiedPlacement {
    public enum Action: Equatable, Sendable {
        /// No pinned window there: an ordinary placement.
        case place
        /// `block`: nothing moves (the effect side beeps).
        case refuse
        /// Placed on top of the pinned window(s); every pin is kept.
        case overlap
        /// The pinned window at this frame goes to the moving window's previous frame.
        case swap(Rect)
    }

    public struct Plan: Equatable, Sendable {
        public var action: Action
        /// Pinned frames the target zones hit, in `pinned` order.
        public var occupants: [Rect]
        /// The zone screen's caption when a swap fell back to overlap (「고정 창 N개 — 겹쳐 배치」); nil otherwise.
        public var caption: String?
        public init(action: Action, occupants: [Rect], caption: String? = nil) {
            self.action = action; self.occupants = occupants; self.caption = caption
        }

        /// Every window move of the plan: the moving window (`from` → `target`) first, then for a swap the pinned
        /// window (its pin → `previous`); nothing for `refuse`.
        public func moves(target: Rect, movingFrom: Rect, previous: Rect) -> [Move] {
            switch action {
            case .refuse: return []
            case .place, .overlap: return [Move(from: movingFrom, to: target, moving: true)]
            case .swap(let pin): return [Move(from: movingFrom, to: target, moving: true), Move(from: pin, to: previous, moving: false)]
            }
        }
    }

    /// One window's move: `moving` = the window being placed, else the displaced pinned window.
    public struct Move: Equatable, Sendable {
        public var from: Rect
        public var to: Rect
        public var moving: Bool
        public init(from: Rect, to: Rect, moving: Bool) { self.from = from; self.to = to; self.moving = moving }
    }

    /// Pinned frames that hold any of `zones` — the §16.6 rule per zone (intersection > 10 % of that zone's area).
    /// A window covering several zones of a merge is one occupant.
    public static func occupants(zones: Set<Int>, zoneFrames: [Int: Rect], pinned: [Rect]) -> [Rect] {
        let frames = zoneFrames.filter { zones.contains($0.key) }
        return pinned.filter { !ZoneLocking.locked(zoneFrames: frames, pinned: [$0]).isEmpty }
    }

    /// `previous` = the moving window's frame now (nil = not known: the previous-frame rule is not applied).
    public static func plan(policy: OccupiedPolicy, zones: Set<Int>, zoneFrames: [Int: Rect], pinned: [Rect],
                            previous: Rect? = nil) -> Plan {
        let hit = occupants(zones: zones, zoneFrames: zoneFrames, pinned: pinned)
        guard let first = hit.first else { return Plan(action: .place, occupants: []) }
        switch policy {
        case .block: return Plan(action: .refuse, occupants: hit)
        case .overlap: return Plan(action: .overlap, occupants: hit)
        case .swap:
            if let caption = swapFallback(occupants: hit.count) { return Plan(action: .overlap, occupants: hit, caption: caption) }
            if let previous, let caption = swapFallback(previous: previous, zones: zones, zoneFrames: zoneFrames) {
                return Plan(action: .overlap, occupants: hit, caption: caption)
            }
            return Plan(action: .swap(first), occupants: hit)
        }
    }

    /// §16.23 [제안 — 사용자 확인 필요]: a swap is defined for one pinned window only; with more (one place, several
    /// windows) that placement overlaps instead. Returns the caption saying so, nil when the swap is defined. Kept in
    /// this one function so the rule can change.
    public static func swapFallback(occupants n: Int) -> String? {
        n >= 2 ? L10n.t("overlay.swapFallback", n) : nil
    }

    /// §16.23 [제안 — 사용자 확인 필요] (Task 3i review I3): when the moving window's previous frame overlaps the target
    /// zones (the §16.6 rule: more than 10 % of a zone), the pinned window would land under the moving one — there is no
    /// free place to trade, so that placement overlaps. Returns the caption saying so, nil when the swap is defined.
    /// Kept next to `swapFallback(occupants:)` so the rules can change together.
    public static func swapFallback(previous: Rect, zones: Set<Int>, zoneFrames: [Int: Rect]) -> String? {
        let frames = zoneFrames.filter { zones.contains($0.key) }
        return ZoneLocking.locked(zoneFrames: frames, pinned: [previous]).isEmpty ? nil : L10n.t("overlay.overlapTaken")
    }

    /// Where the displaced window goes: `previous` (the moving window's frame, re-read from the OS just before the
    /// move — on whatever monitor it is), unless that window was full screen or its centre lies on no display; then
    /// that frame fitted into the visible frame of the display holding its centre, else the nearest display.
    public static func displacedFrame(previous: Rect, fullScreen: Bool, displays: [DisplayInfo]) -> Rect {
        let home = displays.first { $0.frame.contains(x: previous.midX, y: previous.midY) }
        if home != nil, !fullScreen { return previous }
        func distance(_ d: DisplayInfo) -> Double {
            let dx = max(d.frame.minX - previous.midX, 0, previous.midX - d.frame.maxX)
            let dy = max(d.frame.minY - previous.midY, 0, previous.midY - d.frame.maxY)
            return dx * dx + dy * dy
        }
        guard let display = home ?? displays.min(by: { distance($0) < distance($1) }) else { return previous }
        return fit(previous, into: display.visibleFrame)
    }

    /// `r` moved (and shrunk when larger) to lie inside `bounds`.
    static func fit(_ r: Rect, into bounds: Rect) -> Rect {
        let w = min(r.width, bounds.width), h = min(r.height, bounds.height)
        let x = min(max(r.x, bounds.minX), bounds.maxX - w)
        let y = min(max(r.y, bounds.minY), bounds.maxY - h)
        return Rect(x: x, y: y, width: w, height: h)
    }
}
