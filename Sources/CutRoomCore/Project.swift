import Foundation

public enum MediaKind: String, Codable, Sendable {
    case video, audio, image, richText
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
    public var isReversed = false
    public var volume: Double = 1
    public var volumePoints: [VolumePoint]?
    public var look: Look = .original
    public var exposure: Double = 0
    public var saturation: Double = 1
    public var zoom: Double = 1
    public var framingKeyframes: [FramingKeyframe]?
    public var title: String = ""
    public var titleAtBottom: Bool = true
    public var fadeIn: Double = 0
    public var fadeOut: Double = 0

    public init(mediaID: UUID, sourceOut: Double) {
        self.mediaID = mediaID
        self.sourceOut = sourceOut
    }

    private enum CodingKeys: String, CodingKey {
        case id, mediaID, sourceIn, sourceOut, speed, isReversed, volume, volumePoints
        case look, exposure, saturation, zoom, framingKeyframes, title, titleAtBottom, fadeIn, fadeOut
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        mediaID = try values.decode(UUID.self, forKey: .mediaID)
        sourceIn = try values.decodeIfPresent(Double.self, forKey: .sourceIn) ?? 0
        sourceOut = try values.decode(Double.self, forKey: .sourceOut)
        speed = try values.decodeIfPresent(Double.self, forKey: .speed) ?? 1
        isReversed = try values.decodeIfPresent(Bool.self, forKey: .isReversed) ?? false
        volume = try values.decodeIfPresent(Double.self, forKey: .volume) ?? 1
        volumePoints = try values.decodeIfPresent([VolumePoint].self, forKey: .volumePoints)
        look = try values.decodeIfPresent(Look.self, forKey: .look) ?? .original
        exposure = try values.decodeIfPresent(Double.self, forKey: .exposure) ?? 0
        saturation = try values.decodeIfPresent(Double.self, forKey: .saturation) ?? 1
        zoom = try values.decodeIfPresent(Double.self, forKey: .zoom) ?? 1
        framingKeyframes = try values.decodeIfPresent([FramingKeyframe].self, forKey: .framingKeyframes)
        title = try values.decodeIfPresent(String.self, forKey: .title) ?? ""
        titleAtBottom = try values.decodeIfPresent(Bool.self, forKey: .titleAtBottom) ?? true
        fadeIn = try values.decodeIfPresent(Double.self, forKey: .fadeIn) ?? 0
        fadeOut = try values.decodeIfPresent(Double.self, forKey: .fadeOut) ?? 0
    }

    public var duration: Double { (sourceOut - sourceIn) / speed }

    public var audioEnvelope: AudioClip {
        var result = AudioClip(mediaID: mediaID, sourceOut: sourceOut)
        result.id = id
        result.sourceIn = sourceIn
        result.volume = volume
        result.volumePoints = volumePoints
        return result
    }
}

public struct VolumePoint: Identifiable, Codable, Equatable, Sendable {
    public var id = UUID()
    public var time: Double
    public var gain: Double

    public init(time: Double, gain: Double) {
        self.time = time
        self.gain = gain
    }
}

public struct AudioClip: Identifiable, Codable, Equatable, Sendable {
    public var id = UUID()
    public var mediaID: UUID
    public var start: Double = 0
    public var sourceIn: Double = 0
    public var sourceOut: Double
    public var volume: Double = 0.7
    public var volumePoints: [VolumePoint]?
    public var fadeIn: Double = 0
    public var fadeOut: Double = 0

    public init(mediaID: UUID, sourceOut: Double) {
        self.mediaID = mediaID
        self.sourceOut = sourceOut
    }

    public var duration: Double { sourceOut - sourceIn }

    /// A display-only range; retain offscreen points for interpolation and later timeline extensions.
    public func timelineEnvelope(projectDuration: Double) -> AudioClip {
        var result = self
        result.sourceOut = sourceIn + min(duration, max(0, projectDuration - start))
        return result
    }

