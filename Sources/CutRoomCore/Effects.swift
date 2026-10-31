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

final class FrameInstruction: NSObject, AVVideoCompositionInstructionProtocol {
    let timeRange: CMTimeRange
    let enablePostProcessing = true
    let containsTweening = true
    var requiredSourceTrackIDs: [NSValue]? { [NSNumber(value: trackID)] }
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    let trackID: CMPersistentTrackID
    let transform: CGAffineTransform
    let clip: Clip
    let titleImage: CIImage?

    init(timeRange: CMTimeRange, trackID: CMPersistentTrackID, transform: CGAffineTransform, clip: Clip, titleImage: CIImage?) {
        self.timeRange = timeRange
        self.trackID = trackID
        self.transform = transform
        self.clip = clip
        self.titleImage = titleImage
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
                      let source = request.sourceFrame(byTrackID: instruction.trackID),
                      let output = request.renderContext.newPixelBuffer() else {
                    request.finish(with: ProjectError.invalid("Unable to render a source frame."))
                    return
                }
                let bounds = CGRect(origin: .zero, size: request.renderContext.size)
                var image = CIImage(cvPixelBuffer: source).transformed(by: instruction.transform)
                image = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
                let scale = min(bounds.width / image.extent.width, bounds.height / image.extent.height) * instruction.clip.zoom
                image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                image = image.transformed(by: CGAffineTransform(translationX: (bounds.width - image.extent.width) / 2,
                                                               y: (bounds.height - image.extent.height) / 2))
                for effect in effects { image = effect.apply(to: image, clip: instruction.clip) }
                let background = CIImage(color: .black).cropped(to: bounds)
                image = image.composited(over: background).cropped(to: bounds)
                if let title = instruction.titleImage { image = title.composited(over: image) }
                let elapsed = CMTimeSubtract(request.compositionTime, instruction.timeRange.start).seconds
                let remaining = instruction.timeRange.duration.seconds - elapsed
                let incoming = min(instruction.clip.fadeIn, instruction.timeRange.duration.seconds / 2)
                let outgoing = min(instruction.clip.fadeOut, instruction.timeRange.duration.seconds / 2)
                let fadeIn = incoming > 0 ? min(1, elapsed / incoming) : 1
                let fadeOut = outgoing > 0 ? min(1, remaining / outgoing) : 1
                let opacity = max(0, min(fadeIn, fadeOut))
                if opacity < 1 {
                    image = image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: opacity)])
                        .composited(over: background)
                }
                context.render(image, to: output, bounds: bounds, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
                request.finish(withComposedVideoFrame: output)
            }
        }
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