import AppKit
import ApplicationServices
import Carbon.HIToolbox
import ZonepadCore

// ZP-57 step 0 (spec §20.2 spike S-MC): `zonepad debug mc-dump` — opens the real Mission Control from inside the
// trusted app, dumps the Dock process's AX tree, checks whether a zonepad overlay window sits above Mission Control,
// then closes it. Public API only (NSWorkspace, AX, CGWindowList, CGEvent). Title text is left out unless asked.

// MARK: - Records (pure)

struct MCProbeRect: Codable, Equatable {
    var x: Double, y: Double, width: Double, height: Double

    init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
    init(_ r: CGRect) { self.init(x: Double(r.minX), y: Double(r.minY), width: Double(r.width), height: Double(r.height)) }

    func isInside(_ o: MCProbeRect, tolerance: Double = 1) -> Bool {
        x >= o.x - tolerance && y >= o.y - tolerance
            && x + width <= o.x + o.width + tolerance && y + height <= o.y + o.height + tolerance
    }
}

/// What the walker read from one AX element, before the privacy filter.
struct MCProbeRawAttributes: Equatable {
    var role: String?
    var subrole: String?
    var roleDescription: String?
    var title: String?
    var description: String?
    var identifier: String?
    var frame: MCProbeRect?
    var childCount: Int
    var actions: [String]
}

struct MCProbeElement: Codable, Equatable {
    var index: Int
    var parent: Int?
    var depth: Int
    var role: String?
    var subrole: String?
    var roleDescription: String?
    var hasTitle: Bool
    var titleLength: Int
    /// Only with `--titles`.
    var title: String?
    var hasDescription: Bool
    var descriptionLength: Int
    /// AXDescription text, only with `--titles`.
    var descriptionText: String?
    var identifier: String?
    /// AX global coordinates (top-left origin, y down) — the same space as `displays`.
    var frame: MCProbeRect?
    var childCount: Int
    var actions: [String]
    var pressable: Bool

    init(index: Int, parent: Int?, depth: Int, raw: MCProbeRawAttributes, includeTitles: Bool) {
        self.index = index; self.parent = parent; self.depth = depth
        role = raw.role; subrole = raw.subrole; roleDescription = raw.roleDescription
        let title = raw.title ?? ""
        hasTitle = !title.isEmpty; titleLength = title.count
        self.title = includeTitles && !title.isEmpty ? title : nil
        let desc = raw.description ?? ""
        hasDescription = !desc.isEmpty; descriptionLength = desc.count
        descriptionText = includeTitles && !desc.isEmpty ? desc : nil
        identifier = raw.identifier
        frame = raw.frame
        childCount = raw.childCount
        actions = raw.actions
        pressable = raw.actions.contains(kAXPressAction as String)
    }
}

/// One on-screen window owned by the Dock. `order` = index in the whole on-screen list (front to back).
struct MCProbeWindow: Codable, Equatable {
    var number: Int
    var layer: Int
    var bounds: MCProbeRect
    var alpha: Double
    var order: Int
}

struct MCProbePoll: Codable, Equatable {
    var elapsedMs: Int
    var elementCount: Int
}

struct MCProbeOverlay: Codable, Equatable {
    var levelName: String
    var level: Int
    var windowNumber: Int
    var listed: Bool
    var order: Int?
    /// nil = unknown (panel not listed, or no Mission Control window seen to compare with).
    var aboveMissionControl: Bool?
}

/// §20.2 stage A: one thumbnail the bridge read (`mc.windows`), in label order, with the rule that matched it to a
/// listed window. Title length only.
struct MCProbeThumbnail: Codable, Equatable {
    var label: Int
    var frame: MCProbeRect
    var titleLength: Int
    var rule: MCMatchRule

    /// The same matching and label order as the picker (`MissionControlMatcher`).
    static func make(thumbnails: [(frame: Rect, title: String?)], windows: [PickerWindow], titles: [Int: String],
                     displays: [DisplayInfo]) -> [MCProbeThumbnail] {
        let matches = MissionControlMatcher.match(thumbnails: thumbnails, windows: windows, titles: titles, displays: displays)
        let order = MissionControlMatcher.labelOrder(thumbnails.map(\.frame), displays: displays)
        return order.enumerated().map { rank, i in
            let f = thumbnails[i].frame
            return MCProbeThumbnail(label: rank + 1, frame: MCProbeRect(x: f.x, y: f.y, width: f.width, height: f.height),
                                    titleLength: thumbnails[i].title?.count ?? 0, rule: matches[i].rule)
        }
    }
}