    public func envelopeGain(at sourceTime: Double) -> Double {
        let points = (volumePoints ?? []).sorted { $0.time < $1.time }
        guard let first = points.first, let last = points.last else { return 1 }
        if sourceTime <= first.time { return first.gain }
        if sourceTime >= last.time { return last.gain }
        for (left, right) in zip(points, points.dropFirst()) where sourceTime < right.time {
            let progress = (sourceTime - left.time) / (right.time - left.time)
            return left.gain + (right.gain - left.gain) * progress
        }
        return last.gain
    }
}

public enum ProjectError: LocalizedError {
    case invalid(String)
    public var errorDescription: String? {
        switch self { case .invalid(let message): return message }
    }
}

public struct Project: Codable, Equatable, Sendable {
    public static let currentVersion = 22
    public var version = Self.currentVersion
    public var name = "Untitled film"
    public var format: CanvasFormat = .landscape
    public var media: [MediaItem] = []
    public var clips: [Clip] = []
    public var audio: [AudioClip] = []
    public var transitions: [ClipTransition] = []
    public var overlays: [OverlayClip] = []
    public var lyrics: [LyricTrack] = []
    public var textClips: [TextClip] = []

    public init() {}

    public mutating func removeMedia(_ id: UUID) throws {
        guard let item = media.first(where: { $0.id == id }) else { return }
        guard !clips.contains(where: { $0.mediaID == id }),
              !audio.contains(where: { $0.mediaID == id }),
              !overlays.contains(where: { $0.clip.mediaID == id }) else {
            throw ProjectError.invalid("\(item.name) is used on the timeline. Remove all of its clips and overlays before removing it from Media.")
        }
        media.removeAll { $0.id == id }
    }

    /// Compare the actual player-item inputs, excluding the editor's live text/lyric overlay.
    /// Identical primary clips already guarantee identical duration; standalone titles may extend it.
    public func hasSamePlaybackBase(as other: Project) -> Bool {
        version == other.version && format == other.format && media == other.media && clips == other.clips &&
        audio == other.audio && transitions == other.transitions && overlays == other.overlays &&
        (!clips.isEmpty || duration == other.duration)
    }

    /// Only these fields may change without rebuilding composition tracks or video instructions.
    public func canReusePreview(for other: Project, includeTextLayers: Bool = true) -> Bool {
        guard includeTextLayers || duration == other.duration else { return false }
        func withoutMixSettings(_ project: Project) -> Project {
            var result = project
            result.name = ""
            if !includeTextLayers {
                result.textClips = []
                result.lyrics = []
            }
            for index in result.clips.indices {
                result.clips[index].volume = 1
                result.clips[index].volumePoints = nil
            }
            for index in result.overlays.indices {
                result.overlays[index].clip.volume = 1
                result.overlays[index].clip.volumePoints = nil
            }
            for index in result.audio.indices {
                result.audio[index].volume = 1
                result.audio[index].volumePoints = nil
                result.audio[index].fadeIn = 0
                result.audio[index].fadeOut = 0
            }
            for index in result.transitions.indices { result.transitions[index].audio = .equalPower }
            return result
        }
        return withoutMixSettings(self) == withoutMixSettings(other)
    }

    public var duration: Double {
        if let end = schedule.last?.end { return end }
        return max(audio.map { $0.start + $0.duration }.max() ?? 0,
                   overlays.map { $0.start + $0.duration }.max() ?? 0,
                   textClips.map(\.end).max() ?? 0)
    }

    private enum CodingKeys: String, CodingKey {
        case version, name, format, media, clips, audio, transitions, overlays, lyrics, textClips
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let storedVersion = try values.decode(Int.self, forKey: .version)
        guard (1...Self.currentVersion).contains(storedVersion) else {
            throw ProjectError.invalid("This project version is not supported.")
        }
        name = try values.decode(String.self, forKey: .name)
        format = try values.decode(CanvasFormat.self, forKey: .format)
        media = try values.decode([MediaItem].self, forKey: .media)
        clips = try values.decode([Clip].self, forKey: .clips)
        audio = try values.decode([AudioClip].self, forKey: .audio)
        if storedVersion >= 5 { overlays = try values.decode([OverlayClip].self, forKey: .overlays) }
        if storedVersion >= 6 { lyrics = try values.decode([LyricTrack].self, forKey: .lyrics) }
        if storedVersion >= 9 { textClips = try values.decode([TextClip].self, forKey: .textClips) }
        if storedVersion >= 2 {
            transitions = try values.decode([ClipTransition].self, forKey: .transitions)
        } else if values.contains(.transitions) {
            let unexpected = try values.decode([ClipTransition].self, forKey: .transitions)
            guard unexpected.isEmpty else { throw ProjectError.invalid("Version-1 projects cannot contain transitions.") }
        }
    }

