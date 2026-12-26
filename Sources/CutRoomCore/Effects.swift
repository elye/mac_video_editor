import AppKit
import AVFoundation
import CoreImage

public protocol VideoEffect {
    func apply(to image: CIImage, clip: Clip) -> CIImage
}

public struct ColorEffect: VideoEffect {
    public init() {}

    public func apply(to image: CIImage, clip: Clip) -> CIImage {
        var result = image.applyingFilter("CIExposureAdjust", parameters: ["inputEV": clip.exposure])
            .applyingFilter("CIColorControls", parameters: ["inputSaturation": clip.saturation])
        switch clip.look {
        case .original: break
        case .monochrome: result = result.applyingFilter("CIPhotoEffectMono")
        case .warm: result = result.applyingFilter("CITemperatureAndTint", parameters: ["inputNeutral": CIVector(x: 6500, y: 0), "inputTargetNeutral": CIVector(x: 5200, y: 0)])
        case .cool: result = result.applyingFilter("CITemperatureAndTint", parameters: ["inputNeutral": CIVector(x: 6500, y: 0), "inputTargetNeutral": CIVector(x: 8000, y: 0)])
        case .cinematic: result = result.applyingFilter("CIPhotoEffectProcess")
        }
        return result
    }
}

struct FrameSource: Sendable {
    let trackID: CMPersistentTrackID
    let transform: CGAffineTransform
    let clip: Clip
    let timeRange: CMTimeRange
    let titleImage: CIImage?
    var stillImage: CIImage? = nil
    var animatedGIF: AnimatedGIF? = nil
}

enum TransitionRenderer {
    static func render(_ style: TransitionStyle, from outgoing: CIImage, to incoming: CIImage, progress: Double, bounds: CGRect) -> CIImage {
        if progress <= 0 { return outgoing }
        if progress >= 1 { return incoming }
        func dissolve(_ first: CIImage, _ second: CIImage, _ fraction: Double) -> CIImage {
            first.applyingFilter("CIDissolveTransition", parameters: ["inputTargetImage": second, "inputTime": fraction]).cropped(to: bounds)
        }
        switch style {
        case .dissolve: return dissolve(outgoing, incoming, progress)
        case .dipBlack, .dipWhite:
            let midpoint = CIImage(color: style == .dipBlack ? .black : .white).cropped(to: bounds)
            return progress < 0.5 ? dissolve(outgoing, midpoint, progress * 2) : dissolve(midpoint, incoming, (progress - 0.5) * 2)
        case .wipeLeft, .wipeRight, .wipeUp, .wipeDown:
            var reveal = bounds
            if style == .wipeLeft || style == .wipeRight {
                reveal.size.width *= progress
                if style == .wipeRight { reveal.origin.x = bounds.maxX - reveal.width }
            } else {
                reveal.size.height *= progress
                if style == .wipeDown { reveal.origin.y = bounds.maxY - reveal.height }
            }
            return incoming.cropped(to: reveal).composited(over: outgoing).cropped(to: bounds)
        case .slideLeft, .slideRight, .slideUp, .slideDown, .pushLeft, .pushRight, .pushUp, .pushDown:
            let horizontal = [.slideLeft, .slideRight, .pushLeft, .pushRight].contains(style)
            let negative = [.slideLeft, .slideUp, .pushLeft, .pushUp].contains(style)
            let distance = (horizontal ? bounds.width : bounds.height) * (negative ? -1 : 1)
            let moving = incoming.transformed(by: CGAffineTransform(translationX: horizontal ? distance * (1 - progress) : 0,
                                                                     y: horizontal ? 0 : distance * (1 - progress)))
            let pushing = [.pushLeft, .pushRight, .pushUp, .pushDown].contains(style)
            let behind = pushing ? outgoing.transformed(by: CGAffineTransform(translationX: horizontal ? -distance * progress : 0,
                                                                              y: horizontal ? 0 : -distance * progress)) : outgoing
            return moving.composited(over: behind).cropped(to: bounds)
        case .irisOpen, .irisClose:
            let radius = hypot(bounds.width, bounds.height) / 2 * (style == .irisOpen ? progress : 1 - progress)
            let mask = CIFilter(name: "CIRadialGradient", parameters: [
                "inputCenter": CIVector(x: bounds.midX, y: bounds.midY), "inputRadius0": max(0, radius - 1), "inputRadius1": radius + 1,
                "inputColor0": CIColor.white, "inputColor1": CIColor.black
            ])!.outputImage!.cropped(to: bounds)
            let foreground = style == .irisOpen ? incoming : outgoing
            let background = style == .irisOpen ? outgoing : incoming
            return foreground.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: background, kCIInputMaskImageKey: mask]).cropped(to: bounds)
        case .blurDissolve, .pixelDissolve:
            let strength = sin(progress * .pi) * min(bounds.width, bounds.height) * 0.06
            func processed(_ image: CIImage) -> CIImage {
                if style == .blurDissolve { return image.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: strength]).cropped(to: bounds) }
                return image.applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: max(1, strength)]).cropped(to: bounds)
            }
            return dissolve(processed(outgoing), processed(incoming), progress)
        }
    }
}