/// What the probe matches thumbnails against: the picker's window list, AX titles and the displays in order.
struct MCProbeWindowContext {
    var windows: [PickerWindow]
    var titles: [Int: String]
    var displays: [DisplayInfo]
}

struct MCProbeCloseAttempt: Codable, Equatable {
    var method: String
    var issued: Bool
    var missionControlWindowsLeft: Int
    var closed: Bool
}

struct MCProbeReport: Codable, Equatable {
    var schema = 1
    var startedAt: String
    var finishedAt: String?
    var macOS: String
    var buildCommit: String?
    var options: MCDumpOptions
    var titlesIncluded: Bool
    var dockPid: Int32?
    var displays: [MCProbeRect] = []
    var dockWindowsBefore: [MCProbeWindow] = []
    var baselineElementCount: Int?
    var openMethod: String?
    var opened = false
    var polls: [MCProbePoll] = []
    var stable = false
    var elementsTruncated = false
    /// The Dock app element's attribute names while Mission Control is open.
    var dockRootAttributes: [String] = []
    var elements: [MCProbeElement] = []
    var dockWindowsDuring: [MCProbeWindow] = []
    /// §20.2 stage A: what the picker's bridge reads from the same tree, with the match rule per thumbnail.
    var thumbnails: [MCProbeThumbnail] = []
    /// Dock windows present during Mission Control but not before.
    var missionControlWindows: [Int] = []
    var overlays: [MCProbeOverlay] = []
    var closeAttempts: [MCProbeCloseAttempt] = []
    var dockWindowsAfter: [MCProbeWindow] = []
    var notes: [String] = []

    static func empty(startedAt: String, options: MCDumpOptions) -> MCProbeReport {
        MCProbeReport(startedAt: startedAt, macOS: ProcessInfo.processInfo.operatingSystemVersionString,
                      options: options, titlesIncluded: options.titles)
    }

    static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }
}

enum MCProbeAnalysis {
    static let thumbnailRoles: Set<String> = ["AXButton", "AXImage"]

    /// A window thumbnail look-alike: AXButton / AXImage larger than 80×50 that answers AXPress.
    static func isThumbnailCandidate(_ e: MCProbeElement) -> Bool {
        guard let role = e.role, thumbnailRoles.contains(role) else { return false }
        return isPressableLarge(e)
    }

    static func isPressableLarge(_ e: MCProbeElement) -> Bool {
        guard e.pressable, let f = e.frame else { return false }
        return f.width > 80 && f.height > 50
    }

    static func roleKey(_ e: MCProbeElement) -> String {
        let role = e.role ?? "(no role)"
        guard let sub = e.subrole, !sub.isEmpty else { return role }
        return role + "/" + sub
    }

    static func roleCounts(_ elements: [MCProbeElement]) -> [String: Int] {
        elements.reduce(into: [:]) { $0[roleKey($1), default: 0] += 1 }
    }

    static func insideADisplay(_ r: MCProbeRect, _ displays: [MCProbeRect]) -> Bool {
        displays.contains { r.isInside($0) }
    }

    static func missionControlWindows(before: [MCProbeWindow], during: [MCProbeWindow]) -> [MCProbeWindow] {
        let old = Set(before.map(\.number))
        return during.filter { !old.contains($0.number) }
    }

    static func missionControlWindowsLeft(missionControl: Set<Int>, now: [MCProbeWindow]) -> Int {
        now.filter { missionControl.contains($0.number) }.count
    }

    /// `order` = on-screen window numbers front to back (CGWindowList order).
    static func overlayVerdict(order: [Int], panel: Int, missionControl: Set<Int>)
        -> (listed: Bool, order: Int?, aboveMissionControl: Bool?) {
        guard let at = order.firstIndex(of: panel) else { return (false, nil, nil) }
        let mc = order.enumerated().filter { missionControl.contains($0.element) }.map(\.offset)
        guard let frontMost = mc.min() else { return (true, at, nil) }
        return (true, at, at < frontMost)
    }
}

