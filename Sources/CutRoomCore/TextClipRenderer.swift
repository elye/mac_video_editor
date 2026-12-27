import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreText
import Foundation

/// Used on the compositor's serial queue. Cache glyphs, never individual animation frames.
final class TextClipRenderer {
    private struct Cell {
        var letter: Int
        var word: Int
        var bounds: CGRect
        var crop: CGRect
    }

    private final class Layout {
        let image: CIImage
        let rows: [[Cell]]

        init(image: CIImage, rows: [[Cell]]) {
            self.image = image; self.rows = rows
        }
    }

    private let cache = NSCache<NSString, Layout>()

    init() {
        cache.countLimit = 64
        cache.totalCostLimit = 48 * 1024 * 1024
    }

    func glyphs(for clip: TextClip, canvas: CGSize) throws -> CIImage {
        try layout(for: clip, canvas: canvas).image
    }

    private func layout(for clip: TextClip, canvas: CGSize) throws -> Layout {
        let key = "\(canvas.width):\(canvas.height):\(clip.size):\(clip.color.rawValue):\(clip.fontName):\(clip.alignment.rawValue):\(clip.lineSpacing):\(clip.outlineWidth):\(clip.outlineColor.rawValue):\(clip.shadowEnabled):\(clip.shadowColor.rawValue):\(clip.text):\(clip.richText?.base64EncodedString() ?? "")" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let layout = try rasterize(clip, canvas: canvas)
        cache.setObject(layout, forKey: key, cost: Int(layout.image.extent.width * layout.image.extent.height) * 4)
        return layout
    }

