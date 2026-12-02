import AppKit
import ApplicationServices
import ScreenCaptureKit
import ZonepadCore

/// What the window picker (§17 ZP-40) reads besides the window list (`AccessibilityPort.visibleWindows()`):
/// app icons, AX titles and — only when Screen Recording is already allowed — window previews. Main thread,
/// except the preview capture, which runs off main and calls back on any thread.
public protocol WindowPickerSourcePort: AnyObject {
    /// The app icon of `pid` (cached); nil when the process is gone.
    func icon(pid: Int32) -> CGImage?
    /// AX window titles by window id (same pid + frame within 1 px); a window AX cannot match is left out.
    func titles(for windows: [PickerWindow]) -> [Int: String]
    /// `CGPreflightScreenCaptureAccess()`: true only when the permission is already granted. Never asks.
    func canCapturePreviews() -> Bool
    /// Captures previews off the main thread; `completion` runs once (any thread) with the previews that arrived
    /// within `budget` seconds. Never called without `canCapturePreviews()`.
    func capturePreviews(_ windows: [PickerWindow], budget: TimeInterval, completion: @escaping ([Int: CGImage]) -> Void)
}

/// The system picker source: `NSRunningApplication` icons, AX titles, ScreenCaptureKit previews.
public final class SystemWindowPickerSource: WindowPickerSourcePort {
    /// Longest side of a preview in pixels (cards are at most a screen's size; previews only need to be legible).
    static let previewMaxPixels = 640.0
    private var icons: [Int32: CGImage] = [:]

    public init() {}

    public func icon(pid: Int32) -> CGImage? {
        if let cached = icons[pid] { return cached }
        guard let image = NSRunningApplication(processIdentifier: pid)?.icon else { return nil }
        var rect = CGRect(x: 0, y: 0, width: 128, height: 128)  // 64 pt at 2x
        let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        icons[pid] = cg
        return cg
    }

    public func titles(for windows: [PickerWindow]) -> [Int: String] {
        var out: [Int: String] = [:]
        for (pid, list) in Dictionary(grouping: windows, by: \.pid) {
            let app = AXUIElementCreateApplication(pid)
            let ax: [(frame: Rect, title: String)] = AXSupport.elements(app, kAXWindowsAttribute).compactMap { e in
                guard let f = AXWindow(e).frame else { return nil }
                return (f, (AXSupport.copy(e, kAXTitleAttribute) as? String) ?? "")
            }
            for w in list {
                if let match = ax.first(where: { Self.sameFrame($0.frame, w.frame) }) { out[w.id] = match.title }
            }
        }
        return out
    }

    static func sameFrame(_ a: Rect, _ b: Rect) -> Bool {
        abs(a.x - b.x) <= 1 && abs(a.y - b.y) <= 1 && abs(a.width - b.width) <= 1 && abs(a.height - b.height) <= 1
    }

    public func canCapturePreviews() -> Bool { CGPreflightScreenCaptureAccess() }

    public func capturePreviews(_ windows: [PickerWindow], budget: TimeInterval, completion: @escaping ([Int: CGImage]) -> Void) {
        guard canCapturePreviews() else { completion([:]); return }  // the request API is never called
        let wanted = Set(windows.map { CGWindowID($0.id) })
        let collector = PreviewCollector(completion)
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + budget) { collector.finish() }
        let maxPixels = Self.previewMaxPixels
        Task.detached(priority: .userInitiated) {
            guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) else {
                collector.finish(); return
            }
            let targets = content.windows.filter { wanted.contains($0.windowID) }
            await withTaskGroup(of: (Int, CGImage?).self) { group in
                for w in targets {
                    group.addTask {
                        let config = SCStreamConfiguration()
                        let longest = max(w.frame.width, w.frame.height, 1)
                        let scale = min(1, maxPixels / longest)
                        config.width = max(1, Int(w.frame.width * scale))
                        config.height = max(1, Int(w.frame.height * scale))
                        config.showsCursor = false
                        let filter = SCContentFilter(desktopIndependentWindow: w)
                        let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                        return (Int(w.windowID), image)
                    }
                }
                for await (id, image) in group {
                    if let image { collector.add(id, image) }
                    if collector.isFinished { group.cancelAll(); break }
                }
            }
            collector.finish()
        }
    }
}

/// Collects previews until the budget ends or every capture is done, then delivers once.
private final class PreviewCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var images: [Int: CGImage] = [:]
    private var completion: (([Int: CGImage]) -> Void)?
    init(_ completion: @escaping ([Int: CGImage]) -> Void) { self.completion = completion }

    var isFinished: Bool { lock.lock(); defer { lock.unlock() }; return completion == nil }

    func add(_ id: Int, _ image: CGImage) {
        lock.lock(); defer { lock.unlock() }
        guard completion != nil else { return }  // past the budget: dropped
        images[id] = image
    }

    func finish() {
        lock.lock()
        let deliver = completion
        completion = nil
        let result = images
        lock.unlock()
        deliver?(result)
    }
}