struct MCProbeSummary: Codable, Equatable {
    var opened: Bool
    var openMethod: String?
    var stable: Bool
    var settledMs: Int?
    var baselineElementCount: Int?
    var elementCount: Int
    var elementsTruncated: Bool
    var roleCounts: [String: Int]
    var thumbnailCandidates: Int
    var thumbnailCandidatesInsideDisplays: Int
    var pressableLarge: Int
    var dockWindowsBefore: Int
    var dockWindowsDuring: Int
    var missionControlWindowCount: Int
    var overlayRun: Bool
    /// levelName → "yes" | "no" | "unknown" | "not listed"
    var overlayAbove: [String: String]
    var overlayLines: [String]
    var closeTried: [String]
    var closedBy: String?
    var bridgeThumbnails: Int
    var thumbnailLines: [String]
    var notes: [String]

    static func make(_ r: MCProbeReport) -> MCProbeSummary {
        let candidates = r.elements.filter(MCProbeAnalysis.isThumbnailCandidate)
        let inside = candidates.filter { $0.frame.map { MCProbeAnalysis.insideADisplay($0, r.displays) } ?? false }
        var above: [String: String] = [:]
        var lines: [String] = []
        for o in r.overlays {
            let verdict = !o.listed ? "not listed" : o.aboveMissionControl.map { $0 ? "yes" : "no" } ?? "unknown"
            above[o.levelName] = verdict
            lines.append("overlay \(o.levelName) (level \(o.level)) above MC: \(verdict)" + (o.order.map { " · order \($0)" } ?? ""))
        }
        return MCProbeSummary(
            opened: r.opened, openMethod: r.openMethod, stable: r.stable, settledMs: r.polls.last?.elapsedMs,
            baselineElementCount: r.baselineElementCount, elementCount: r.elements.count,
            elementsTruncated: r.elementsTruncated, roleCounts: MCProbeAnalysis.roleCounts(r.elements),
            thumbnailCandidates: candidates.count, thumbnailCandidatesInsideDisplays: inside.count,
            pressableLarge: r.elements.filter(MCProbeAnalysis.isPressableLarge).count,
            dockWindowsBefore: r.dockWindowsBefore.count, dockWindowsDuring: r.dockWindowsDuring.count,
            missionControlWindowCount: r.missionControlWindows.count, overlayRun: r.options.overlay,
            overlayAbove: above, overlayLines: lines, closeTried: r.closeAttempts.map(\.method),
            closedBy: r.closeAttempts.first(where: \.closed)?.method, bridgeThumbnails: r.thumbnails.count,
            thumbnailLines: r.thumbnails.map { t in
                "thumbnail \(t.label): \(Int(t.frame.width))×\(Int(t.frame.height)) · title length \(t.titleLength) · match \(t.rule.rawValue)"
            }, notes: r.notes)
    }

    var text: String {
        var out = ["mission control probe (ZP-57 step 0)"]
        out.append("opened: \(opened ? "yes" : "no")" + (openMethod.map { " (\($0))" } ?? "")
                   + " · stable: \(stable ? "yes" : "no")" + (settledMs.map { " at \($0) ms" } ?? "")
                   + (baselineElementCount.map { " · elements before MC: \($0)" } ?? ""))
        out.append("elements during MC: \(elementCount)" + (elementsTruncated ? " (truncated)" : ""))
        let roles = roleCounts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
        out.append("roles: " + (roles.isEmpty ? "none" : roles.map { "\($0.key) \($0.value)" }.joined(separator: ", ")))
        out.append("thumbnail candidates: \(thumbnailCandidates) (inside a display: \(thumbnailCandidatesInsideDisplays))"
                   + " · pressable > 80×50 any role: \(pressableLarge)")
        out.append("bridge thumbnails (mc.windows): \(bridgeThumbnails)")
        out += thumbnailLines
        out.append("Dock windows: before \(dockWindowsBefore) · during \(dockWindowsDuring) · new during MC \(missionControlWindowCount)")
        out += overlayRun ? (overlayLines.isEmpty ? ["overlay: no panel shown"] : overlayLines) : ["overlay: not run (add --overlay)"]
        let tried = closeTried.isEmpty ? "" : " (tried: \(closeTried.joined(separator: ", ")))"
        if let closedBy {
            out.append("close: \(closedBy)\(tried)")
        } else if closeTried.isEmpty {
            out.append("close: not attempted")
        } else {
            out.append("close: FAILED\(tried) — press esc if Mission Control is still open")
        }
        out += notes.map { "note: \($0)" }
        return out.joined(separator: "\n")
    }
}

