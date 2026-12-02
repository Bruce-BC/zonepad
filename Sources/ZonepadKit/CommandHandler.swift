import Foundation
import ZonepadCore

public final class CommandHandler {
    let service: PlacementService
    let reload: () -> ZonepadResponse
    let doctor: () -> ZonepadResponse
    let quit: () -> Void

    public init(service: PlacementService, reload: @escaping () -> ZonepadResponse,
                doctor: @escaping () -> ZonepadResponse, quit: @escaping () -> Void) {
        self.service = service; self.reload = reload; self.doctor = doctor; self.quit = quit
    }

    private static let notTrusted = ZonepadResponse(
        ok: false, message: "Accessibility permission is not granted; enable zonepad in System Settings > Privacy & Security > Accessibility")

    /// One switch; requests that touch windows check the Accessibility permission first.
    public func handle(_ request: ZonepadRequest) -> ZonepadResponse {
        switch request {
        case .reload: return reload()
        case .doctor: return doctor()
        case .quit: quit(); return ZonepadResponse(ok: true, message: "quitting")
        case .list(.presets): return list(.presets)  // configuration only: no permission needed
        case .list(.favorites): return list(.favorites)
        case .pin(let c): return pin(c)
        case .place(let text, let app):
            guard service.accessibility.isTrusted() else { return Self.notTrusted }
            guard let address = ZoneAddress.parse(text) else {
                return ZonepadResponse(ok: false, message: "invalid address: \(text)")
            }
            let window = app.map { service.accessibility.frontWindow(ofApp: $0) } ?? service.accessibility.focusedWindow()
            switch service.place(address, window: window) {
            case .placed: return ZonepadResponse(ok: true, message: "placed \(address.text)")
            case .movedOnly: return ZonepadResponse(ok: true, message: "window is not resizable; moved only")
            case .refusedFullScreen: return ZonepadResponse(ok: false, message: "window is full screen; not moved")
            case .noWindow:
                return ZonepadResponse(ok: false, message: app.map { "no window for app \($0)" } ?? "no focused window")
            case .failed(let m): return ZonepadResponse(ok: false, message: m)
            }
        case .focusDirection(let d):
            guard service.accessibility.isTrusted() else { return Self.notTrusted }
            return service.focus(d)
                ? ZonepadResponse(ok: true, message: "focused \(d.rawValue)")
                : ZonepadResponse(ok: false, message: "no window to the \(d.rawValue)")
        case .focusMonitor(let n):
            guard service.accessibility.isTrusted() else { return Self.notTrusted }
            return service.focusMonitor(.index(n), from: service.accessibility.focusedWindow())
                ? ZonepadResponse(ok: true, message: "focused monitor \(n)")
                : ZonepadResponse(ok: false, message: "no window on monitor \(n)")
        case .list(let kind):
            guard service.accessibility.isTrusted() else { return Self.notTrusted }
            return list(kind)
        }
    }

    private func pin(_ command: PinCommand) -> ZonepadResponse {
        let pins = service.pins
        switch command {
        case .on: pins.enabledOverride = true
        case .off: pins.enabledOverride = false
        case .clear: pins.clear()
        case .status: break
        }
        let enabled = pins.isEnabled(service.configuration)
        let source = pins.enabledOverride == nil ? "config" : "menu/cli"
        let message: String
        if command == .clear {
            message = "cleared"
        } else {
            message = "pinning: \(enabled ? "on" : "off") (\(source))\npinned: \(livePinCount())"
        }
        return ZonepadResponse(ok: true, message: message)
    }

    /// Records whose window is still in place; without the Accessibility permission the stored count.
    private func livePinCount() -> Int {
        guard service.accessibility.isTrusted() else { return service.pins.count }
        return service.pins.pinnedFrames(windows: service.accessibility.visibleWindows(),
                                         excludingPid: nil, excludingFrame: nil).count
    }

    private func list(_ kind: ListKind) -> ZonepadResponse {
        do {
            let json = try service.listJSON(kind)
            return ZonepadResponse(ok: true, message: service.listText(kind), json: json)
        } catch {
            return ZonepadResponse(ok: false, message: "cannot encode \(kind.rawValue): \(error)")
        }
    }
}
