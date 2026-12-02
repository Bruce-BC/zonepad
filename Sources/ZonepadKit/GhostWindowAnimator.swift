import Foundation
import ZonepadCore

/// `ghost` mode (§5.10): the shared plate (`PlatePort`, the same part as the zone preview of §5.4) springs
/// from the start frame — the preview plate where it is on screen, or the window — to the zone (critically
/// damped, settling ≈ `duration_ms`); the real window is set once at the end by the coordinator, then the
/// plate fades out. Main thread only.
public final class GhostWindowAnimator: Animator {
    private let settling: TimeInterval
    private let plate: PlatePort
    private var token = 0
    private var completion: (() -> Void)?

    public init(durationMs: Int, plate: PlatePort) {
        settling = Double(max(durationMs, 0)) / 1000
        self.plate = plate
    }

    public func animate(window: WindowPort, from: Rect, to: Rect, completion: @escaping () -> Void) {
        finishNow()
        guard settling > 0 else { completion(); return }
        token += 1
        let current = token
        self.completion = completion
        plate.travel(from: from, to: to, settling: settling) { [weak self] in self?.finished(token: current) }
        // safety net: the real frame is set even if Core Animation never reports the end
        DispatchQueue.main.asyncAfter(deadline: .now() + settling + 0.5) { [weak self] in
            self?.finished(token: current)
        }
    }

    public func finishNow() {
        guard let c = completion else { return }
        completion = nil
        token += 1
        plate.hidePlate(fade: 0)
        c()
    }

    private func finished(token t: Int) {
        guard t == token, let c = completion else { return }
        completion = nil
        c()
        plate.hidePlate(fade: 0.1)  // the real window is now in place: the plate fades instead of popping
    }
}
