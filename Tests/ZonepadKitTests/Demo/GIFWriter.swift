import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// spec §28.2–28.3: GIFs through ImageIO only (`CGImageDestination`) — no ffmpeg, no new dependency. Looping; a
/// picture that stays the same over several frames is stored once with a longer delay (still a multiple of
/// 1 / fps); over `limitBytes` the colours, then the frame rate, go down.
enum GIFWriter {
    static let limitBytes = 2_000_000

    struct Attempt: Equatable {
        let fps: Int
        /// Levels per colour channel before ImageIO picks its 256-colour table; nil = untouched.
        let levels: Int?
    }

    /// Tried in order until the file fits (§28.2: lower the colour count, then the fps).
    static let attempts = [Attempt(fps: 12, levels: nil), Attempt(fps: 12, levels: 32), Attempt(fps: 12, levels: 16),
                           Attempt(fps: 8, levels: 16)]

    struct Result {
        let bytes: Int
        let fps: Int
        let frameCount: Int
        let attempts: Int
        let fits: Bool
    }

    enum Failure: Error { case noFrames, cannotCreate(URL), cannotFinish(URL) }

    /// `frames` are pictures at `fps`; a lower attempt fps keeps the picture on screen at each of its frame times.
    @discardableResult
    static func write(_ frames: [CGImage], fps: Int, to url: URL, limitBytes: Int = limitBytes) throws -> Result {
        guard !frames.isEmpty else { throw Failure.noFrames }
        var last: Result?
        for (n, attempt) in attempts.enumerated() {
            let ratio = Double(fps) / Double(attempt.fps)  // the picture on screen at each new frame's time
            let count = max(1, Int((Double(frames.count) / ratio).rounded()))
            let kept = (0..<count).map { frames[min(frames.count - 1, Int(Double($0) * ratio))] }
            let pictures = attempt.levels.map { levels in kept.map { posterize($0, levels: levels) } } ?? kept
            let held = merge(pictures)
            try encode(held, fps: attempt.fps, to: url)
            let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? Int.max
            let result = Result(bytes: bytes, fps: attempt.fps, frameCount: held.count, attempts: n + 1,
                                fits: bytes <= limitBytes)
            if result.fits { return result }
            last = result
        }
        return last!
    }

    /// Runs of identical pictures as (picture, how many frames it stays).
    static func merge(_ frames: [CGImage]) -> [(CGImage, Int)] {
        var out: [(CGImage, Int)] = []
        var lastBytes: Data?
        for f in frames {
            let bytes = pixels(f)
            if let lastBytes, bytes == lastBytes { out[out.count - 1].1 += 1; continue }
            out.append((f, 1))
            lastBytes = bytes
        }
        return out
    }

    static func encode(_ held: [(CGImage, Int)], fps: Int, to url: URL) throws {
        try? FileManager.default.removeItem(at: url)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, held.count, nil) else {
            throw Failure.cannotCreate(url)
        }
        let loop = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary
        CGImageDestinationSetProperties(dest, loop)
        for (image, count) in held {
            let delay = Double(count) / Double(fps)
            let props = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay,
                                                         kCGImagePropertyGIFUnclampedDelayTime: delay]] as CFDictionary
            CGImageDestinationAddImage(dest, image, props)
        }
        guard CGImageDestinationFinalize(dest) else { throw Failure.cannotFinish(url) }
    }

    static func writePNG(_ image: CGImage, to url: URL) throws {
        try? FileManager.default.removeItem(at: url)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw Failure.cannotCreate(url)
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw Failure.cannotFinish(url) }
    }

    /// RGBA bytes of `image` drawn into a plain sRGB bitmap (for comparing and posterizing).
    static func pixels(_ image: CGImage) -> Data {
        let w = image.width, h = image.height
        var data = Data(count: w * h * 4)
        data.withUnsafeMutableBytes { raw in
            let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            ctx?.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return data
    }

    /// Each channel rounded to `levels` steps — fewer colours, longer runs for the GIF's LZW.
    static func posterize(_ image: CGImage, levels: Int) -> CGImage {
        let w = image.width, h = image.height
        var data = pixels(image)
        let q = 255.0 / Double(max(levels - 1, 1))
        data.withUnsafeMutableBytes { raw in
            let p = raw.bindMemory(to: UInt8.self)
            for i in 0..<p.count where i % 4 != 3 { p[i] = UInt8((Double(p[i]) / q).rounded() * q) }
        }
        let provider = CGDataProvider(data: data as CFData)!
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }
}

/// What a GIF on disk says about itself (the committed-file checks).
struct GIFInfo {
    let width: Int
    let height: Int
    let frameCount: Int
    let loopCount: Int?
    let delays: [Double]
    let bytes: Int

    init?(url: URL) {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(src) > 0,
              let bytes = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int else { return nil }
        let file = CGImageSourceCopyProperties(src, nil) as? [CFString: Any]
        let gif = file?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        loopCount = gif?[kCGImagePropertyGIFLoopCount] as? Int
        frameCount = CGImageSourceGetCount(src)
        let first = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        width = first?[kCGImagePropertyPixelWidth] as? Int ?? 0
        height = first?[kCGImagePropertyPixelHeight] as? Int ?? 0
        delays = (0..<frameCount).map { i in
            let p = CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [CFString: Any]
            let g = p?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            return (g?[kCGImagePropertyGIFUnclampedDelayTime] as? Double) ?? (g?[kCGImagePropertyGIFDelayTime] as? Double) ?? 0
        }
        self.bytes = bytes
    }
}