struct OverlayFrame: Sendable {
    let source: FrameSource
    let overlay: OverlayClip
}

final class OverlayPosePreview: @unchecked Sendable {
    private let lock = NSLock()
    private var active: (id: UUID, pose: ArtPose)?

    func set(_ pose: ArtPose?, for id: UUID) {
        lock.lock()
        active = pose.map { (id, $0) }
        lock.unlock()
    }

    func pose(for id: UUID) -> ArtPose? {
        lock.lock()
        defer { lock.unlock() }
        return active?.id == id ? active?.pose : nil
    }
}

final class FrameInstruction: NSObject, AVVideoCompositionInstructionProtocol {
    let timeRange: CMTimeRange
    let enablePostProcessing = true
    let containsTweening = true
    var requiredSourceTrackIDs: [NSValue]? { (sources + overlays.map(\.source)).map { NSNumber(value: $0.trackID) } }
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    let sources: [FrameSource]
    let transition: ClipTransition?
    let transitionRange: CMTimeRange
    let overlays: [OverlayFrame]
    let overlayPosePreview: OverlayPosePreview?
    var textClips: [TextClip] = []
    var lyrics: [TimedLyric] = []
    var fillCanvas = false

    init(timeRange: CMTimeRange, sources: [FrameSource], transition: ClipTransition? = nil, transitionRange: CMTimeRange? = nil,
         overlays: [OverlayFrame] = [], overlayPosePreview: OverlayPosePreview? = nil) {
        self.timeRange = timeRange
        self.sources = sources
        self.transition = transition
        self.transitionRange = transitionRange ?? timeRange
        self.overlays = overlays
        self.overlayPosePreview = overlayPosePreview
    }
}

