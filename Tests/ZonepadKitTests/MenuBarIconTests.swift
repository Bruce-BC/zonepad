import AppKit
import XCTest
import ZonepadCore
@testable import ZonepadKit

/// spec §23.5 ZP-84: the menu bar icon per window mode — errors first, then normal / magnet / locked / mixed.
final class MenuBarIconTests: XCTestCase {
    let ok = AppStatus(trusted: true, secureInput: false, configError: nil)

    func testIconErrorBeatsMode() {
        let noPermission = MenuBarIcon.for(status: AppStatus(trusted: false, secureInput: false, configError: nil), modes: [.locked])
        XCTAssertEqual(noPermission.symbol, "exclamationmark.triangle")
        XCTAssertNil(noPermission.badge)
        let config = MenuBarIcon.for(status: AppStatus(trusted: true, secureInput: false, configError: ConfigError(line: 3, message: "x")),
                                     modes: [.magnet])
        XCTAssertEqual(config.symbol, "exclamationmark.circle")
        XCTAssertNil(config.badge)
        XCTAssertEqual(MenuBarIcon.for(status: ok, modes: [.magnet]).badge, .magnet, "back to the mode once the error is gone")
    }

    func testIconPerMode() {
        XCTAssertEqual(MenuBarIcon.for(status: ok, modes: [.normal, .normal]), MenuBarIcon(
            symbols: [MenuBarIcon.baseSymbol], badge: nil, description: "zonepad — Normal mode"))
        XCTAssertEqual(MenuBarIcon.for(status: ok, modes: [.magnet]).badge, .magnet)
        XCTAssertEqual(MenuBarIcon.for(status: ok, modes: [.locked, .locked]).badge, .lock)
        XCTAssertEqual(MenuBarIcon.for(status: nil, modes: []).badge, nil, "before the first status: normal")
        for m in WindowMode.allCases { XCTAssertEqual(MenuBarIcon.for(status: ok, modes: [m]).symbol, MenuBarIcon.baseSymbol) }
    }

    func testIconMixedWhenMonitorsDiffer() {
        let icon = MenuBarIcon.for(status: ok, modes: [.magnet, .normal])
        XCTAssertEqual(icon.badge, .mixed)
        XCTAssertEqual(MenuBarIcon.modeLine([.magnet, .normal]), "Mode: Mixed (1: Magnet · 2: Normal)")
        XCTAssertEqual(MenuBarIcon.modeLine([.locked, .locked]), "Mode: Locked")
        XCTAssertEqual(MenuBarIcon.modeLine([]), "Mode: Normal")
    }

    func testSecureInputIconDiffersFromLocked() {
        let secure = MenuBarIcon.for(status: AppStatus(trusted: true, secureInput: true, configError: nil), modes: [.locked])
        let locked = MenuBarIcon.for(status: ok, modes: [.locked])
        XCTAssertFalse(secure.symbols.contains("lock"))
        XCTAssertFalse(secure.symbols.contains("exclamationmark.lock"), "§23.5: not a lock shape")
        XCTAssertNotEqual(secure.symbols, locked.symbols)
        XCTAssertNil(secure.badge)
        XCTAssertNotNil(secure.image(), "a fallback symbol exists on this macOS")
    }

    func testIconDescriptionNamesMode() {
        XCTAssertEqual(MenuBarIcon.for(status: ok, modes: [.magnet]).description, "zonepad — Magnet mode")
        XCTAssertEqual(MenuBarIcon.for(status: ok, modes: [.locked]).description, "zonepad — Locked mode")
        XCTAssertEqual(MenuBarIcon.for(status: ok, modes: [.normal]).description, "zonepad — Normal mode")
        XCTAssertTrue(MenuBarIcon.for(status: ok, modes: [.locked, .magnet]).description.contains("Mixed"))
    }

    /// Renders each mode icon at 18 pt on a light and a dark menu bar; the four must differ from each other. With
    /// `ZONEPAD_ICON_DIR` set the PNGs are written there to look at.
    func testRenderedIconsDiffer() throws {
        var bitmaps: [String: Data] = [:]
        let out = ProcessInfo.processInfo.environment["ZONEPAD_ICON_DIR"].map { URL(fileURLWithPath: $0) }
        for (name, modes) in [("normal", [WindowMode.normal]), ("magnet", [.magnet]), ("locked", [.locked]), ("mixed", [.magnet, .normal])] {
            let icon = MenuBarIcon.for(status: ok, modes: modes)
            let image = try XCTUnwrap(icon.image(), name)
            XCTAssertTrue(image.isTemplate, name)
            XCTAssertEqual(image.size.height, 18, accuracy: 4, name)
            for dark in [false, true] {
                let png = try XCTUnwrap(Self.render(image, dark: dark), name)
                if !dark { bitmaps[name] = png }
                if let out {
                    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
                    try png.write(to: out.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
                }
            }
        }
        XCTAssertEqual(Set(bitmaps.values).count, 4, "every mode looks different")
    }

    /// The template drawn as the menu bar would: black on light, white on dark, at 4× for a look.
    static func render(_ image: NSImage, dark: Bool, scale: CGFloat = 4) -> Data? {
        let side = 22 * scale
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(side), pixelsHigh: Int(side), bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        (dark ? NSColor(white: 0.16, alpha: 1) : NSColor(white: 0.93, alpha: 1)).setFill()
        NSRect(x: 0, y: 0, width: side, height: side).fill()
        let s = image.size
        let rect = NSRect(x: (side - s.width * scale) / 2, y: (side - s.height * scale) / 2, width: s.width * scale, height: s.height * scale)
        // tint the template: draw it into a mask layer, then fill through it
        let tinted = NSImage(size: s, flipped: false) { r in
            image.draw(in: r)
            (dark ? NSColor.white : NSColor.black).set()
            r.fill(using: .sourceAtop)
            return true
        }
        tinted.draw(in: rect)
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }
}
