import Foundation
import ZonepadCore

/// Spec §21.3 ZP-72 멈춤 감지: from the event tap thread, once a second, main is sent a ping. A ping unanswered for
/// more than `threshold` seconds is logged as ZE902 at once, from the tap thread (never waiting for main); when main
/// answers again, one more ZE902 line gives how long it stopped. One hang = those two lines, however long it lasts.
public final class HangWatchdog: @unchecked Sendable {
    public let interval: TimeInterval
    public let threshold: TimeInterval
    private let ping: (@escaping () -> Void) -> Void
    private let now: () -> TimeInterval
    private let log: AppLog?
    private let lock = NSLock()
    /// When the ping main has not answered yet was sent; nil = none outstanding.
    private var sentAt: TimeInterval?
    private var reportedHang = false
    private var timer: Timer?

    /// `ping` runs a block on main (the app: `DispatchQueue.main.async`); `now` is a monotonic clock in seconds.
    public init(ping: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) },
                interval: TimeInterval = 1, threshold: TimeInterval = 2,
                now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }, log: AppLog?) {
        self.ping = ping; self.interval = interval; self.threshold = threshold; self.now = now; self.log = log
    }

    /// Starts the 1 s timer on the event tap thread's run loop.
    public func start(on tap: EventTapController) {
        tap.perform { [weak self] in
            guard let self else { return }
            let t = Timer(timeInterval: self.interval, repeats: true) { [weak self] _ in self?.tick() }
            RunLoop.current.add(t, forMode: .common)
            self.lock.lock(); self.timer = t; self.lock.unlock()
        }
    }

    public func stop() {
        lock.lock(); let t = timer; timer = nil; lock.unlock()
        t?.invalidate()
    }

    /// One check (tap thread; tests call it directly).
    public func tick() {
        let t = now()
        lock.lock()
        guard let sent = sentAt else {
            sentAt = t
            lock.unlock()
            ping { [weak self] in self?.answered() }
            return
        }
        let waited = t - sent
        let report = waited > threshold && !reportedHang
        if report { reportedHang = true }
        lock.unlock()
        if report { log?.error(.ze902, [("main", "unresponsive"), ("waited_ms", String(Int(waited * 1000)))]) }
    }

    /// Main answered the outstanding ping.
    private func answered() {
        let t = now()
        lock.lock()
        let sent = sentAt, wasHung = reportedHang
        sentAt = nil
        reportedHang = false
        lock.unlock()
        guard let sent, wasHung else { return }
        log?.error(.ze902, [("main", "recovered"), ("duration_ms", String(Int((t - sent) * 1000)))])
    }
}
