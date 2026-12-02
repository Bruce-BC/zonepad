import AppKit
import ApplicationServices
import ZonepadCore

// spec §20.2 ZP-57 stage A: the window picker opens the real Mission Control and lays its labels over the window
// thumbnails the Dock exposes over AX (spike S-MC, 2026-12-02: per display `mc.display` → `mc.windows` → one
// `AXButton` per thumbnail with a frame and `AXPress`; the Space bar lives under `mc.spaces` / `mc.spaces.list`).
// Public API only: NSWorkspace opens Mission Control.app (opening it again closes it), AX reads and presses.

// MARK: - Dock AX tree (fakeable)

/// One element of the Dock's AX tree as the bridge reads it; `SystemMCAXNode` wraps an `AXUIElement`, tests fake it.
public protocol MCAXNode: AnyObject {
    var role: String? { get }
    var identifier: String? { get }
    /// AXTitle, else AXDescription; nil when both are empty. Never logged (window titles stay private).
    var title: String? { get }
    /// AX global coordinates (top-left origin, y down).
    var frame: Rect? { get }
    var children: [MCAXNode] { get }
    /// AXPress; false when the element refused it.
    func press() -> Bool
}

/// One window thumbnail on the open Mission Control. `pid` = the owning process when the Dock tells it (it does not
/// on the spike's macOS: nil); `element` = the AX button to press.
public struct MCThumbnail {
    public var frame: Rect
    public var title: String?
    public var pid: Int32?
    public let element: MCAXNode
    public init(frame: Rect, title: String?, pid: Int32? = nil, element: MCAXNode) {
        self.frame = frame; self.title = title; self.pid = pid; self.element = element
    }
}

/// What the window picker asks of Mission Control (main thread; every call returns within its own bound).
public protocol MissionControlPort: AnyObject {
    /// Opens Mission Control (no-op when it is already up); false when it cannot be opened.
    func open() -> Bool
    /// The thumbnails once their frames settle (two equal reads in a row), in AX order; nil when none settled
    /// within `timeout` seconds (also when Mission Control shows no window at all).
    func thumbnails(timeout: TimeInterval) -> [MCThumbnail]?
    /// AXPress on the thumbnail: macOS brings its window forward and closes Mission Control. True when the press
    /// was accepted (returns once Mission Control is gone, or after `MissionControlBridge.closeWait`).
    func press(_ thumbnail: MCThumbnail) -> Bool
    /// Closes Mission Control if this bridge opened it and it is still up.
    func close()
}

/// Reading the Dock tree (pure over `MCAXNode`).
public enum MissionControlTree {
    static let displayID = "mc.display"
    static let windowsID = "mc.windows"
    /// `mc.spaces`, `mc.spaces.list`: the Space bar — its buttons are never thumbnails.
    static let spacesPrefix = "mc.spaces"
    static let maxDepth = 8

    /// Mission Control is up: the Dock shows at least one `mc.display` group.
    public static func isOpen(_ root: MCAXNode) -> Bool {
        var found = false
        visit(root, depth: 0) { node in
            if node.identifier == displayID { found = true }
            return !found
        }
        return found
    }

    /// The thumbnails: the `AXButton` children of each `mc.display`'s `mc.windows` group with a non-empty frame, in
    /// AX order (display by display). Nothing under `mc.spaces*` is read.
    public static func thumbnails(_ root: MCAXNode) -> [MCThumbnail] {
        var out: [MCThumbnail] = []
        visit(root, depth: 0) { node in
            guard node.identifier == displayID else { return true }
            visit(node, depth: 0) { inner in
                guard inner.identifier == windowsID else { return true }
                for child in inner.children where child.role == "AXButton" && !isSpaces(child) {
                    guard let f = child.frame, f.width > 0, f.height > 0 else { continue }
                    out.append(MCThumbnail(frame: f, title: child.title, element: child))
                }
                return false  // a windows group holds thumbnails, not further groups
            }
            return false
        }
        return out
    }

