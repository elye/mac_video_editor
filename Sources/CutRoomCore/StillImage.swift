import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

public enum StillImage {
    public static let defaultDuration: Double = 5

    public static func isGIF(_ url: URL) -> Bool {
        UTType(filenameExtension: url.pathExtension)?.conforms(to: .gif) == true
    }

    public static func isSupported(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image) else { return false }
        return (CGImageSourceCopyTypeIdentifiers() as? [String] ?? []).contains(type.identifier)
    }

    public static func importMedia(from url: URL) throws -> MediaItem {
        _ = try thumbnail(at: url)
        return MediaItem(name: url.deletingPathExtension().lastPathComponent, path: url.path,
                         duration: defaultDuration, kind: .image)
    }

    public static func load(from url: URL, maximumDimension: Int? = nil) throws -> CGImage {
        if let maximumDimension { return try thumbnail(at: url, maxPixelSize: maximumDimension) }
        return try image(at: url)
    }

    /// First-frame pixels with EXIF orientation applied, shared by camera editing and rendering.
    public static func image(at url: URL) throws -> CGImage {
        let source = try source(at: url)
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let height = properties[kCGImagePropertyPixelHeight] as? NSNumber else {
            throw ProjectError.invalid("Cannot read picture dimensions: \(url.lastPathComponent).")
        }
        return try orientedImage(source, maxPixelSize: max(width.intValue, height.intValue), name: url.lastPathComponent)
    }

    public static func thumbnail(at url: URL, maxPixelSize: Int = 480) throws -> CGImage {
        guard maxPixelSize > 0 else { throw ProjectError.invalid("Picture thumbnail size must be positive.") }
        return try orientedImage(source(at: url), maxPixelSize: maxPixelSize, name: url.lastPathComponent)
    }

    private static func source(at url: URL) throws -> CGImageSource {
        guard url.isFileURL, let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0 else {
            throw ProjectError.invalid("Cannot decode picture: \(url.lastPathComponent). Reimport a supported still image.")
        }
        return source
    }

    private static func orientedImage(_ source: CGImageSource, maxPixelSize: Int, name: String) throws -> CGImage {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw ProjectError.invalid("Cannot decode picture: \(name). Reimport a supported still image.")
        }
        return image
    }
}
