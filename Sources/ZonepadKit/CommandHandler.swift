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

    public func handle(_ request: ZonepadRequest) -> ZonepadResponse {
        switch request {
        case .reload: return reload()
        case .doctor: return doctor()
        case .quit: quit(); return ZonepadResponse(ok: true, message: "quitting")
        case .list(.presets):
            return ZonepadResponse(ok: true, message: "presets", json: service.listJSON(.presets))
        default: break
        }
        guard service.accessibility.isTrusted() else { return Self.notTrusted }
        switch request {
        case .place(let text, let app):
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
            return service.focus(d)
                ? ZonepadResponse(ok: true, message: "focused \(d.rawValue)")
                : ZonepadResponse(ok: false, message: "no window to the \(d.rawValue)")
        case .focusMonitor(let n):
            return service.focusMonitor(.index(n), from: service.accessibility.focusedWindow())
                ? ZonepadResponse(ok: true, message: "focused monitor \(n)")
                : ZonepadResponse(ok: false, message: "no window on monitor \(n)")
        case .list(let kind):
            return ZonepadResponse(ok: true, message: kind.rawValue, json: service.listJSON(kind))
        case .reload, .doctor, .quit:
            return ZonepadResponse(ok: false, message: "unreachable")
        }
    }
}