    /// Two reads show the same thumbnails: same count (> 0) and every frame within `tolerance` points.
    static func settled(_ a: [Rect], _ b: [Rect], tolerance: Double = 1) -> Bool {
        guard !a.isEmpty, a.count == b.count else { return false }
        return zip(a, b).allSatisfy { p, q in
            abs(p.x - q.x) <= tolerance && abs(p.y - q.y) <= tolerance
                && abs(p.width - q.width) <= tolerance && abs(p.height - q.height) <= tolerance
        }
    }

    private static func isSpaces(_ node: MCAXNode) -> Bool { node.identifier?.hasPrefix(spacesPrefix) == true }

    /// Depth-first; `body` returns whether to descend into the node's children. `mc.spaces*` subtrees are skipped.
    private static func visit(_ node: MCAXNode, depth: Int, _ body: (MCAXNode) -> Bool) {
        guard !isSpaces(node), body(node), depth < maxDepth else { return }
        for child in node.children { visit(child, depth: depth + 1, body) }
    }
}

// MARK: - Mission Control.app (shared with `zonepad debug mc-dump`)

enum MissionControlApp {
    static var url: URL {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.exposelauncher")
            ?? URL(fileURLWithPath: "/System/Applications/Mission Control.app")
    }

    /// Opens Mission Control.app: shows Mission Control, or closes it when it is up (spike S-MC).
    static func toggle() -> Bool { NSWorkspace.shared.open(url) }

    static func dockPid() -> pid_t? {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier
    }
}

/// An `AXUIElement` of the Dock, attributes read on demand.
final class SystemMCAXNode: MCAXNode {
    let element: AXUIElement
    init(_ element: AXUIElement) { self.element = element }

    /// The Dock application element; AX messages to it give up after `timeout` seconds.
    static func dock(timeout: Float = 0.25) -> SystemMCAXNode? {
        guard let pid = MissionControlApp.dockPid() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, timeout)
        return SystemMCAXNode(app)
    }

    private func string(_ attribute: String) -> String? {
        guard let s = AXSupport.copy(element, attribute) as? String, !s.isEmpty else { return nil }
        return s
    }

    var role: String? { string(kAXRoleAttribute) }
    var identifier: String? { string(kAXIdentifierAttribute) }
    var title: String? { string(kAXTitleAttribute) ?? string(kAXDescriptionAttribute) }
    var frame: Rect? {
        guard let p = AXSupport.point(element, kAXPositionAttribute), let s = AXSupport.size(element, kAXSizeAttribute) else { return nil }
        return Rect(x: Double(p.x), y: Double(p.y), width: Double(s.width), height: Double(s.height))
    }
    var children: [MCAXNode] { AXSupport.elements(element, kAXChildrenAttribute).map(SystemMCAXNode.init) }
    func press() -> Bool { AXUIElementPerformAction(element, kAXPressAction as CFString) == .success }
}

// MARK: - bridge

/// The Mission Control port over a Dock tree source. Synchronous: it polls on the calling (main) thread, which
/// keeps the picker's effects in order (a label key typed meanwhile is handled after the thumbnails are known);
/// the wait is bounded by `timeout` and `closeWait`.
public final class MissionControlBridge: MissionControlPort {
    /// Poll step while waiting for the thumbnails or for Mission Control to close.
    public static let pollInterval: TimeInterval = 0.05
    /// Longest wait for Mission Control to go away after an accepted press.
    public static let closeWait: TimeInterval = 0.5

    private let root: () -> MCAXNode?
    private let toggle: () -> Bool
    private let sleep: (TimeInterval) -> Void
    private let now: () -> TimeInterval
    /// This bridge opened (or found) Mission Control and has not closed it yet.
    private var opened = false