    func image(for clip: TextClip, at time: Double, canvas: CGSize, poseOverride: TextPose?) throws -> CIImage? {
        guard time >= clip.start, time < clip.end, !clip.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let layout = try layout(for: clip, canvas: canvas)
        let glyphs = layout.image
        let presentation = clip.presentation(at: time - clip.start, poseOverride: poseOverride)
        let pose = presentation.pose
        let reach = hypot(glyphs.extent.width, glyphs.extent.height) * pose.zoom
        let x = pose.x * canvas.width + presentation.animationOffsetX * (canvas.width + reach)
        let y = (1 - pose.y) * canvas.height - presentation.animationOffsetY * (canvas.height + reach)
        let transform = CGAffineTransform(translationX: x, y: y)
            .rotated(by: -pose.rotation * .pi / 180)
            .scaledBy(x: pose.zoom, y: pose.zoom)
            .translatedBy(x: -glyphs.extent.midX, y: -glyphs.extent.midY)
        let visible = presentation.visibleRect
        guard !visible.isEmpty else { return nil }
        let crop = visible.applying(CGAffineTransform(translationX: glyphs.extent.minX, y: glyphs.extent.minY)
            .scaledBy(x: glyphs.extent.width, y: glyphs.extent.height))
        var visibleGlyphs = glyphs.cropped(to: crop)
        if let fade = presentation.wipeFade {
            let bounds = glyphs.extent
            let mask = try wipeMask(fade, layout: layout)
            visibleGlyphs = visibleGlyphs.applyingFilter("CIBlendWithAlphaMask", parameters: [
                kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: bounds),
                kCIInputMaskImageKey: mask.cropped(to: bounds)
            ])
        }
        let contentFraming = clip.contentFramingClip.framingTransform(at: time - clip.start)
        if contentFraming != FramingTransform() {
            let bounds = glyphs.extent
            let padded = visibleGlyphs.composited(over: CIImage(color: .clear).cropped(to: bounds)).cropped(to: bounds)
            visibleGlyphs = FramingRenderer.apply(contentFraming, to: padded, bounds: bounds).cropped(to: bounds)
        }
        let image = visibleGlyphs.transformed(by: transform)
        guard presentation.opacity < 1 else { return image }
        return image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: presentation.opacity)])
    }

    private func wipeMask(_ fade: TextPresentation.WipeFade, layout: Layout) throws -> CIImage {
        func ramp(in bounds: CGRect, progress: Double) throws -> CIImage {
            let origin: CGPoint, travel: CGVector
            switch fade.edge {
            case .left: origin = CGPoint(x: bounds.minX, y: bounds.midY); travel = CGVector(dx: bounds.width, dy: 0)
            case .right: origin = CGPoint(x: bounds.maxX, y: bounds.midY); travel = CGVector(dx: -bounds.width, dy: 0)
            case .bottom: origin = CGPoint(x: bounds.midX, y: bounds.minY); travel = CGVector(dx: 0, dy: bounds.height)
            case .top: origin = CGPoint(x: bounds.midX, y: bounds.maxY); travel = CGVector(dx: 0, dy: -bounds.height)
            }
            func point(_ offset: Double) -> CGPoint {
                CGPoint(x: origin.x + offset * travel.dx, y: origin.y + offset * travel.dy)
            }
            let gradient = CIFilter.linearGradient()
            gradient.point0 = point(2 * progress - 1); gradient.color0 = .black
            gradient.point1 = point(2 * progress); gradient.color1 = .clear
            guard let mask = gradient.outputImage else { throw ProjectError.invalid("Cannot render text wipe gradient.") }
            return mask
        }
        if fade.grouping == .title { return try ramp(in: layout.image.extent, progress: fade.progress) }
        let id: KeyPath<Cell, Int> = fade.grouping == .letter ? \.letter : \.word
        var ranks = [Int: Int]()
        for row in fade.edge == .bottom ? Array(layout.rows.reversed()) : layout.rows {
            for cell in fade.edge == .right ? Array(row.reversed()) : row {
                if ranks[cell[keyPath: id]] == nil { ranks[cell[keyPath: id]] = ranks.count }
            }
        }
        let phase = fade.progress * Double(ranks.count)
        let active = Int(phase)
        var mask = CIImage(color: .clear).cropped(to: layout.image.extent)
        let solid = CIImage(color: .black)
        for row in layout.rows {
            var completed = CGRect.null, i = 0
            while i < row.count {
                let cell = row[i], group = cell[keyPath: id]
                var crop = cell.crop, bounds = cell.bounds
                i += 1
                while i < row.count && row[i][keyPath: id] == group {
                    crop = crop.union(row[i].crop); bounds = bounds.union(row[i].bounds); i += 1
                }
                if let rank = ranks[group], rank < active {
                    completed = completed.union(crop)
                } else {
                    if !completed.isNull { mask = solid.cropped(to: completed).composited(over: mask); completed = .null }
                    if ranks[group] == active {
                        mask = try ramp(in: bounds, progress: phase - Double(active)).cropped(to: crop).composited(over: mask)
                    }
                }
            }
            if !completed.isNull { mask = solid.cropped(to: completed).composited(over: mask) }
        }
        return mask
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

    public func contentImage(for clip: TextClip, canvas: CGSize) throws -> CIImage {
        try checkCanvas(canvas)
        return try titles.glyphs(for: clip, canvas: canvas)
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
    private func rasterize(_ clip: TextClip, canvas: CGSize) throws -> Layout {
        func color(_ value: TextColor) -> CGColor {
            switch value {
            case .white: return CGColor(gray: 1, alpha: 1)
            case .yellow: return CGColor(red: 1, green: 1, blue: 0, alpha: 1)
            case .black: return CGColor(gray: 0, alpha: 1)
            }
        }
        var alignment: CTTextAlignment
        switch clip.alignment {
        case .left: alignment = .left
        case .center: alignment = .center
        case .right: alignment = .right
        case .justified: alignment = .justified
        }
        var spacing = CGFloat(clip.lineSpacing * clip.size * canvas.height)
        let paragraph = withUnsafePointer(to: &alignment) { alignmentPointer in
            withUnsafePointer(to: &spacing) { spacingPointer in
                let settings = [
                    CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: alignmentPointer),
                    CTParagraphStyleSetting(spec: .lineSpacingAdjustment, valueSize: MemoryLayout<CGFloat>.size, value: spacingPointer)
                ]
                return CTParagraphStyleCreate(settings, settings.count)
            }
        }
        var attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName(clip.fontName as CFString, canvas.height * clip.size, nil),
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paragraph,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color(clip.color)
        ]
        if clip.outlineWidth > 0 {
            attributes[NSAttributedString.Key(kCTStrokeColorAttributeName as String)] = color(clip.outlineColor)
            attributes[NSAttributedString.Key(kCTStrokeWidthAttributeName as String)] = -100 * clip.outlineWidth
        }
        let string: NSAttributedString
        if let data = clip.richText {
            let source = try RichTextDocument.read(data)
            guard source.string == clip.text else { throw ProjectError.invalid("Rich text content does not match the title.") }
            let styled = NSMutableAttributedString(attributedString: source)
            let all = NSRange(location: 0, length: source.length)
            let firstFont = source.length > 0 ? source.attribute(.font, at: 0, effectiveRange: nil) as? NSFont : nil
            let scale = canvas.height * clip.size / max(1, firstFont?.pointSize ?? 12)
            source.enumerateAttributes(in: all) { run, range, _ in
                let font = (run[.font] as? NSFont) ?? NSFont.systemFont(ofSize: 12)
                let superscript = (run[.superscript] as? NSNumber)?.intValue ?? 0
                let fontSize = font.pointSize * scale
                styled.addAttribute(.font, value: font.withSize(fontSize * (superscript == 0 ? 1 : 0.7)), range: range)
                if superscript != 0 || run[.baselineOffset] != nil {
                    let baseline = (run[.baselineOffset] as? NSNumber)?.doubleValue ?? 0
                    let shift = superscript > 0 ? fontSize * 0.35 : (superscript < 0 ? -fontSize * 0.2 : 0)
                    styled.addAttribute(.baselineOffset, value: baseline * scale + shift, range: range)
                }
                if let paragraph = (run[.paragraphStyle] as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle {
                    paragraph.lineSpacing *= scale
                    paragraph.paragraphSpacing *= scale
                    paragraph.paragraphSpacingBefore *= scale
                    styled.addAttribute(.paragraphStyle, value: paragraph, range: range)
                }
                if clip.outlineWidth > 0 {
                    styled.addAttribute(NSAttributedString.Key(kCTStrokeColorAttributeName as String), value: color(clip.outlineColor), range: range)
                    styled.addAttribute(NSAttributedString.Key(kCTStrokeWidthAttributeName as String), value: -100 * clip.outlineWidth, range: range)
                }
            }
            string = styled
        } else {
            string = NSAttributedString(string: clip.text, attributes: attributes)
        }
        let framesetter = CTFramesetterCreateWithAttributedString(string)
        let maxWidth = max(1, canvas.width * 0.94)
        let measured = CTFramesetterSuggestFrameSizeWithConstraints(framesetter, CFRange(), nil,
                                                                    CGSize(width: maxWidth, height: .greatestFiniteMagnitude), nil)
        let fontSize = canvas.height * clip.size
        let padding = (clip.outlineWidth > 0 || clip.shadowEnabled)
            ? Int(ceil(fontSize * (clip.outlineWidth + (clip.shadowEnabled ? 0.4 : 0)))) : 0
        let width = Int(ceil(min(maxWidth, measured.width))) + 4 + padding * 2
        let height = Int(ceil(min(canvas.height, measured.height))) + 4 + padding * 2
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw ProjectError.invalid("Cannot create the text clip bitmap.")
        }
        let path = CGPath(rect: CGRect(x: padding + 1, y: padding + 1,
                                       width: width - padding * 2 - 2, height: height - padding * 2 - 2), transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(), path, nil)
        if clip.shadowEnabled {
            context.setShadow(offset: CGSize(width: fontSize * 0.08, height: -fontSize * 0.08),
                              blur: fontSize * 0.12, color: color(clip.shadowColor))
        }
        CTFrameDraw(frame, context)
        if clip.richText != nil { drawStrikethroughs(frame, in: context) }
        guard let bitmap = context.makeImage() else { throw ProjectError.invalid("Cannot render text clip.") }
        return Layout(image: CIImage(cgImage: bitmap), rows: cells(in: frame, text: clip.text, width: width, height: height))
    }

    private func drawStrikethroughs(_ frame: CTFrame, in context: CGContext) {
        let lines = CTFrameGetLines(frame) as! [CTLine]
        var origins = Array(repeating: CGPoint.zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(), &origins)
        let bounds = CTFrameGetPath(frame).boundingBox
        for (index, line) in lines.enumerated() {
            for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                let attributes = CTRunGetAttributes(run) as NSDictionary
                guard let style = attributes[NSAttributedString.Key.strikethroughStyle] as? NSNumber, style.intValue != 0 else { continue }
                let range = CTRunGetStringRange(run)
                let x = CTLineGetOffsetForStringIndex(line, range.location, nil)
                var ascent: CGFloat = 0, descent: CGFloat = 0
                let width = CGFloat(CTRunGetTypographicBounds(run, CFRange(), &ascent, &descent, nil))
                let baseline = (attributes[NSAttributedString.Key.baselineOffset] as? NSNumber)?.doubleValue ?? 0
                let color = (attributes[NSAttributedString.Key.foregroundColor] as? NSColor)?.cgColor ?? CGColor(gray: 1, alpha: 1)
                context.setStrokeColor(color)
                context.setLineWidth(max(1, ascent / 15))
                let y = bounds.minY + origins[index].y + baseline + ascent * 0.3
                context.move(to: CGPoint(x: bounds.minX + origins[index].x + x, y: y))
                context.addLine(to: CGPoint(x: bounds.minX + origins[index].x + x + width, y: y))
                context.strokePath()
            }
        }
    }

    private func cells(in frame: CTFrame, text: String, width: Int, height: Int) -> [[Cell]] {
        var units: [(letter: Int, word: Int)?] = [], word = 0, afterSpace = true
        for character in text {
            if afterSpace && !character.isWhitespace { word += 1 }
            afterSpace = character.isWhitespace
            let unit: (Int, Int)? = afterSpace ? nil : (units.count, word)
            units += Array(repeating: unit, count: character.utf16.count)
        }
        let lines = CTFrameGetLines(frame) as! [CTLine]
        guard !lines.isEmpty else { return [] }
        var origins = Array(repeating: CGPoint.zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(), &origins)
        let path = CTFrameGetPath(frame).boundingBox
        var rows: [[Cell]] = []
        var upper = CGFloat(height)
        for (index, line) in lines.enumerated() {
            let origin = origins[index]
            var ascent: CGFloat = 0, descent: CGFloat = 0
            _ = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
            let baseline = origin.y + path.minY
            let lower = index == lines.count - 1 ? 0 : (baseline - descent).rounded()
            var spans: [Int: CGRect] = [:]
            CTLineEnumerateCaretOffsets(line) { x, offset, _, _ in
                guard units.indices.contains(offset), let unit = units[offset] else { return }
                let point = CGRect(x: path.minX + origin.x + x, y: baseline - descent, width: 0, height: ascent + descent)
                spans[unit.letter] = (spans[unit.letter] ?? .null).union(point)
            }
            let ordered = spans.filter { $0.value.width > 0 }.sorted { $0.value.minX < $1.value.minX }
            var row: [Cell] = [], left: CGFloat = 0
            for (i, entry) in ordered.enumerated() {
                let right = i + 1 == ordered.count ? CGFloat(width) : ((entry.value.maxX + ordered[i + 1].value.minX) / 2).rounded()
                if let unit = units[entry.key] {
                    row.append(Cell(letter: unit.letter, word: unit.word, bounds: entry.value,
                                    crop: CGRect(x: left, y: lower, width: right - left, height: upper - lower)))
                }
                left = right
            }
            rows.append(row); upper = lower
        }
        return rows
    }
}