public final class FrameCompositor: NSObject, AVVideoCompositing {
    public var sourcePixelBufferAttributes: [String: any Sendable]? {
        [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    }
    public var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] {
        [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    }
    private let queue = DispatchQueue(label: "CutRoom.frames")
    private let context = CIContext()
    private let lock = NSLock()
    private var generation = 0
    private let effects: [any VideoEffect] = [ColorEffect()]
    private let textRenderer = TextLayerRenderer()

    public func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    public func cancelAllPendingVideoCompositionRequests() {
        lock.lock()
        generation += 1
        lock.unlock()
    }

    public func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        lock.lock()
        let current = generation
        lock.unlock()
        queue.async { [self] in
            lock.lock()
            let cancelled = current != generation
            lock.unlock()
            if cancelled { request.finishCancelledRequest(); return }
            autoreleasepool {
                guard let instruction = request.videoCompositionInstruction as? FrameInstruction,
                      let output = request.renderContext.newPixelBuffer() else {
                    request.finish(with: ProjectError.invalid("Unable to render a source frame."))
                    return
                }
                let bounds = CGRect(origin: .zero, size: request.renderContext.size)
                var images: [CIImage] = []
                for source in instruction.sources {
                    guard let pixels = source.stillImage ?? request.sourceFrame(byTrackID: source.trackID).map({ CIImage(cvPixelBuffer: $0) }) else {
                        request.finish(with: ProjectError.invalid("A transition source frame is unavailable."))
                        return
                    }
                    images.append(prepare(pixels, source: source, at: request.compositionTime, bounds: bounds, fill: instruction.fillCanvas))
                }
                guard var image = images.first else { request.finish(with: ProjectError.invalid("Missing render source.")); return }
                if let boundary = instruction.transition, images.count == 2 {
                    let progress = CMTimeSubtract(request.compositionTime, instruction.transitionRange.start).seconds / instruction.transitionRange.duration.seconds
                    image = TransitionRenderer.render(boundary.style, from: images[0], to: images[1], progress: progress, bounds: bounds)
                }
                for layer in instruction.overlays {
                    let elapsed = request.compositionTime.seconds - layer.source.timeRange.start.seconds
                    let gifPixels = layer.source.animatedGIF?.frame(at: layer.source.clip.sourceIn + elapsed * layer.source.clip.speed)
                    guard let pixels = gifPixels ?? layer.source.stillImage ?? request.sourceFrame(byTrackID: layer.source.trackID).map({ CIImage(cvPixelBuffer: $0) }) else {
                        request.finish(with: ProjectError.invalid("An overlay source frame is unavailable."))
                        return
                    }
                    let overlay = layer.overlay
                    let previewPose = instruction.overlayPosePreview?.pose(for: overlay.id)
                    let placement = previewPose ?? overlay.artPose(at: elapsed / overlay.duration)
                    let target = CGRect(x: placement.x * bounds.width, y: (1 - placement.y - placement.height) * bounds.height,
                                        width: placement.width * bounds.width, height: placement.height * bounds.height)
                    let local = CGRect(origin: .zero, size: target.size)
                    var foreground = prepare(pixels, source: layer.source, at: request.compositionTime, bounds: local,
                                             transparent: true, fill: overlay.fill, skipFades: previewPose != nil)
                    let pose = previewPose != nil ? GIFAnimationPose() :
                        overlay.gifAnimation?.pose(at: elapsed, duration: layer.source.timeRange.duration.seconds) ?? GIFAnimationPose()
                    let rotation = CGAffineTransform(translationX: -local.midX, y: -local.midY)
                        .concatenating(CGAffineTransform(scaleX: pose.scale, y: pose.scale))
                        .concatenating(CGAffineTransform(rotationAngle: -(placement.rotation + pose.rotation) * .pi / 180))
                        .concatenating(CGAffineTransform(translationX: target.midX + pose.x * (bounds.width + target.width),
                                                          y: target.midY - pose.y * (bounds.height + target.height)))
                    foreground = foreground.transformed(by: rotation)
                        .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: overlay.opacity * pose.opacity)])
                    if overlay.split != .none {
                        var remaining = bounds
                        switch overlay.split {
                        case .left: remaining.origin.x = bounds.width / 2; remaining.size.width /= 2
                        case .right: remaining.size.width /= 2
                        case .top: remaining.size.height /= 2
                        case .bottom: remaining.origin.y = bounds.height / 2; remaining.size.height /= 2
                        case .none: break
                        }
                        let scale = min(remaining.width / bounds.width, remaining.height / bounds.height)
                        image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                            .transformed(by: CGAffineTransform(translationX: remaining.midX - bounds.width * scale / 2,
                                                              y: remaining.midY - bounds.height * scale / 2))
                            .composited(over: CIImage(color: .black).cropped(to: bounds))
                    }
                    switch overlay.blend {
                    case .normal: image = foreground.composited(over: image)
                    case .screen: image = foreground.applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: image])
                    case .multiply: image = foreground.applyingFilter("CIMultiplyBlendMode", parameters: [kCIInputBackgroundImageKey: image])
                    case .add: image = foreground.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: image])
                    }
                    image = image.cropped(to: bounds)
                }
                do {
                    if let text = try textRenderer.image(textClips: instruction.textClips, lyrics: instruction.lyrics,
                                                         at: request.compositionTime.seconds, canvas: bounds.size) {
                        image = text.composited(over: image)
                    }
                } catch {
                    request.finish(with: error)
                    return
                }
                context.render(image, to: output, bounds: bounds, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
                request.finish(withComposedVideoFrame: output)
            }
        }
    }

    private func prepare(_ pixels: CIImage, source: FrameSource, at time: CMTime, bounds: CGRect,
                         transparent: Bool = false, fill: Bool = false, skipFades: Bool = false) -> CIImage {
        var image = pixels.transformed(by: source.transform)
        image = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        if (source.clip.framingKeyframes ?? []).isEmpty {
            let scale = (fill ? max(bounds.width / image.extent.width, bounds.height / image.extent.height) : min(bounds.width / image.extent.width, bounds.height / image.extent.height)) * source.clip.zoom
            image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            image = image.transformed(by: CGAffineTransform(translationX: (bounds.width - image.extent.width) / 2, y: (bounds.height - image.extent.height) / 2))
        } else {
            let mapping = TimeMapping(sourceIn: source.clip.sourceIn, speed: source.clip.speed, start: source.timeRange.start.seconds,
                                      sourceOut: source.clip.sourceOut, reversed: source.clip.isReversed)
            let pose = source.clip.framingTransform(at: mapping.sourceTime(atProjectTime: time.seconds))
            image = FramingRenderer.apply(pose, to: image, bounds: bounds, fill: fill)
        }
        for effect in effects { image = effect.apply(to: image, clip: source.clip) }
        let background = CIImage(color: transparent ? .clear : .black).cropped(to: bounds)
        image = image.composited(over: background).cropped(to: bounds)
        if let title = source.titleImage { image = title.composited(over: image) }
        if skipFades { return image }
        let elapsed = CMTimeSubtract(time, source.timeRange.start).seconds
        let incoming = min(source.clip.fadeIn, source.timeRange.duration.seconds / 2)
        let outgoing = min(source.clip.fadeOut, source.timeRange.duration.seconds / 2)
        let fadeIn = incoming > 0 ? min(1, elapsed / incoming) : 1
        let fadeOut = outgoing > 0 ? min(1, (source.timeRange.duration.seconds - elapsed) / outgoing) : 1
        let opacity = max(0, min(fadeIn, fadeOut))
        if opacity < 1 {
            image = image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: opacity)]).composited(over: background)
        }
        return image
    }
}

@MainActor
func makeTitle(_ clip: Clip, size: CGSize) -> CIImage? {
    guard !clip.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
          let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
          let graphics = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = graphics
    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = .center
    paragraph.lineBreakMode = .byWordWrapping
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.9)
    shadow.shadowBlurRadius = 8
    shadow.shadowOffset = NSSize(width: 0, height: -2)
    let fontSize = size.width * 0.045
    let text = NSAttributedString(string: String(clip.title.prefix(160)), attributes: [
        .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
        .foregroundColor: NSColor.white, .paragraphStyle: paragraph, .shadow: shadow
    ])
    let width = size.width * 0.8
    let height = min(size.height * 0.5, text.boundingRect(with: NSSize(width: width, height: size.height), options: [.usesLineFragmentOrigin, .usesFontLeading]).height + 12)
    text.draw(with: CGRect(x: size.width * 0.1, y: clip.titleAtBottom ? size.height * 0.09 : (size.height - height) / 2,
                           width: width, height: height), options: [.usesLineFragmentOrigin, .usesFontLeading])
    NSGraphicsContext.restoreGraphicsState()
    guard let image = bitmap.cgImage else { return nil }
    return CIImage(cgImage: image)
}