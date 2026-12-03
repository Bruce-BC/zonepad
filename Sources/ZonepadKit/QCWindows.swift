import AppKit
import Foundation
import ZonepadCore

/// spec §25.4 ZP-93 helper (`zonepad debug qc-windows`): a test window that behaves like an awkward app kind. It runs
/// in a helper process (`zonepad __qc-window <kind>`), so the app places it through the normal AX path like any other
/// app's window (the app never lists its own windows).
public final class QCTestWindow: NSWindow {
    public let kind: QCKind
    /// `async`: when a requested frame is applied (main queue by default; tests use a manual scheduler).
    public var after: (Double, @escaping () -> Void) -> Void = { delay, work in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
    /// Set while a frame is applied as is (setting up, or an `async` frame coming due).
    private var applyingAsIs = false
    /// Each request that goes through an override (`setFrame` · `setFrameOrigin`): the helper prints `hit <method>`
    /// so the runner can tell an imitation that was never exercised from a pass (spec §25.4, review I1).
    public var onHit: (String) -> Void = { method in print("\(QCHost.hitPrefix)\(method)"); fflush(stdout) }

    init(kind: QCKind, contentRect: NSRect, styleMask: NSWindow.StyleMask) {
        self.kind = kind
        super.init(contentRect: contentRect, styleMask: styleMask, backing: .buffered, defer: true)
    }

    /// A window of `kind` at `origin` (AppKit coordinates), `QCHost.size` big, not shown; `minSize` = the `min`
    /// kind's minimum (`QCCheck.minSize` of its screen).
    public static func make(_ kind: QCKind, origin: NSPoint, minSize: NSSize = NSSize(width: 900, height: 700)) -> QCTestWindow {
        var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable]
        if kind != .fixed { style.insert(.resizable) }  // fixed: AX reports the size as not settable
        let size = NSSize(width: QCHost.size.width, height: QCHost.size.height)
        let w = QCTestWindow(kind: kind, contentRect: NSRect(origin: origin, size: size), styleMask: style)
        w.isReleasedWhenClosed = false
        w.title = "zonepad QC \(kind.rawValue)"
        if kind == .minSize { w.minSize = minSize }
        if kind == .cells { w.resizeIncrements = NSSize(width: QCCheck.cell.width, height: QCCheck.cell.height) }
        w.asIs { w.setFrame(NSRect(origin: origin, size: size), display: false) }
        return w
    }

    private func asIs(_ body: () -> Void) {
        applyingAsIs = true
        body()
        applyingAsIs = false
    }

    override public func setFrame(_ frameRect: NSRect, display flag: Bool) {
        guard !applyingAsIs else { super.setFrame(frameRect, display: flag); return }
        onHit("setFrame")
        var f = frameRect
        switch kind {
        case .free, .fixed: break
        case .minSize:  // like Office: never smaller than its minimum
            f.size.width = max(f.width, minSize.width)
            f.size.height = max(f.height, minSize.height)
        case .cells:  // like a terminal: whole cells only
            f.size.width = (f.width / QCCheck.cell.width).rounded(.down) * QCCheck.cell.width
            f.size.height = (f.height / QCCheck.cell.height).rounded(.down) * QCCheck.cell.height
        case .async:  // like Electron: the frame comes a moment later
            after(QCCheck.asyncDelay) { [weak self] in self?.asIs { self?.setFrame(f, display: flag) } }
            return
        }
        super.setFrame(f, display: flag)
    }

    override public func setFrameOrigin(_ point: NSPoint) {
        guard kind == .async, !applyingAsIs else { super.setFrameOrigin(point); return }
        onHit("setFrameOrigin")
        after(QCCheck.asyncDelay) { [weak self] in self?.asIs { self?.setFrameOrigin(point) } }
    }
}

/// The helper process: one test window until its parent closes stdin (or 2 minutes pass).
public enum QCHost {
    public static let size = (width: 500.0, height: 400.0)
    /// The hidden first argument of the helper process.
    public static let argument = "__qc-window"
    static let lifetime = 120.0
    /// The helper's stdout lines: `min <w> <h>` once, then `hit <method>` per overridden frame request.
    static let hitPrefix = "hit ", minPrefix = "min "

