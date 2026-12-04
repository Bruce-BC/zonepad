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
    /// §30.11 R3: the current travel keeps its plate on at the end (until `reveal`).
    private var holding = false
    /// §30.11 R3: a plate left on over its window's spot, waiting for `reveal`.
    private var held = false

    public init(durationMs: Int, plate: PlatePort) {
        settling = Double(max(durationMs, 0)) / 1000
        self.plate = plate
    }

    public func animate(window: WindowPort, from: Rect, to: Rect, completion: @escaping () -> Void) {
        animate(window: window, from: from, to: to, holding: false, completion: completion)
    }

    /// §30.11 R3 · R4: `holding` = the plate thickens as it arrives (`cover`) and stays on after the end, until
    /// `reveal` fades it (a group landing together sets its windows behind the plates first).
    public func animate(window: WindowPort, from: Rect, to: Rect, holding: Bool, completion: @escaping () -> Void) {
        finishNow()
        guard settling > 0 else { completion(); return }
        token += 1
        let current = token
        self.completion = completion
        self.holding = holding
        plate.travel(from: from, to: to, settling: settling, cover: holding) { [weak self] in self?.finished(token: current) }
        // safety net: the real frame is set even if Core Animation never reports the end
        DispatchQueue.main.asyncAfter(deadline: .now() + settling + 0.5) { [weak self] in
            self?.finished(token: current)
        }
    }

    public func finishNow() {
        if held { held = false; plate.hidePlate(fade: 0) }
        guard let c = completion else { return }
        completion = nil
        token += 1
        plate.hidePlate(fade: 0)
        c()
    }

    public func reveal(fade: TimeInterval) {
        guard held else { return }
        held = false
        plate.hidePlate(fade: fade)
    }

    private func finished(token t: Int) {
        guard t == token, let c = completion else { return }
        completion = nil
        if holding { held = true; c(); return }  // the group's last arrival sets the windows, then `reveal`
        c()
        plate.hidePlate(fade: 0.1)  // the real window is now in place: the plate fades instead of popping
    }
}