    public func start(of id: UUID) -> Double {
        schedule.first { $0.clip.id == id }?.start ?? duration
    }

    public func clip(at time: Double) -> Clip? {
        activeClips(at: time).last
    }

    public mutating func split(at time: Double) throws {
        guard transition(at: time) == nil else {
            throw ProjectError.invalid("Remove the transition before splitting inside its overlap.")
        }
        guard time.isFinite, let index = clips.firstIndex(where: {
            let offset = time - start(of: $0.id)
            return offset > 0.05 && offset < $0.duration - 0.05
        }) else { throw ProjectError.invalid("Place the playhead inside a clip to split it.") }
        let original = clips[index]
        let previous = self
        let mapping = TimeMapping(sourceIn: original.sourceIn, speed: original.speed, start: start(of: original.id),
                                  sourceOut: original.sourceOut, reversed: original.isReversed)
        let sourceSplit = mapping.sourceTime(atProjectTime: time)
        let frames = original.splitFraming(at: sourceSplit)
        clips[index].framingKeyframes = original.isReversed ? frames.right : frames.left
        var right = original
        right.framingKeyframes = original.isReversed ? frames.left : frames.right
        right.id = UUID()
        if original.isReversed {
            clips[index].sourceIn = sourceSplit
            right.sourceOut = sourceSplit
        } else {
            right.sourceIn = sourceSplit
            clips[index].sourceOut = sourceSplit
        }
        right.fadeIn = 0
        clips[index].fadeOut = 0
        clips.insert(right, at: index + 1)
        copyLyrics(from: original.id, to: right.id)
        for boundary in transitions.indices where transitions[boundary].from == original.id {
            transitions[boundary].from = right.id
        }
        do { try validate() }
        catch { self = previous; throw error }
    }

    public mutating func splitAudio(_ id: UUID, at time: Double) throws {
        guard time.isFinite, let index = audio.firstIndex(where: { $0.id == id }),
              time - audio[index].start > 0.05, time - audio[index].start < audio[index].duration - 0.05 else {
            throw ProjectError.invalid("Place the playhead inside the selected music clip to split it.")
        }
        var right = audio[index]
        right.id = UUID()
        right.sourceIn += time - right.start
        right.start = time
        right.fadeIn = 0
        audio[index].sourceOut = right.sourceIn
        audio[index].fadeOut = 0
        audio.insert(right, at: index + 1)
        copyLyrics(from: id, to: right.id)
    }

    private func validatePoints(_ points: [VolumePoint]?, duration: Double) throws {
        let sorted = (points ?? []).sorted { $0.time < $1.time }
        guard sorted.count <= 512, Set(sorted.map(\.id)).count == sorted.count,
              sorted.allSatisfy({ $0.time.isFinite && $0.gain.isFinite && $0.time >= 0 && $0.time <= duration && (0...2).contains($0.gain) }),
              zip(sorted, sorted.dropFirst()).allSatisfy({ $1.time - $0.time >= 1.0 / 600 - 0.0000001 }) else {
            throw ProjectError.invalid("Volume points need distinct times and levels between 0 and 200 percent (maximum 512 points).")
        }
    }