// MARK: - Device run (main thread; not unit-tested)

final class MissionControlProbe {
    /// Keeps the running probe alive; a second request while one runs is refused.
    private static var current: MissionControlProbe?

    static let pollInterval: TimeInterval = 0.1
    static let pollLimitMs = 1500
    static let stableMinMs = 800
    static let maxDepth = 8
    static let maxElements = 4000
    static let walkBudget: TimeInterval = 0.8
    static let overlayShow: TimeInterval = 0.5
    static let closeWaitMs = 1000

    private let options: MCDumpOptions
    private let completion: (ZonepadResponse) -> Void
    private let windows: (() -> MCProbeWindowContext)?
    private var report: MCProbeReport
    private var dockPid: pid_t = 0
    private var openedAt = Date()
    private var counts: [Int] = []
    private var missionControl: Set<Int> = []
    private var panels: [(name: String, panel: NSPanel)] = []

    /// `windows`: the picker's window list for the match rules (§20.2); nil = no thumbnail matching.
    static func run(options: MCDumpOptions, buildCommit: String?, windows: (() -> MCProbeWindowContext)? = nil,
                    completion: @escaping (ZonepadResponse) -> Void) {
        guard current == nil else {
            completion(ZonepadResponse(ok: false, message: "a Mission Control probe is already running")); return
        }
        let probe = MissionControlProbe(options: options, buildCommit: buildCommit, windows: windows, completion: completion)
        current = probe
        probe.begin()
    }

    private init(options: MCDumpOptions, buildCommit: String?, windows: (() -> MCProbeWindowContext)?,
                 completion: @escaping (ZonepadResponse) -> Void) {
        self.options = options
        self.windows = windows
        self.completion = completion
        report = .empty(startedAt: ISO8601DateFormatter().string(from: Date()), options: options)
        report.buildCommit = buildCommit
    }

    private func begin() {
        guard let pid = MissionControlApp.dockPid() else {
            report.notes.append("Dock process not found")
            finish(); return
        }
        dockPid = pid
        report.dockPid = dockPid
        report.displays = Self.displays()
        report.dockWindowsBefore = dockWindows(Self.onScreenWindows())
        report.baselineElementCount = walk().elements.count

        report.openMethod = "NSWorkspace.open(\(MissionControlApp.url.path))"
        report.opened = MissionControlApp.toggle()
        guard report.opened else {
            report.notes.append("NSWorkspace could not open Mission Control")
            finish(); return
        }
        openedAt = Date()
        after(Self.pollInterval) { self.poll() }
    }

    private func elapsedMs() -> Int { Int(Date().timeIntervalSince(openedAt) * 1000) }

    private func poll() {
        let (elements, truncated) = walk()
        let ms = elapsedMs()
        report.polls.append(MCProbePoll(elapsedMs: ms, elementCount: elements.count))
        report.elements = elements
        report.elementsTruncated = truncated
        counts.append(elements.count)
        let lastThree = counts.suffix(3)
        let changed = elements.count != report.baselineElementCount
        report.stable = lastThree.count == 3 && Set(lastThree).count == 1 && (changed || ms >= Self.stableMinMs)
        if report.stable || ms >= Self.pollLimitMs {
            if !report.stable { report.notes.append("element count did not settle within \(Self.pollLimitMs) ms") }
            report.dockRootAttributes = Self.attributeNames(AXUIElementCreateApplication(dockPid))
            if let context = windows?() {
                let found = MissionControlTree.thumbnails(SystemMCAXNode(AXUIElementCreateApplication(dockPid)))
                report.thumbnails = MCProbeThumbnail.make(thumbnails: found.map { (frame: $0.frame, title: $0.title) },
                                                          windows: context.windows, titles: context.titles,
                                                          displays: context.displays)
            }
            report.dockWindowsDuring = dockWindows(Self.onScreenWindows())
            missionControl = Set(MCProbeAnalysis.missionControlWindows(before: report.dockWindowsBefore,
                                                                      during: report.dockWindowsDuring).map(\.number))
            report.missionControlWindows = missionControl.sorted()
            if options.overlay { showOverlays() } else { startClosing() }
        } else {
            after(Self.pollInterval) { self.poll() }
        }
    }

