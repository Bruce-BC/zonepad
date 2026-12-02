/// Error codes of spec §21 (ZE…) that the code already emits — in the placement trace for now. The §21 task builds
/// the registry and the error log around these; until then each code is one named constant here.
public enum ErrorCode {
    /// §16.22 ZP-59: the target monitor's full-screen app did not leave within 3 s, or whether the monitor shows a
    /// full-screen app could not be told (판정 애매) — the window was not moved.
    public static let targetFullScreen = "ZE307"
}
