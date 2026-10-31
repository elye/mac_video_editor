import CoreImage
import CoreText
import Foundation

final class LyricRenderer {
    private var cache: [String: CIImage] = [:]

    func image(for lyric: TimedLyric, size: CGSize) -> CIImage? {
        let key = "\(size.width):\(size.height):\(lyric.fontScale):\(lyric.position):\(lyric.cue.text)"
        if let image = cache[key] { return image }
        let width = size.width * 0.88
        let padding = min(size.width, size.height) * 0.02
        let available = CGSize(width: width - 2 * padding, height: size.height * 0.3)
        var alignment = CTTextAlignment.center
        let paragraph = withUnsafePointer(to: &alignment) { pointer in
            var setting = CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: pointer)
            return CTParagraphStyleCreate(&setting, 1)
        }
        var fontSize = min(size.width, size.height) * lyric.fontScale
        var framesetter: CTFramesetter?
        var measured = CGSize.zero
        for _ in 0..<20 {
            let text = NSAttributedString(string: lyric.cue.text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("HelveticaNeue-Medium" as CFString, fontSize, nil),
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1),
                NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paragraph
            ])
            let candidate = CTFramesetterCreateWithAttributedString(text)
            measured = CTFramesetterSuggestFrameSizeWithConstraints(candidate, CFRange(), nil, CGSize(width: available.width, height: .greatestFiniteMagnitude), nil)
            framesetter = candidate
            if measured.height <= available.height { break }
            fontSize *= 0.85
        }
        guard let framesetter else { return nil }
        let height = ceil(measured.height + padding * 2 + 2)
        guard let context = CGContext(data: nil, width: Int(ceil(width)), height: Int(height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: 0, alpha: 0.72))
        context.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: width, height: height), cornerWidth: padding / 2, cornerHeight: padding / 2, transform: nil))
        context.fillPath()
        let path = CGPath(rect: CGRect(x: padding, y: padding, width: available.width, height: height - padding * 2), transform: nil)
        CTFrameDraw(CTFramesetterCreateFrame(framesetter, CFRange(), path, nil), context)
        guard let bitmap = context.makeImage() else { return nil }
        let image = CIImage(cgImage: bitmap).transformed(by: CGAffineTransform(translationX: (size.width - width) / 2,
                                                                           y: lyric.position == .center ? (size.height - height) / 2 : size.height * 0.08))
        if cache.count >= 16 { cache.removeAll() }
        cache[key] = image
        return image
    }
}