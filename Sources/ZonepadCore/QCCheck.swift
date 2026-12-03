import Foundation

/// spec §25.4 ZP-93 (helper): `zonepad debug qc-windows` — zonepad opens its own test windows that behave like the
/// awkward app kinds and places them through the normal path, then compares frames. It checks the basics on any Mac
/// (a VM too) without installing apps; it does not replace the real app matrix (`docs/qc/TEMPLATE-matrix.md`).
public enum QCKind: String, CaseIterable, Codable, Sendable {
    /// resizes freely (AppKit baseline)
    case free
    /// cannot be resized: only its origin moves (Calculator, System Settings)
    case fixed
    /// large minimum size (Office): the size stops at the minimum
    case minSize = "min"
    /// sizes in cells (terminals): one cell of slack
    case cells
    /// applies its frame a moment later (Electron): the verify loop must still land it
    case async
}

public struct QCResult: Equatable, Sendable {
    public var kind: QCKind
    public var address: String
    public var target: Rect
    public var actual: Rect?
    public var passed: Bool
    public var note: String
    public init(kind: QCKind, address: String, target: Rect, actual: Rect?, passed: Bool, note: String) {
        self.kind = kind; self.address = address; self.target = target; self.actual = actual; self.passed = passed
        self.note = note
    }
}

public enum QCCheck {
    /// On the current monitor (`0`): a quarter, the opposite quarter, a half, the diagonal merge to the whole screen.
    public static let addresses = ["0.3.1", "0.3.w", "0.2.2", "0.3.1w"]
    /// The `min` window's minimum size, as a share of its screen's visible frame: bigger than a quarter or a half on
    /// any monitor (a fixed size would be smaller than a quarter of a large monitor: nothing to test there).
    public static let minRatio = 0.6
    public static func minSize(visibleWidth: Double, visibleHeight: Double) -> (width: Double, height: Double) {
        ((visibleWidth * minRatio).rounded(), (visibleHeight * minRatio).rounded())
    }
    /// The kinds that imitate an app by overriding AppKit's frame methods: a placement that never went through the
    /// override proves nothing (`notExercised`).
    public static let emulated: Set<QCKind> = [.minSize, .cells, .async]
    public static let notExercised = "not exercised (AX bypassed the override)"
    /// The `cells` window's cell (like a terminal's character cell).
    public static let cell = (width: 9.0, height: 18.0)
    /// The `async` window applies a frame this long after it is asked.
    public static let asyncDelay = 0.3
    /// Frame tolerance (spec §25.4: 2 px; one cell for `cells`).
    public static let tolerance = 2.0
    /// Seconds after a placement before the frame is read (the verify loop runs to 0.8 s and corrects after that).
    public static let settle = 2.0

    /// `--kinds free,cells`; nil = a name zonepad does not know.
    public static func parseKinds(_ text: String) -> [QCKind]? {
        var out: [QCKind] = []
        for part in text.split(separator: ",", omittingEmptySubsequences: false) {
            guard let k = QCKind(rawValue: String(part).trimmingCharacters(in: .whitespaces)) else { return nil }
            if !out.contains(k) { out.append(k) }
        }
        return out.isEmpty ? nil : out
    }

    /// The frame the window should end with for `target`: fixed keeps its size, min stops at `minSize` (the helper's).
    public static func expected(_ kind: QCKind, target: Rect, size: (width: Double, height: Double),
                                minSize: (width: Double, height: Double) = (0, 0)) -> Rect {
        switch kind {
        case .fixed: return Rect(x: target.x, y: target.y, width: size.width, height: size.height)
        case .minSize: return Rect(x: target.x, y: target.y, width: max(target.width, minSize.width),
                                   height: max(target.height, minSize.height))
        case .free, .cells, .async: return target
        }
    }

    /// Pass = origin within 2 px and size within 2 px (cells: within one cell) of `expected`.
    public static func judge(_ kind: QCKind, address: String, target: Rect, expected e: Rect, actual: Rect?) -> QCResult {
        guard let a = actual else {
            return QCResult(kind: kind, address: address, target: target, actual: nil, passed: false, note: "window gone")
        }
        let t = tolerance
        let slackW = kind == .cells ? cell.width + t : t, slackH = kind == .cells ? cell.height + t : t
        var off: [String] = []
        if abs(a.x - e.x) > t || abs(a.y - e.y) > t { off.append("origin") }
        if abs(a.width - e.width) > slackW || abs(a.height - e.height) > slackH { off.append("size") }
        return QCResult(kind: kind, address: address, target: target, actual: a, passed: off.isEmpty,
                        note: off.isEmpty ? "ok" : "off: " + off.joined(separator: " + "))
    }

    /// The CLI reply: one line per case and a total (English).
    public static func report(_ results: [QCResult]) -> String {
        func f(_ r: Rect?) -> String {
            guard let r else { return "-" }
            return "\(Int(r.x.rounded())),\(Int(r.y.rounded())) \(Int(r.width.rounded()))x\(Int(r.height.rounded()))"
        }
        var lines = results.map { r in
            "\(r.passed ? "pass" : "FAIL") \(r.kind.rawValue.padding(toLength: 5, withPad: " ", startingAt: 0)) "
                + "\(r.address.padding(toLength: 7, withPad: " ", startingAt: 0)) target \(f(r.target)) actual \(f(r.actual)) \(r.note)"
        }
        let failed = results.filter { !$0.passed }.count
        lines.append("qc-windows: \(results.count - failed)/\(results.count) passed")
        return lines.joined(separator: "\n")
    }
}