    public static func run(_ kind: QCKind) -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let min = QCCheck.minSize(visibleWidth: screen.width, visibleHeight: screen.height)
        print("\(minPrefix)\(Int(min.width)) \(Int(min.height))"); fflush(stdout)
        let w = QCTestWindow.make(kind, origin: NSPoint(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2),
                                  minSize: NSSize(width: min.width, height: min.height))
        let label = NSTextField(labelWithString: "zonepad QC — \(kind.rawValue) (closes by itself)")
        label.frame = NSRect(x: 16, y: 16, width: size.width - 32, height: 24)
        w.contentView?.addSubview(label)
        w.orderFrontRegardless()
        DispatchQueue.global().async {  // the parent closed the pipe (done, or the app quit)
            _ = FileHandle.standardInput.readDataToEndOfFile()
            exit(0)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + lifetime) { exit(0) }
        withExtendedLifetime(w) { app.run() }
        exit(0)
    }

    /// Starts `zonepad __qc-window <kind>` from this executable; nil = it could not start.
    public static func launch(_ kind: QCKind) -> QCRunner.Helper? {
        guard let exe = Bundle.main.executableURL else { return nil }
        let p = Process()
        p.executableURL = exe
        p.arguments = [argument, kind.rawValue]
        let pipe = Pipe(), out = Pipe(), lines = HelperOutput()
        p.standardInput = pipe
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        out.fileHandleForReading.readabilityHandler = lines.reader
        do { try p.run() } catch { return nil }
        return QCRunner.Helper(pid: p.processIdentifier, kind: kind, hits: { lines.hits }, minSize: { lines.minSize }) {
            out.fileHandleForReading.readabilityHandler = nil
            try? pipe.fileHandleForWriting.close()
            if p.isRunning { p.terminate() }
        }
    }
}

/// What the helper printed (read on a pipe thread, asked on main).
final class HelperOutput: @unchecked Sendable {
    private let lock = NSLock()
    private var pending = ""
    private var hitCount = 0
    private var min: (width: Double, height: Double)?

    var hits: Int { lock.lock(); defer { lock.unlock() }; return hitCount }
    var minSize: (width: Double, height: Double)? { lock.lock(); defer { lock.unlock() }; return min }

    /// The pipe's readability handler: reads what came; empty = the helper's output ended (fix round 2 N5: the
    /// handler goes, or Foundation keeps calling it with nothing).
    func reader(_ h: FileHandle) {
        let data = h.availableData
        guard !data.isEmpty else { h.readabilityHandler = nil; return }
        add(data)
    }

    func add(_ data: Data) {
        lock.lock(); defer { lock.unlock() }
        pending += String(decoding: data, as: UTF8.self)
        while let nl = pending.firstIndex(of: "\n") {
            let line = String(pending[..<nl])
            pending = String(pending[pending.index(after: nl)...])
            if line.hasPrefix(QCHost.hitPrefix) { hitCount += 1 }
            if line.hasPrefix(QCHost.minPrefix) {
                let n = line.dropFirst(QCHost.minPrefix.count).split(separator: " ").compactMap { Double($0) }
                if n.count == 2 { min = (n[0], n[1]) }
            }
        }
    }
}

/// Opens each kind's helper, places its window at every `QCCheck.addresses` through the normal path, reads the frame
/// after `QCCheck.settle` and judges it; one kind at a time, each helper closed before the next. Main thread.
public final class QCRunner {
    public struct Helper {
        public var pid: Int32
        public var kind: QCKind
        /// How many frame requests went through the window's override so far.
        public var hits: () -> Int
        /// The `min` kind's minimum size, as the helper reported it (nil = not yet).
        public var minSize: () -> (width: Double, height: Double)?
        public var terminate: () -> Void
        public init(pid: Int32, kind: QCKind, hits: @escaping () -> Int = { 0 },
                    minSize: @escaping () -> (width: Double, height: Double)? = { nil }, terminate: @escaping () -> Void) {
            self.pid = pid; self.kind = kind; self.hits = hits; self.minSize = minSize; self.terminate = terminate
        }
    }

