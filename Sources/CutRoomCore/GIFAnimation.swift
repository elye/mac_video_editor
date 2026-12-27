import Foundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers

public enum GIFEdgeAnimation: String, Codable, CaseIterable, Sendable {
    case none = "None", fade = "Fade", flyLeft = "Fly Left", flyRight = "Fly Right"
    case flyUp = "Fly Up", flyDown = "Fly Down", pop = "Pop"
}

public enum GIFEmphasisAnimation: String, Codable, CaseIterable, Sendable {
    case none = "None", pulse = "Pulse", spin = "Spin", bounce = "Bounce"
}

public struct GIFAnimation: Codable, Equatable, Sendable {
    public var entrance: GIFEdgeAnimation = .fade
    public var entranceDuration: Double = 0.5
    public var emphasis: GIFEmphasisAnimation = .none
    public var emphasisStart: Double = 1
    public var emphasisDuration: Double = 1
    public var exit: GIFEdgeAnimation = .fade
    public var exitDuration: Double = 0.5

    public init() {}

    public static var noEffects: GIFAnimation {
        var animation = GIFAnimation()
        animation.entrance = .none
        animation.exit = .none
        return animation
    }

    public static func importMedia(from url: URL) throws -> MediaItem {
        _ = try AnimatedGIF(url: url)
        return MediaItem(name: url.deletingPathExtension().lastPathComponent, path: url.path,
                         duration: StillImage.defaultDuration, kind: .image)
    }

    public func validate() throws {
        guard [entranceDuration, emphasisStart, emphasisDuration, exitDuration].allSatisfy(\.isFinite),
              (0...60).contains(entranceDuration), (0...60).contains(exitDuration),
              emphasisStart >= 0, (0.02...60).contains(emphasisDuration) else {
            throw ProjectError.invalid("Animation durations must be between 0 and 60 seconds, emphasis duration at least 0.02 seconds, and emphasis start nonnegative.")
        }
    }

    public func pose(at time: Double, duration: Double) -> GIFAnimationPose {
        guard time >= 0, time < duration else { return GIFAnimationPose(opacity: 0) }
        var pose = GIFAnimationPose()
        let requestedIn = entrance == .none ? 0 : entranceDuration
        let requestedOut = exit == .none ? 0 : exitDuration
        let fit = min(1, duration / max(duration, requestedIn + requestedOut))
        let incoming = requestedIn * fit, outgoing = requestedOut * fit
        func edge(_ effect: GIFEdgeAnimation, amount: Double) {
            switch effect {
            case .none: break
            case .fade: pose.opacity *= 1 - amount
            case .pop: pose.scale *= max(0.001, 1 - amount); pose.opacity *= 1 - amount
            case .flyLeft: pose.x -= amount
            case .flyRight: pose.x += amount
            case .flyUp: pose.y -= amount
            case .flyDown: pose.y += amount
            }
        }
        func ease(_ progress: Double) -> Double { progress * progress * (3 - 2 * progress) }
        if incoming > 0, time < incoming {
            edge(entrance, amount: 1 - ease(time / incoming))
        }
        if outgoing > 0, time > duration - outgoing {
            edge(exit, amount: ease((time - duration + outgoing) / outgoing))
        }
        let start = max(incoming, emphasisStart)
        let length = min(emphasisDuration, duration - outgoing - start)
        if length > 0, time >= start, time < start + length {
            let progress = (time - start) / length
            switch emphasis {
            case .none: break
            case .pulse: pose.scale *= 1 + 0.25 * sin(progress * .pi)
            case .spin: pose.rotation = 360 * ease(progress)
            case .bounce: pose.y -= 0.12 * abs(sin(progress * .pi * 2))
            }
        }
        return pose
    }
}

public struct GIFAnimationPose: Equatable, Sendable {
    public var opacity: Double = 1
    public var scale: Double = 1
    public var rotation: Double = 0
    public var x: Double = 0
    public var y: Double = 0
}

/// Immutable decoded frames shared by composition instructions, never decoded during rendering.
public struct AnimatedGIF: Sendable {
    let frames: [CIImage]
    let ends: [Double]
    let duration: Double

    public init(url: URL) throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetType(source) as String? == UTType.gif.identifier,
              CGImageSourceGetCount(source) > 0 else {
            throw ProjectError.invalid("Cannot decode GIF: \(url.lastPathComponent).")
        }
        var frames: [CIImage] = [], ends: [Double] = []
        var elapsed = 0.0, bytes: Int64 = 0
        for index in 0..<CGImageSourceGetCount(source) {
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] ?? [:]
            let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.int64Value ?? 0
            let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.int64Value ?? 0
            guard width > 0, height > 0, width <= 16384, height <= 16384,
                  bytes + width * height * 4 <= 256 * 1024 * 1024, index < 2000 else {
                throw ProjectError.invalid("This GIF is too large to animate. Use fewer frames or a smaller image (maximum 256 MB decoded and 2,000 frames).")
            }
            guard let image = CGImageSourceCreateImageAtIndex(source, index, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else {
                throw ProjectError.invalid("Cannot decode frame \(index + 1) of \(url.lastPathComponent).")
            }
            bytes += Int64(image.bytesPerRow) * Int64(image.height)
            guard bytes <= 256 * 1024 * 1024 else {
                throw ProjectError.invalid("This GIF exceeds the 256 MB decoded limit. Use a smaller GIF.")
            }
            let gif = properties[kCGImagePropertyGIFDictionary] as? [CFString: Any] ?? [:]
            let delay = (gif[kCGImagePropertyGIFUnclampedDelayTime] as? NSNumber)?.doubleValue
                ?? (gif[kCGImagePropertyGIFDelayTime] as? NSNumber)?.doubleValue ?? 0.1
            elapsed += delay.isFinite && delay >= 0.02 ? delay : 0.1
            guard elapsed.isFinite else {
                throw ProjectError.invalid("This GIF contains invalid frame timing.")
            }
            frames.append(CIImage(cgImage: image))
            ends.append(elapsed)
        }
        self.frames = frames
        self.ends = ends
        duration = elapsed
    }

    public func frame(at time: Double) -> CIImage {
        let remainder = max(0, time).truncatingRemainder(dividingBy: duration)
        let local = duration - remainder < 1e-9 ? 0 : remainder
        var low = 0, high = ends.count - 1
        while low < high {
            let middle = (low + high) / 2
            if local < ends[middle] - 1e-9 { high = middle } else { low = middle + 1 }
        }
        return frames[low]
    }
}
