import AVFoundation

public enum ExportFormat: String, CaseIterable, Sendable {
    case mp4 = "MP4 / H.264 (Compatible)"
    case hevc = "MP4 / HEVC"
    case mov = "MOV / H.264"
    case proRes = "MOV / ProRes 422 LT"

    public var fileExtension: String { self == .mp4 || self == .hevc ? "mp4" : "mov" }
    public var fileType: AVFileType { fileExtension == "mp4" ? .mp4 : .mov }
    public var codec: AVVideoCodecType {
        switch self {
        case .mp4, .mov: return .h264
        case .hevc: return .hevc
        case .proRes: return .proRes422LT
        }
    }
}

public enum ExportAspect: String, CaseIterable, Sendable {
    case project = "Project Canvas", landscape = "Landscape 16:9", portrait = "Vertical 9:16", square = "Square 1:1", feed = "Portrait 4:5"
}

public enum ExportPreset: String, CaseIterable, Sendable {
    case whatsapp = "WhatsApp / Compact"
    case small = "Small / 360p"
    case standard = "Standard / 480p"
    case hd = "HD / 720p"
    case fullHD = "Full HD / 1080p"
    case qhd = "QHD / 1440p"
    case ultraHD = "4K / 2160p"
    case instagram = "Instagram / Reels & Stories"
    case instagramFeed = "Instagram / Portrait Feed"
    case square = "Instagram & Facebook / Square"
    case facebook = "Facebook / Landscape"
    case youtube = "YouTube / Full HD"
    case shorts = "YouTube / Shorts"
    case youtube4K = "YouTube / 4K"
    case editing = "Editing Master / ProRes"

    public var settings: ExportSettings {
        var result = ExportSettings()
        switch self {
        case .whatsapp: result.resolution = 480; result.videoMbps = 1; result.audioKbps = 96
        case .small: result.resolution = 360; result.videoMbps = 0.6; result.audioKbps = 96
        case .standard: result.resolution = 480; result.videoMbps = 2
        case .hd: result.resolution = 720; result.videoMbps = 4
        case .fullHD: break
        case .qhd: result.resolution = 1440; result.videoMbps = 16
        case .ultraHD: result.resolution = 2160; result.videoMbps = 35
        case .instagram: result.aspect = .portrait
        case .instagramFeed: result.aspect = .feed
        case .square: result.aspect = .square
        case .facebook: result.aspect = .landscape; result.resolution = 720; result.videoMbps = 4
        case .youtube: result.aspect = .landscape
        case .shorts: result.aspect = .portrait
        case .youtube4K: result.aspect = .landscape; result.resolution = 2160; result.videoMbps = 35
        case .editing: result.format = .proRes; result.audioKbps = 256
        }
        return result
    }
}

public struct ExportSettings: Equatable, Sendable {
    public var format: ExportFormat = .mp4
    public var aspect: ExportAspect = .project
    public var resolution = 1080
    public var frameRate = 30
    public var videoMbps: Double = 8
    public var audioKbps = 128
    public var fillFrame = false

    public init() {}

    public func size(for canvas: CanvasFormat) -> CGSize {
        let aspect = self.aspect == .project ? (canvas == .landscape ? ExportAspect.landscape : canvas == .portrait ? .portrait : .square) : self.aspect
        let edge = Double(resolution)
        func even(_ value: Double) -> Double { max(2, (value / 2).rounded() * 2) }
        switch aspect {
        case .landscape: return CGSize(width: even(edge * 16 / 9), height: edge)
        case .portrait: return CGSize(width: edge, height: even(edge * 16 / 9))
        case .feed: return CGSize(width: edge, height: even(edge * 5 / 4))
        case .square, .project: return CGSize(width: edge, height: edge)
        }
    }

    public func estimatedBytes(duration: Double, canvas: CanvasFormat) -> Double {
        let size = size(for: canvas)
        let pixelRatio = Double(size.width * size.height) / (1920 * 1080)
        let rate = format == .proRes ? 102 * pixelRatio * Double(frameRate) / 30 : videoMbps
        return duration * (rate * 1_000_000 + Double(audioKbps) * 1000) / 8 * 1.03
    }

    public func validate() throws {
        guard [360, 480, 720, 1080, 1440, 2160].contains(resolution), [24, 25, 30, 60].contains(frameRate),
              videoMbps.isFinite, (0.25...100).contains(videoMbps), [64, 96, 128, 192, 256, 320].contains(audioKbps) else {
            throw ProjectError.invalid("Invalid export resolution, frame rate or bitrate.")
        }
    }
}