    init(root: @escaping () -> MCAXNode?, toggle: @escaping () -> Bool,
         sleep: @escaping (TimeInterval) -> Void, now: @escaping () -> TimeInterval) {
        self.root = root; self.toggle = toggle; self.sleep = sleep; self.now = now
    }

    /// The system bridge: the Dock's AX tree, Mission Control.app, `Thread.sleep`, the monotonic clock.
    public convenience init() {
        self.init(root: { SystemMCAXNode.dock() }, toggle: MissionControlApp.toggle,
                  sleep: { Thread.sleep(forTimeInterval: $0) }, now: { ProcessInfo.processInfo.systemUptime })
    }

    private func isOpen() -> Bool { root().map(MissionControlTree.isOpen) ?? false }

    public func open() -> Bool {
        if isOpen() { opened = true; return true }  // opening the app again would close it
        guard toggle() else { return false }
        opened = true
        return true
    }

    public func thumbnails(timeout: TimeInterval) -> [MCThumbnail]? {
        let start = now()
        var last: [Rect]?
        while true {
            let list = root().map(MissionControlTree.thumbnails) ?? []
            let frames = list.map(\.frame)
            if let last, MissionControlTree.settled(last, frames) { return list }
            last = frames
            let left = timeout - (now() - start)
            guard left >= Self.pollInterval - 1e-9 else { return nil }
            sleep(Self.pollInterval)
        }
    }

    public func press(_ thumbnail: MCThumbnail) -> Bool {
        guard thumbnail.element.press() else { return false }
        opened = false  // macOS closes Mission Control itself
        let start = now()
        while isOpen(), now() - start + Self.pollInterval <= Self.closeWait + 1e-9 {
            sleep(Self.pollInterval)
        }
        return true
    }

    public func close() {
        guard opened else { return }
        opened = false
        // only while it is up: opening the app when Mission Control is gone would open it again
        if isOpen() { _ = toggle() }
    }
}

// MARK: - thumbnails → windows

/// How a thumbnail was matched to a listed window (recorded for debugging; `zonepad debug mc-dump` prints it).
public enum MCMatchRule: String, Equatable, Sendable, Codable {
    /// Its AX title equals the title of exactly one listed window not matched yet.
    case title
    /// Same monitor and aspect ratio (within `MissionControlMatcher.aspectTolerance`): the only such window for the
    /// only such thumbnail, or — several of each, as many windows as thumbnails — the window whose left-to-right and
    /// top-to-bottom rank among them both equal the thumbnail's ranks among its group (fix round 1: never list order).
    /// A guess by geometry: a single pick trusts the window macOS focused after the press instead.
    case orderAspect = "order-aspect"
    /// No window: AXPress still works for a single pick; a multi pick cannot take it.
    case none
}

enum MissionControlMatcher {
    /// Relative aspect ratio difference allowed between a thumbnail and its window (Mission Control scales windows).
    static let aspectTolerance = 0.08

    /// Thumbnail indices in label order: monitor → top → bottom → left → right (as the picker, §17.3), AX order last.
    static func labelOrder(_ frames: [Rect], displays: [DisplayInfo]) -> [Int] {
        guard !displays.isEmpty else { return Array(frames.indices) }
        let monitors = frames.map { WindowPicker.monitor(of: $0, in: displays) }
        return frames.indices.sorted { i, j in
            if monitors[i] != monitors[j] { return monitors[i] < monitors[j] }
            if frames[i].minY != frames[j].minY { return frames[i].minY < frames[j].minY }
            if frames[i].minX != frames[j].minX { return frames[i].minX < frames[j].minX }
            return i < j
        }
    }