    // MARK: overlay level

    private func showOverlays() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else {
            report.notes.append("no screen for the overlay test"); startClosing(); return
        }
        let mid = NSPoint(x: screen.frame.midX, y: screen.frame.midY)
        // red, left = .screenSaver (zonepad's overlay level); blue, right = CGShieldingWindowLevel()
        let specs: [(String, NSWindow.Level, NSColor, CGFloat)] = [
            ("screenSaver", .screenSaver, .systemRed, mid.x - 50),
            ("shielding", NSWindow.Level(rawValue: Int(CGShieldingWindowLevel())), .systemBlue, mid.x + 10),
        ]
        for (name, level, color, x) in specs {
            let p = NSPanel(contentRect: NSRect(x: x, y: mid.y - 20, width: 40, height: 40),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isOpaque = true
            p.backgroundColor = color
            p.hasShadow = false
            p.ignoresMouseEvents = true
            p.level = level
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]  // as OverlayPanel
            p.isReleasedWhenClosed = false
            p.hidesOnDeactivate = false
            p.orderFrontRegardless()
            panels.append((name, p))
        }
        after(0.15) {
            let order = Self.onScreenWindows().compactMap { ($0[kCGWindowNumber as String] as? NSNumber)?.intValue }
            for (name, p) in self.panels {
                let v = MCProbeAnalysis.overlayVerdict(order: order, panel: p.windowNumber, missionControl: self.missionControl)
                self.report.overlays.append(MCProbeOverlay(levelName: name, level: p.level.rawValue, windowNumber: p.windowNumber,
                                                           listed: v.listed, order: v.order, aboveMissionControl: v.aboveMissionControl))
            }
            self.after(Self.overlayShow - 0.15) {
                for (_, p) in self.panels { p.orderOut(nil) }
                self.panels.removeAll()
                self.startClosing()
            }
        }
    }

    // MARK: close

    private func startClosing() {
        var methods = ["toggle-app", "esc-to-dock", "esc-hid"]
        let sawSomething = !missionControl.isEmpty || report.elements.count != report.baselineElementCount
        if !sawSomething {
            // opening the app again would reopen Mission Control if it never showed; esc is harmless either way
            methods.removeFirst()
            report.notes.append("no Mission Control trace (no new Dock window, no AX change): skipped toggle-app close")
        }
        if missionControl.isEmpty {
            report.notes.append("no new Dock window during MC: close judged by the Dock AX element count returning to its size before MC")
        }
        close(methods)
    }

    private func close(_ methods: [String]) {
        guard let method = methods.first else { finish(); return }
        let issued: Bool
        switch method {
        case "toggle-app":
            issued = MissionControlApp.toggle()
        case "esc-to-dock":
            issued = postEscape { $0.postToPid(self.dockPid) }
        default:
            issued = postEscape { $0.post(tap: .cghidEventTap) }
        }
        let start = Date()
        func check() {
            let left: Int
            let closed: Bool
            if missionControl.isEmpty {
                // no Mission Control window to watch: the Dock AX tree back to its size before MC
                left = 0
                closed = walk().elements.count == report.baselineElementCount
            } else {
                left = MCProbeAnalysis.missionControlWindowsLeft(missionControl: missionControl, now: dockWindows(Self.onScreenWindows()))
                closed = left == 0
            }
            let waited = Int(Date().timeIntervalSince(start) * 1000)
            if closed || waited >= Self.closeWaitMs {
                report.closeAttempts.append(MCProbeCloseAttempt(method: method, issued: issued,
                                                                missionControlWindowsLeft: left, closed: closed))
                if closed { finish() } else { close(Array(methods.dropFirst())) }
            } else {
                after(Self.pollInterval, check)
            }
        }
        after(Self.pollInterval, check)
    }

    private func postEscape(_ post: (CGEvent) -> Void) -> Bool {
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Escape), keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Escape), keyDown: false) else { return false }
        post(down); post(up)
        return true
    }

    // MARK: finish

    private func finish() {
        if dockPid != 0 { report.dockWindowsAfter = dockWindows(Self.onScreenWindows()) }
        report.finishedAt = ISO8601DateFormatter().string(from: Date())
        let summary = MCProbeSummary.make(report)
        var message = summary.text
        var ok = true
        do {
            let url = try write(summary)
            message += "\nwritten: \(url.path)\nsummary: \(url.deletingPathExtension().appendingPathExtension("txt").path)"
        } catch {
            ok = false
            message += "\nwrite failed: \(error.localizedDescription)"
        }
        let json = (try? JSONEncoder().encode(summary)).map { String(decoding: $0, as: UTF8.self) }
        Self.current = nil
        completion(ZonepadResponse(ok: ok, message: message, json: json))
    }

    private func write(_ summary: MCProbeSummary) throws -> URL {
        let url: URL
        if let out = options.out {
            url = URL(fileURLWithPath: out)
        } else {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyyMMdd'T'HHmmss"
            url = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Logs/Zonepad/mc-dump-\(f.string(from: Date())).json")
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try MCProbeReport.encoder.encode(report).write(to: url, options: .atomic)
        try Data((summary.text + "\n").utf8).write(to: url.deletingPathExtension().appendingPathExtension("txt"), options: .atomic)
        return url
    }

    // MARK: AX walk

    private func walk() -> (elements: [MCProbeElement], truncated: Bool) {
        var out: [MCProbeElement] = []
        var truncated = false
        let deadline = Date().addingTimeInterval(Self.walkBudget)
        func visit(_ e: AXUIElement, depth: Int, parent: Int?) {
            if out.count >= Self.maxElements || Date() > deadline { truncated = true; return }
            let children = AXSupport.elements(e, kAXChildrenAttribute)
            let index = out.count
            out.append(MCProbeElement(index: index, parent: parent, depth: depth,
                                      raw: Self.attributes(e, childCount: children.count), includeTitles: options.titles))
            guard depth < Self.maxDepth else { return }
            for c in children { visit(c, depth: depth + 1, parent: index) }
        }
        visit(AXUIElementCreateApplication(dockPid), depth: 0, parent: nil)
        return (out, truncated)
    }

    private static func attributes(_ e: AXUIElement, childCount: Int) -> MCProbeRawAttributes {
        func string(_ a: String) -> String? { AXSupport.copy(e, a) as? String }
        var frame: MCProbeRect?
        if let p = AXSupport.point(e, kAXPositionAttribute), let s = AXSupport.size(e, kAXSizeAttribute) {
            frame = MCProbeRect(CGRect(origin: p, size: s))
        }
        var names: CFArray?
        let actions = AXUIElementCopyActionNames(e, &names) == .success ? (names as? [String] ?? []) : []
        return MCProbeRawAttributes(role: string(kAXRoleAttribute), subrole: string(kAXSubroleAttribute),
                                    roleDescription: string(kAXRoleDescriptionAttribute), title: string(kAXTitleAttribute),
                                    description: string(kAXDescriptionAttribute), identifier: string(kAXIdentifierAttribute),
                                    frame: frame, childCount: childCount, actions: actions)
    }

    private static func attributeNames(_ e: AXUIElement) -> [String] {
        var names: CFArray?
        guard AXUIElementCopyAttributeNames(e, &names) == .success else { return [] }
        return (names as? [String] ?? []).sorted()
    }

    // MARK: windows · displays

    private static func onScreenWindows() -> [[String: Any]] {
        CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    }

    private func dockWindows(_ list: [[String: Any]]) -> [MCProbeWindow] {
        list.enumerated().compactMap { i, w in
            guard (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == dockPid,
                  let number = (w[kCGWindowNumber as String] as? NSNumber)?.intValue else { return nil }
            let bounds = (w[kCGWindowBounds as String] as? NSDictionary)
                .flatMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) } ?? .zero
            return MCProbeWindow(number: number, layer: (w[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0,
                                 bounds: MCProbeRect(bounds), alpha: (w[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1,
                                 order: i)
        }
    }

    /// CG global display bounds (top-left origin) — the AX coordinate space.
    private static func displays() -> [MCProbeRect] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).map { MCProbeRect(CGDisplayBounds($0)) }
    }

    private func after(_ seconds: TimeInterval, _ work: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }
}
