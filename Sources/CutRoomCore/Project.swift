import Foundation

public enum MediaKind: String, Codable, Sendable {
    case video, audio
}

public struct MediaItem: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var path: String
    public var duration: Double
    public var kind: MediaKind

    public init(id: UUID = UUID(), name: String, path: String, duration: Double, kind: MediaKind) {
        self.id = id
        self.name = name
        self.path = path
        self.duration = duration
        self.kind = kind
    }
}

public enum Look: String, Codable, CaseIterable, Sendable {
    case original = "Original"
    case monochrome = "Monochrome"
    case warm = "Warm"
    case cool = "Cool"
    case cinematic = "Cinematic"
}

public enum CanvasFormat: String, Codable, CaseIterable, Sendable {
    case landscape = "16:9"
    case portrait = "9:16"
    case square = "1:1"

    public var width: Int { self == .portrait ? 1080 : (self == .square ? 1080 : 1920) }
    public var height: Int { self == .landscape ? 1080 : (self == .square ? 1080 : 1920) }
}

public struct Clip: Identifiable, Codable, Equatable, Sendable {
    public var id = UUID()
    public var mediaID: UUID
    public var sourceIn: Double = 0
    public var sourceOut: Double
    public var speed: Double = 1
    public var volume: Double = 1
    public var look: Look = .original
    public var exposure: Double = 0
    public var saturation: Double = 1
    public var zoom: Double = 1
    public var title: String = ""
    public var titleAtBottom: Bool = true
    public var fadeIn: Double = 0
    public var fadeOut: Double = 0

    public init(mediaID: UUID, sourceOut: Double) {
        self.mediaID = mediaID
        self.sourceOut = sourceOut
    }

    public var duration: Double { (sourceOut - sourceIn) / speed }
}

public struct AudioClip: Identifiable, Codable, Equatable, Sendable {
    public var id = UUID()
    public var mediaID: UUID
    public var start: Double = 0
    public var sourceIn: Double = 0
    public var sourceOut: Double
    public var volume: Double = 0.7
    public var fadeIn: Double = 0
    public var fadeOut: Double = 0

    public init(mediaID: UUID, sourceOut: Double) {
        self.mediaID = mediaID
        self.sourceOut = sourceOut
    }

    public var duration: Double { sourceOut - sourceIn }
}

public enum ProjectError: LocalizedError {
    case invalid(String)
    public var errorDescription: String? {
        switch self { case .invalid(let message): return message }
    }
}

public struct Project: Codable, Equatable, Sendable {
    public var version = 1
    public var name = "Untitled film"
    public var format: CanvasFormat = .landscape
    public var media: [MediaItem] = []
    public var clips: [Clip] = []
    public var audio: [AudioClip] = []

    public init() {}
    public var duration: Double { clips.reduce(0) { $0 + $1.duration } }

    public func start(of id: UUID) -> Double {
        var position = 0.0
        for clip in clips {
            if clip.id == id { return position }
            position += clip.duration
        }
        return position
    }

    public func clip(at time: Double) -> Clip? {
        var position = 0.0
        for clip in clips {
            if time >= position && time < position + clip.duration { return clip }
            position += clip.duration
        }
        return nil
    }

    public mutating func split(at time: Double) throws {
        guard time.isFinite, let index = clips.firstIndex(where: {
            let offset = time - start(of: $0.id)
            return offset > 0.05 && offset < $0.duration - 0.05
        }) else { throw ProjectError.invalid("Place the playhead inside a clip to split it.") }
        let original = clips[index]
        let sourceSplit = original.sourceIn + (time - start(of: original.id)) * original.speed
        var right = original
        right.id = UUID()
        right.sourceIn = sourceSplit
        right.fadeIn = 0
        clips[index].sourceOut = sourceSplit
        clips[index].fadeOut = 0
        clips.insert(right, at: index + 1)
    }

    public func validate() throws {
        guard version == 1 else { throw ProjectError.invalid("This project version is not supported.") }
        guard Set(media.map(\.id)).count == media.count,
              Set(clips.map(\.id)).count == clips.count,
              Set(audio.map(\.id)).count == audio.count else {
            throw ProjectError.invalid("The project contains duplicate identifiers.")
        }
        for item in media {
            guard item.duration.isFinite, item.duration > 0, !item.path.isEmpty else {
                throw ProjectError.invalid("Invalid media: \(item.name).")
            }
        }
        for clip in clips {
            guard let item = media.first(where: { $0.id == clip.mediaID }), item.kind == .video,
                  [clip.sourceIn, clip.sourceOut, clip.speed, clip.volume, clip.exposure,
                   clip.saturation, clip.zoom, clip.fadeIn, clip.fadeOut].allSatisfy(\.isFinite),
                  clip.sourceIn >= 0, clip.sourceOut <= item.duration + 0.01,
                  clip.sourceOut > clip.sourceIn, (0.25...4).contains(clip.speed),
                  (0...2).contains(clip.volume), (-2...2).contains(clip.exposure),
                  (0...2).contains(clip.saturation), (1...3).contains(clip.zoom),
                  clip.fadeIn >= 0, clip.fadeOut >= 0 else {
                throw ProjectError.invalid("A video clip has invalid media or trim/effect values.")
            }
        }
        for clip in audio {
            guard media.contains(where: { $0.id == clip.mediaID }),
                  let item = media.first(where: { $0.id == clip.mediaID }),
                  [clip.start, clip.sourceIn, clip.sourceOut, clip.volume, clip.fadeIn, clip.fadeOut].allSatisfy(\.isFinite),
                  clip.start >= 0, clip.sourceIn >= 0, clip.sourceOut > clip.sourceIn,
                  clip.sourceOut <= item.duration + 0.01, (0...2).contains(clip.volume),
                  clip.fadeIn >= 0, clip.fadeOut >= 0 else {
                throw ProjectError.invalid("An audio clip has invalid media or trim values.")
            }
        }
    }
}