    public func validate() throws {
        guard version == Self.currentVersion else { throw ProjectError.invalid("This project version is not supported.") }
        try validateTextClips()
        try validateLyrics()
        try validateFraming()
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
                guard overlays.count <= 8,
                            Set((clips + overlays.map(\.clip)).map(\.id)).count == clips.count + overlays.count else {
                        throw ProjectError.invalid("Use at most eight overlay clips with unique identifiers.")
                }
                for overlay in overlays {
                        if let animation = overlay.gifAnimation {
                            try animation.validate()
                            guard media.contains(where: { $0.id == overlay.clip.mediaID && $0.kind == .image }) else {
                                throw ProjectError.invalid("A GIF layer must reference image media.")
                            }
                            if let frames = overlay.artKeyframes {
                                guard frames.count <= 512, Set(frames.map(\.id)).count == frames.count,
                                      frames.allSatisfy({ $0.time.isFinite && $0.pose.valid }),
                                      zip(frames, frames.dropFirst()).allSatisfy({ $1.time - $0.time > 1e-10 }) else {
                                    throw ProjectError.invalid("Art frames require distinct times and valid placement (maximum 512 frames).")
                                }
                            }
                        }
                        guard [overlay.start, overlay.x, overlay.y, overlay.width, overlay.height, overlay.opacity, overlay.rotation].allSatisfy(\.isFinite),
                                    overlay.start >= 0, (0...1).contains(overlay.x), (0...1).contains(overlay.y),
                                    (0.05...1).contains(overlay.width), (0.05...1).contains(overlay.height),
                                    (0...1).contains(overlay.opacity), (-180...180).contains(overlay.rotation) else {
                                throw ProjectError.invalid("An overlay has invalid timing or layout settings.")
                        }
                }
                if overlays.contains(where: { $0.linkedNextArtID != nil }) {
                    var checked = self
                    checked.normalizeArtBoundaryLinks()
                    guard checked.overlays == overlays else {
                        throw ProjectError.invalid("Art boundary links must join matching endpoints of neighboring art on the same row.")
                    }
                }
                for clip in clips + overlays.map(\.clip) {
            guard let item = media.first(where: { $0.id == clip.mediaID }), item.kind == .video || item.kind == .image,
                  (!clip.isReversed || item.kind == .video),
                  [clip.sourceIn, clip.sourceOut, clip.speed, clip.volume, clip.exposure,
                   clip.saturation, clip.zoom, clip.fadeIn, clip.fadeOut].allSatisfy(\.isFinite),
                  clip.sourceIn >= 0, (item.kind == .image || clip.sourceOut <= item.duration + 0.01),
                  clip.sourceOut > clip.sourceIn, (0.25...4).contains(clip.speed),
                  clip.duration.isFinite, TimeMapping.quantized(clip.duration).isFinite,
                  (0...2).contains(clip.volume), (-2...2).contains(clip.exposure),
                  (0...2).contains(clip.saturation), (1...3).contains(clip.zoom),
                  clip.fadeIn >= 0, clip.fadeOut >= 0 else {
                throw ProjectError.invalid("A picture or video clip has invalid media or trim/effect values.")
            }
            try validatePoints(clip.volumePoints, duration: item.kind == .image ? max(item.duration, clip.sourceOut) : item.duration)
        }
        for clip in audio {
            guard media.contains(where: { $0.id == clip.mediaID }),
                  let item = media.first(where: { $0.id == clip.mediaID }), item.kind == .audio || item.kind == .video,
                  [clip.start, clip.sourceIn, clip.sourceOut, clip.volume, clip.fadeIn, clip.fadeOut].allSatisfy(\.isFinite),
                  clip.start >= 0, clip.sourceIn >= 0, clip.sourceOut > clip.sourceIn,
                  clip.sourceOut <= item.duration + 0.01, (0...2).contains(clip.volume),
                  clip.fadeIn >= 0, clip.fadeOut >= 0 else {
                throw ProjectError.invalid("An audio clip has invalid media or trim values.")
            }
                        try validatePoints(clip.volumePoints, duration: item.duration)
        }
        guard Set(transitions.map(\.id)).count == transitions.count,
              Set(transitions.map(\.from)).count == transitions.count,
              Set(transitions.map(\.to)).count == transitions.count else {
            throw ProjectError.invalid("A boundary can contain only one transition.")
        }
        for boundary in transitions {
            guard let index = clips.firstIndex(where: { $0.id == boundary.from }), index + 1 < clips.count,
                  clips[index + 1].id == boundary.to else {
                throw ProjectError.invalid("A transition must connect adjacent clips in timeline order.")
            }
            guard boundary.durationFrames >= 1,
                  boundary.durationFrames <= maximumTransitionFrames(after: boundary.from) else {
                throw ProjectError.invalid("Shorten or remove the transition before making this edit. Its duration cannot exceed half the shorter clip.")
            }
        }
    }
}