    /// One entry per thumbnail (same order): the title rule first for every thumbnail, then position + aspect for the
    /// rest (`MCMatchRule.orderAspect`). `titles` = AX titles by window id (they win over the list's titles).
    static func match(thumbnails: [(frame: Rect, title: String?)], windows: [PickerWindow], titles: [Int: String],
                      displays: [DisplayInfo]) -> [(window: PickerWindow?, rule: MCMatchRule)] {
        var result: [(window: PickerWindow?, rule: MCMatchRule)] = Array(repeating: (nil, .none), count: thumbnails.count)
        var taken = Set<Int>()
        func title(of w: PickerWindow) -> String {
            if let t = titles[w.id], !t.isEmpty { return t }
            return w.title
        }
        for (i, t) in thumbnails.enumerated() {
            guard let name = t.title, !name.isEmpty else { continue }
            let same = windows.filter { title(of: $0) == name }
            guard same.count == 1, !taken.contains(same[0].id) else { continue }
            result[i] = (same[0], .title)
            taken.insert(same[0].id)
        }
        guard !displays.isEmpty else { return result }
        // the groups are taken after the title pass only, so a rank does not shift as matches are made
        let open = thumbnails.indices.filter { result[$0].window == nil }
        let free = windows.filter { !taken.contains($0.id) }
        let thumbMonitor = Dictionary(uniqueKeysWithValues: open.map { ($0, WindowPicker.monitor(of: thumbnails[$0].frame, in: displays)) })
        let windowMonitor = Dictionary(free.map { ($0.id, WindowPicker.monitor(of: $0.frame, in: displays)) }) { a, _ in a }
        for i in open {
            let frame = thumbnails[i].frame
            let group = open.filter { thumbMonitor[$0] == thumbMonitor[i] && sameAspect(thumbnails[$0].frame, frame) }
            let candidates = free.filter { windowMonitor[$0.id] == thumbMonitor[i] && sameAspect($0.frame, frame) }
            guard let w = pick(thumbnail: i, group: group.map { ($0, thumbnails[$0].frame) }, candidates: candidates),
                  !taken.contains(w.id) else { continue }
            result[i] = (w, .orderAspect)
            taken.insert(w.id)
        }
        return result
    }

    /// The window for thumbnail `i` of its same-monitor, same-aspect `group`: the only candidate for the only
    /// thumbnail; with several, the candidate at the thumbnail's rank both left to right and top to bottom. Nil when
    /// the counts differ, two members share a place (stacked windows), or the two ranks name different windows.
    private static func pick(thumbnail i: Int, group: [(index: Int, frame: Rect)], candidates: [PickerWindow]) -> PickerWindow? {
        guard !candidates.isEmpty, group.count == candidates.count else { return nil }
        if candidates.count == 1 { return candidates[0] }
        guard distinctPlaces(group.map(\.frame)), distinctPlaces(candidates.map(\.frame)) else { return nil }
        let byX = { (a: Rect, b: Rect) in a.midX != b.midX ? a.midX < b.midX : a.midY < b.midY }
        let byY = { (a: Rect, b: Rect) in a.midY != b.midY ? a.midY < b.midY : a.midX < b.midX }
        guard let rankX = group.sorted(by: { byX($0.frame, $1.frame) }).firstIndex(where: { $0.index == i }),
              let rankY = group.sorted(by: { byY($0.frame, $1.frame) }).firstIndex(where: { $0.index == i }) else { return nil }
        let x = candidates.sorted { byX($0.frame, $1.frame) }[rankX]
        let y = candidates.sorted { byY($0.frame, $1.frame) }[rankY]
        return x.id == y.id ? x : nil
    }

    /// No two rects with centres within 1 point of each other.
    private static func distinctPlaces(_ rects: [Rect]) -> Bool {
        for (n, a) in rects.enumerated() {
            for b in rects[(n + 1)...] where abs(a.midX - b.midX) <= 1 && abs(a.midY - b.midY) <= 1 { return false }
        }
        return true
    }

    static func sameAspect(_ a: Rect, _ b: Rect) -> Bool {
        guard a.width > 0, a.height > 0, b.width > 0, b.height > 0 else { return false }
        return abs((a.width / a.height) / (b.width / b.height) - 1) <= aspectTolerance
    }
}