    public var launch: (QCKind) -> Helper? = QCHost.launch
    /// The helper's window (AX), nil until it shows.
    public var findWindow: (Int32) -> WindowPort? = { _ in nil }
    public var place: (ZoneAddress, WindowPort) -> PlacementOutcome = { _, _ in .noWindow }
    public var schedule: (Double, @escaping () -> Void) -> Void = { delay, work in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
    public var addresses = QCCheck.addresses
    /// A helper is up: its placements stay out of the recent splits (review I2 · fix round 2 N2 — the user's own
    /// placements during the run still count; `PlacementService.unrecordedPIDs`).
    public var helperStarted: (Int32) -> Void = { _ in }
    /// After a helper is closed: its locks and pins go at once (`WindowModeService.appTerminated`).
    public var helperGone: (Int32) -> Void = { _ in }
    static let findTries = 25
    static let findInterval = 0.2

    public init() {}

    public func run(_ kinds: [QCKind], done finish: @escaping ([QCResult]) -> Void) {
        var results: [QCResult] = []
        let done = finish
        let blank = Rect(x: 0, y: 0, width: 0, height: 0)

        func failAll(_ kind: QCKind, _ note: String) {
            for a in addresses {
                results.append(QCResult(kind: kind, address: a, target: blank, actual: nil, passed: false, note: note))
            }
        }

        func runKind(_ i: Int) {
            guard i < kinds.count else { done(results); return }
            let kind = kinds[i]
            guard let helper = launch(kind) else { failAll(kind, "test window could not start"); runKind(i + 1); return }
            helperStarted(helper.pid)
            let close = { helper.terminate(); self.helperGone(helper.pid) }
            find(helper, try: 0) { window in
                guard let window else {
                    failAll(kind, "test window not found"); close(); runKind(i + 1); return
                }
                runAddress(helper, window, 0) { close(); runKind(i + 1) }
            }
        }

        func find(_ helper: Helper, try n: Int, _ then: @escaping (WindowPort?) -> Void) {
            if let w = findWindow(helper.pid) { then(w); return }
            guard n + 1 < Self.findTries else { then(nil); return }
            schedule(Self.findInterval) { find(helper, try: n + 1, then) }
        }

        func runAddress(_ helper: Helper, _ window: WindowPort, _ j: Int, _ finished: @escaping () -> Void) {
            guard j < addresses.count else { finished(); return }
            let text = addresses[j], kind = helper.kind
            let next = { runAddress(helper, window, j + 1, finished) }
            guard let address = ZoneAddress.parse(text) else {
                results.append(QCResult(kind: kind, address: text, target: blank, actual: nil, passed: false, note: "bad address"))
                next(); return
            }
            let size = window.frame.map { (width: $0.width, height: $0.height) } ?? QCHost.size
            var minSize = (width: 0.0, height: 0.0)
            if kind == .minSize {
                guard let m = helper.minSize() else {
                    results.append(QCResult(kind: kind, address: text, target: blank, actual: nil, passed: false,
                                            note: "minimum size not reported"))
                    next(); return
                }
                minSize = m
            }
            let hitsBefore = helper.hits()
            let target: Rect, expected: Rect
            switch place(address, window) {
            case .placed(let t): target = t; expected = QCCheck.expected(kind, target: t, size: size, minSize: minSize)
            case .movedOnly(let f): target = f; expected = f
            case let other:
                results.append(QCResult(kind: kind, address: text, target: blank, actual: window.frame, passed: false,
                                        note: "not placed: \(other)"))
                next(); return
            }
            schedule(QCCheck.settle) {
                var r = QCCheck.judge(kind, address: text, target: target, expected: expected, actual: window.frame)
                if QCCheck.emulated.contains(kind), helper.hits() == hitsBefore {  // the imitation never ran: no verdict
                    r.passed = false; r.note = QCCheck.notExercised
                }
                results.append(r)
                next()
            }
        }

        runKind(0)
    }
}
