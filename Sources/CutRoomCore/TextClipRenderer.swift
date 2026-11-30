import CoreImage
import CoreText
import Foundation

/// Used on the compositor's serial queue. Cache glyphs, never individual animation frames.
final class TextClipRenderer {
    private let cache = NSCache<NSString, CIImage>()

    init() {
        cache.countLimit = 64
        cache.totalCostLimit = 48 * 1024 * 1024
    }

    func image(for clip: TextClip, at time: Double, canvas: CGSize) throws -> CIImage? {
        guard time >= clip.start, time < clip.end, !clip.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let key = "\(canvas.width):\(canvas.height):\(clip.size):\(clip.color.rawValue):\(clip.text)" as NSString
        let glyphs: CIImage
        if let cached = cache.object(forKey: key) {
            glyphs = cached
        } else {
            glyphs = try rasterize(clip, canvas: canvas)
            cache.setObject(glyphs, forKey: key, cost: Int(glyphs.extent.width * glyphs.extent.height) * 4)
        }
        // Keep a one-frame title legible, and compress longer ramps to fit short titles.
        let ramp = min(0.35, clip.duration / 2)
        let progress = clip.duration <= 1.0 / 30 ? 1 : min(1, (time - clip.start) / ramp)
        let remaining = 1 - progress
        let scale = clip.animation == .pop ? 1 - 0.45 * remaining * remaining + 0.16 * sin(.pi * progress) : 1
        let dy = clip.animation == .slideUp ? -canvas.height * 0.15 * remaining * remaining : 0
        let transform = CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                                          tx: clip.x * canvas.width - scale * glyphs.extent.midX,
                                          ty: (1 - clip.y) * canvas.height + dy - scale * glyphs.extent.midY)
        let image = glyphs.transformed(by: transform)
        guard clip.animation == .fade, clip.duration > 1.0 / 30 else { return image }
        let opacity = min(progress, (clip.end - time) / ramp)
        return image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: opacity)])
    }

    private func rasterize(_ clip: TextClip, canvas: CGSize) throws -> CIImage {
        let color: CGColor
        switch clip.color {
        case .white: color = CGColor(gray: 1, alpha: 1)
        case .yellow: color = CGColor(red: 1, green: 1, blue: 0, alpha: 1)
        case .black: color = CGColor(gray: 0, alpha: 1)
        }
        var alignment = CTTextAlignment.center
        let paragraph = withUnsafePointer(to: &alignment) { pointer in
            var setting = CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: pointer)
            return CTParagraphStyleCreate(&setting, 1)
        }
        let string = NSAttributedString(string: clip.text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("HelveticaNeue-Bold" as CFString, canvas.height * clip.size, nil),
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paragraph,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
        ])
        let framesetter = CTFramesetterCreateWithAttributedString(string)
        let maxWidth = max(1, canvas.width * 0.94)
        let measured = CTFramesetterSuggestFrameSizeWithConstraints(framesetter, CFRange(), nil,
                                                                    CGSize(width: maxWidth, height: .greatestFiniteMagnitude), nil)
        let width = Int(ceil(min(maxWidth, measured.width))) + 4
        let height = Int(ceil(min(canvas.height, measured.height))) + 4
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw ProjectError.invalid("Cannot create the text clip bitmap.")
        }
        let path = CGPath(rect: CGRect(x: 1, y: 1, width: width - 2, height: height - 2), transform: nil)
        CTFrameDraw(CTFramesetterCreateFrame(framesetter, CFRange(), path, nil), context)
        guard let bitmap = context.makeImage() else { throw ProjectError.invalid("Cannot render text clip.") }
        return CIImage(cgImage: bitmap)
    }
}
