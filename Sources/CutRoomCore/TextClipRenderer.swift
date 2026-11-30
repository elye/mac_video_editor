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

    func glyphs(for clip: TextClip, canvas: CGSize) throws -> CIImage {
        let key = "\(canvas.width):\(canvas.height):\(clip.size):\(clip.color.rawValue):\(clip.text)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let image = try rasterize(clip, canvas: canvas)
        cache.setObject(image, forKey: key, cost: Int(image.extent.width * image.extent.height) * 4)
        return image
    }

    func image(for clip: TextClip, at time: Double, canvas: CGSize, poseOverride: TextPose?) throws -> CIImage? {
        guard time >= clip.start, time < clip.end, !clip.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let glyphs = try glyphs(for: clip, canvas: canvas)
        let presentation = clip.presentation(at: time - clip.start, poseOverride: poseOverride)
        let pose = presentation.pose
        let transform = CGAffineTransform(translationX: pose.x * canvas.width, y: (1 - pose.y) * canvas.height)
            .rotated(by: -pose.rotation * .pi / 180)
            .scaledBy(x: pose.zoom, y: pose.zoom)
            .translatedBy(x: -glyphs.extent.midX, y: -glyphs.extent.midY)
        let visible = presentation.visibleRect
        guard !visible.isEmpty else { return nil }
        let crop = visible.applying(CGAffineTransform(translationX: glyphs.extent.minX, y: glyphs.extent.minY)
            .scaledBy(x: glyphs.extent.width, y: glyphs.extent.height))
        let image = glyphs.cropped(to: crop).transformed(by: transform)
        guard presentation.opacity < 1 else { return image }
        return image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: presentation.opacity)])
    }

}

/// Reuse an instance on one queue to share glyph caches across frames. Input times are project seconds.
public final class TextLayerRenderer {
    private let titles = TextClipRenderer()
    private let lyricRenderer = LyricRenderer()

    public init() {}

    /// Dimensions of the untransformed glyph bitmap, in canvas pixels.
    public func bounds(for clip: TextClip, canvas: CGSize) throws -> CGSize {
        try checkCanvas(canvas)
        return try titles.glyphs(for: clip, canvas: canvas).extent.size
    }

    public func image(for project: Project, at time: Double, canvas: CGSize) throws -> CIImage? {
        try image(textClips: project.textClips, lyrics: project.timedLyrics, at: time, canvas: canvas)
    }

    public func image(textClips: [TextClip], lyrics: [TimedLyric], at time: Double, canvas: CGSize,
                      poseOverride: (id: UUID, pose: TextPose)? = nil) throws -> CIImage? {
        try checkCanvas(canvas)
        var layer: CIImage?
        func composite(_ image: CIImage) { layer = layer.map { image.composited(over: $0) } ?? image }
        for clip in textClips {
            if let text = try titles.image(for: clip, at: time, canvas: canvas,
                                           poseOverride: poseOverride?.id == clip.id ? poseOverride?.pose : nil) {
                composite(text)
            }
        }
        if let lyric = lyrics.last(where: { time >= $0.start && time < $0.end }) {
            guard let image = lyricRenderer.image(for: lyric, size: canvas) else {
                throw ProjectError.invalid("Cannot render lyric text.")
            }
            composite(image)
        }
        let bounds = CGRect(origin: .zero, size: canvas)
        return layer?.composited(over: CIImage(color: .clear).cropped(to: bounds)).cropped(to: bounds)
    }

    private func checkCanvas(_ canvas: CGSize) throws {
        guard canvas.width.isFinite, canvas.height.isFinite, canvas.width > 0, canvas.height > 0,
              max(canvas.width, canvas.height) <= 16_384 else { throw ProjectError.invalid("Invalid text canvas size.") }
    }
}

extension TextClipRenderer {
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
