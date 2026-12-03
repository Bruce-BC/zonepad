import AppKit
import XCTest
import ZonepadCore
@testable import ZonepadKit

/// spec §16.24 ZP-98: the 4-way zone screen drawn offscreen — labels `1 2 q w`. With `ZONEPAD_RENDER_OVERLAY=<dir>`
/// it writes PNGs for review (nothing lit · `1`+`w` lit · `q` locked); without it one frame is drawn as a smoke test.
final class QuarterOverlayRenderTests: XCTestCase {
    let display = DisplayInfo(id: "M", frame: Rect(x: 0, y: 0, width: 1440, height: 900),
                              visibleFrame: Rect(x: 0, y: 25, width: 1440, height: 875))

    func scene(lit: Set<Int>, locked: Set<Int> = []) -> OverlayScene {
        let grid = DefaultPresets.all[.three]!
        let frames = Dictionary(uniqueKeysWithValues: grid.zones.map {
            ($0, LayoutEngine.frame(for: grid.cells(of: $0)!, in: grid, usable: display.visibleFrame, gap: 8))
        })
        return .zones(display: display, grid: grid, frames: frames, lit: lit, pending: [], rejected: [], locked: locked)
    }

    func render(_ s: OverlayScene) throws -> NSBitmapImageRep {
        let v = OverlayHostView(frame: NSRect(x: 0, y: 0, width: 1440, height: 900))
        v.apply(scene: s, displayID: display.id, displayFrame: display.frame, style: OverlayStyle(configuration: .defaults),
                appearing: true, reduceMotion: true, settling: 0, scale: 1)
        CATransaction.flush()
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1440, pixelsHigh: 900, bitsPerSample: 8,
                                                 samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                                 bytesPerRow: 0, bitsPerPixel: 0))
        let ctx = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep)).cgContext
        ctx.setFillColor(NSColor(calibratedRed: 0.35, green: 0.45, blue: 0.6, alpha: 1).cgColor)  // a desktop behind
        ctx.fill(CGRect(x: 0, y: 0, width: 1440, height: 900))
        v.layer?.presentation()?.render(in: ctx) ?? v.layer?.render(in: ctx)
        return rep
    }

    func testDrawsTheQuarterZoneScreen() throws {
        let rep = try render(scene(lit: []))
        XCTAssertEqual(rep.pixelsWide, 1440)
        guard let out = ProcessInfo.processInfo.environment["ZONEPAD_RENDER_OVERLAY"] else { return }
        let folder = URL(fileURLWithPath: out, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, s) in [("quarters-idle", scene(lit: [])), ("quarters-1w-whole", scene(lit: [1, 2, 4, 5])),
                          ("quarters-qw-bottom", scene(lit: [4, 5])), ("quarters-q-locked", scene(lit: [2], locked: [4]))] {
            try XCTUnwrap(try render(s).representation(using: .png, properties: [:]))
                .write(to: folder.appendingPathComponent(name + ".png"))
        }
    }
}
