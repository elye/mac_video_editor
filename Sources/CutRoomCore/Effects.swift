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
        }
    }
}

final class FrameInstruction: NSObject, AVVideoCompositionInstructionProtocol {
    let timeRange: CMTimeRange
    let enablePostProcessing = true
    let containsTweening = true
    var requiredSourceTrackIDs: [NSValue]? { sources.map { NSNumber(value: $0.trackID) } }
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    let sources: [FrameSource]
    let transition: ClipTransition?

    init(timeRange: CMTimeRange, sources: [FrameSource], transition: ClipTransition? = nil) {
        self.timeRange = timeRange
        self.sources = sources
        self.transition = transition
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
                    guard let buffer = request.sourceFrame(byTrackID: source.trackID) else {
                        request.finish(with: ProjectError.invalid("A transition source frame is unavailable."))
                        return
                    }
                    images.append(prepare(buffer, source: source, at: request.compositionTime, bounds: bounds))
                }
                guard var image = images.first else { request.finish(with: ProjectError.invalid("Missing render source.")); return }
                if let boundary = instruction.transition, images.count == 2 {
                    let progress = CMTimeSubtract(request.compositionTime, instruction.timeRange.start).seconds / instruction.timeRange.duration.seconds
                    image = TransitionRenderer.render(boundary.style, from: images[0], to: images[1], progress: progress, bounds: bounds)
                }
                context.render(image, to: output, bounds: bounds, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
                request.finish(withComposedVideoFrame: output)
            }
        }
    }

    private func prepare(_ buffer: CVPixelBuffer, source: FrameSource, at time: CMTime, bounds: CGRect) -> CIImage {
        var image = CIImage(cvPixelBuffer: buffer).transformed(by: source.transform)
        image = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        let scale = min(bounds.width / image.extent.width, bounds.height / image.extent.height) * source.clip.zoom
        image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        image = image.transformed(by: CGAffineTransform(translationX: (bounds.width - image.extent.width) / 2, y: (bounds.height - image.extent.height) / 2))
        for effect in effects { image = effect.apply(to: image, clip: source.clip) }
        let background = CIImage(color: .black).cropped(to: bounds)
        image = image.composited(over: background).cropped(to: bounds)
        if let title = source.titleImage { image = title.composited(over: image) }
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