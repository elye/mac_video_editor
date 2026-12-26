import AVFoundation
import AppKit

public struct RenderBundle {
    public let composition: AVMutableComposition
    public let videoComposition: AVMutableVideoComposition
    public let audioMix: AVMutableAudioMix
    fileprivate let project: Project
    fileprivate let includeTextLayers: Bool
    fileprivate let audioTracks: [AudioTrackBinding]
    fileprivate let overlayPosePreview: OverlayPosePreview?

    @MainActor
    public func updatedAudioMix(for project: Project) throws -> AVMutableAudioMix? {
        guard self.project.canReusePreview(for: project, includeTextLayers: includeTextLayers) else { return nil }
        try project.validate()
        return CompositionBuilder.audioMix(for: project, tracks: audioTracks)
    }

    public func setOverlayPosePreview(_ pose: ArtPose?, for id: UUID) {
        overlayPosePreview?.set(pose, for: id)
    }

    public func playerItem() -> AVPlayerItem {
        let item = AVPlayerItem(asset: composition)
        item.videoComposition = videoComposition
        item.audioMix = audioMix
        item.audioTimePitchAlgorithm = .spectral
        return item
    }

    public func exporter(to url: URL) throws -> AVAssetExportSession {
        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
            throw ProjectError.invalid("The export engine is unavailable.")
        }
        session.outputURL = url
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true
        session.videoComposition = videoComposition
        session.audioMix = audioMix
        return session
    }
}

// Silent/skipped sources have no audio track; never infer ownership from track order.
fileprivate struct AudioTrackBinding {
    enum Owner { case main(UUID), overlay(UUID), music(UUID) }
    let owner: Owner
    let trackID: CMPersistentTrackID
    let available: CMTimeRange
}

@MainActor
public enum CompositionBuilder {
    private static var canvasURL: URL?

    public static func build(_ project: Project, renderScale: Double = 1, exportSettings: ExportSettings? = nil,
                             includeTextLayers: Bool = true) async throws -> RenderBundle {
        try project.validate()
        try exportSettings?.validate()
        guard project.duration >= (project.textClips.isEmpty ? 1.0 / 30 : 1.0 / 600) else {
            throw ProjectError.invalid("Add a picture, video, text or music before previewing or exporting.")
        }
        let composition = AVMutableComposition()
          guard let firstTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let secondTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw ProjectError.invalid("Cannot create a video track.")
        }
        let size = exportSettings?.size(for: project.format) ?? CGSize(width: Double(project.format.width) * renderScale, height: Double(project.format.height) * renderScale)
        let tracks = [firstTrack, secondTrack]
        let schedule = project.schedule
        var sources: [FrameSource] = []
        var instructions: [FrameInstruction] = []
        let overlayPosePreview: OverlayPosePreview? = includeTextLayers ? nil : OverlayPosePreview()
        var audioTracks: [AudioTrackBinding] = []
        var pictures: [UUID: CIImage] = [:]
        func picture(_ media: MediaItem) throws -> CIImage {
            if let image = pictures[media.id] { return image }
            let image = CIImage(cgImage: try StillImage.image(at: URL(fileURLWithPath: media.path)))
            pictures[media.id] = image
            return image
        }
        if schedule.isEmpty {
            try await insertCanvas(into: firstTrack, at: .zero, duration: time(project.duration))
            let range = CMTimeRange(start: .zero, duration: time(project.duration))
            let canvas = FrameSource(trackID: firstTrack.trackID, transform: .identity, clip: Clip(mediaID: UUID(), sourceOut: project.duration), timeRange: range, titleImage: nil)
            instructions.append(FrameInstruction(timeRange: range, sources: [canvas], overlayPosePreview: overlayPosePreview))
        }
        for (index, timing) in schedule.enumerated() {
            try Task.checkCancellation()
            let clip = timing.clip
            let videoTrack = tracks[index % 2]
            let cursor = time(timing.start)
            guard let media = project.media.first(where: { $0.id == clip.mediaID }) else { continue }
            if media.kind == .image {
                let pixels = try picture(media)
                let duration = time(timing.duration)
                try await insertCanvas(into: videoTrack, at: cursor, duration: duration)
                sources.append(FrameSource(trackID: videoTrack.trackID, transform: .identity, clip: clip,
                                           timeRange: CMTimeRange(start: cursor, duration: duration), titleImage: makeTitle(clip, size: size), stillImage: pixels))
                continue
            }
            let originalAsset = AVURLAsset(url: URL(fileURLWithPath: media.path))
            let sourceRange = CMTimeRange(start: time(clip.sourceIn), end: time(clip.sourceOut))
            let reversedFiles = clip.isReversed ? try await ReversedMediaCache.media(at: originalAsset.url, range: sourceRange) : nil
            let asset = reversedFiles.map { AVURLAsset(url: $0.videoURL) } ?? originalAsset
            guard let source = try await asset.loadTracks(withMediaType: .video).first else {
                throw ProjectError.invalid("No video track in \(media.name). Relink or reimport the media.")
            }
            let range = reversedFiles == nil ? sourceRange : CMTimeRange(start: .zero, duration: sourceRange.duration)
            let duration = time(timing.duration)
            try videoTrack.insertTimeRange(range, of: source, at: cursor)
            videoTrack.scaleTimeRange(CMTimeRange(start: cursor, duration: range.duration), toDuration: duration)
            let transform = try await source.load(.preferredTransform)
            sources.append(FrameSource(trackID: videoTrack.trackID, transform: transform, clip: clip,
                                       timeRange: CMTimeRange(start: cursor, duration: duration), titleImage: makeTitle(clip, size: size)))
            let audioAsset: AVURLAsset? = if let audioURL = reversedFiles?.audioURL {
                AVURLAsset(url: audioURL)
            } else if reversedFiles == nil {
                originalAsset
            } else {
                nil
            }
            let audioSource: AVAssetTrack?
            if let audioAsset {
                audioSource = try await audioAsset.loadTracks(withMediaType: .audio).first
            } else {
                audioSource = nil
            }
            if let audioSource,
               let binding = try await insertAudio(audioSource, into: composition, range: range,
                                                   at: cursor, duration: duration, owner: .main(clip.id)) {
                audioTracks.append(binding)
            }
        }
        for (index, timing) in schedule.enumerated() {
            let exclusiveStart = timing.start + (timing.incoming?.duration ?? 0)
            let exclusiveEnd = timing.end - (timing.outgoing?.duration ?? 0)
            if exclusiveEnd - exclusiveStart > 0.0001 {
                instructions.append(FrameInstruction(timeRange: CMTimeRange(start: time(exclusiveStart), end: time(exclusiveEnd)),
                                                      sources: [sources[index]], overlayPosePreview: overlayPosePreview))
            }
            if let boundary = timing.outgoing {
                instructions.append(FrameInstruction(timeRange: CMTimeRange(start: time(exclusiveEnd), duration: time(boundary.duration)),
                                                     sources: [sources[index], sources[index + 1]], transition: boundary,
                                                     overlayPosePreview: overlayPosePreview))
            }
        }
        var overlayFrames: [OverlayFrame] = []
        var gifs: [UUID: AnimatedGIF] = [:]
        for overlay in project.overlays where overlay.start < project.duration {
            try Task.checkCancellation()
            let clip = overlay.clip
            guard let media = project.media.first(where: { $0.id == clip.mediaID }) else { continue }
            if media.kind == .image {
                let gif: AnimatedGIF?
                if overlay.gifAnimation != nil && StillImage.isGIF(URL(fileURLWithPath: media.path)) {
                    if let cached = gifs[media.id] { gif = cached }
                    else {
                        let decoded = try await Task.detached(priority: .userInitiated) {
                            try AnimatedGIF(url: URL(fileURLWithPath: media.path))
                        }.value
                        gifs[media.id] = decoded
                        gif = decoded
                    }
                } else { gif = nil }
                let pixels = try gif?.frames.first ?? picture(media)
                guard let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                    throw ProjectError.invalid("Cannot create a picture overlay track.")
                }
                let duration = time(min(overlay.duration, project.duration - overlay.start))
                let start = time(overlay.start)
                try await insertCanvas(into: track, at: start, duration: duration)
                let targetSize = CGSize(width: size.width * overlay.width, height: size.height * overlay.height)
                let frame = FrameSource(trackID: track.trackID, transform: .identity, clip: clip,
                                        timeRange: CMTimeRange(start: start, duration: duration), titleImage: makeTitle(clip, size: targetSize), stillImage: pixels, animatedGIF: gif)
                overlayFrames.append(OverlayFrame(source: frame, overlay: overlay))
                continue
            }
            let originalAsset = AVURLAsset(url: URL(fileURLWithPath: media.path))
            let sourceRange = CMTimeRange(start: time(clip.sourceIn), end: time(clip.sourceOut))
            let reversedFiles = clip.isReversed ? try await ReversedMediaCache.media(at: originalAsset.url, range: sourceRange) : nil
            let asset = reversedFiles.map { AVURLAsset(url: $0.videoURL) } ?? originalAsset
            guard let source = try await asset.loadTracks(withMediaType: .video).first,
                  let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                throw ProjectError.invalid("Cannot load overlay video: \(media.name)")
            }
            let duration = time(min(overlay.duration, project.duration - overlay.start))
            let start = time(overlay.start)
            let visibleSourceDuration = time(duration.seconds * clip.speed)
            let range = reversedFiles == nil
                ? CMTimeRange(start: time(clip.sourceIn), duration: visibleSourceDuration)
                : CMTimeRange(start: .zero, duration: visibleSourceDuration)
            try track.insertTimeRange(range, of: source, at: start)
            track.scaleTimeRange(CMTimeRange(start: start, duration: range.duration), toDuration: duration)
            let targetSize = CGSize(width: size.width * overlay.width, height: size.height * overlay.height)
            let frame = FrameSource(trackID: track.trackID, transform: try await source.load(.preferredTransform), clip: clip,
                                    timeRange: CMTimeRange(start: start, duration: duration), titleImage: makeTitle(clip, size: targetSize))
            overlayFrames.append(OverlayFrame(source: frame, overlay: overlay))
            let audioAsset: AVURLAsset? = if let audioURL = reversedFiles?.audioURL {
                AVURLAsset(url: audioURL)
            } else if reversedFiles == nil {
                originalAsset
            } else {
                nil
            }
            let audioSource: AVAssetTrack?
            if let audioAsset {
                audioSource = try await audioAsset.loadTracks(withMediaType: .audio).first
            } else {
                audioSource = nil
            }
            if let audioSource,
               let binding = try await insertAudio(audioSource, into: composition, range: range, at: start,
                                                   duration: duration, owner: .overlay(overlay.id)) {
                audioTracks.append(binding)
            }
        }
        if !overlayFrames.isEmpty {
            instructions = instructions.flatMap { instruction -> [FrameInstruction] in
                let start = time(instruction.timeRange.start.seconds).value
                let end = time(CMTimeRangeGetEnd(instruction.timeRange).seconds).value
                let edges = overlayFrames.flatMap { [time($0.source.timeRange.start.seconds).value, time(CMTimeRangeGetEnd($0.source.timeRange).seconds).value] }
                let ticks = Set([start, end] + edges.filter { $0 > start && $0 < end }).sorted()
                return zip(ticks, ticks.dropFirst()).map { left, right in
                    let midpoint = CMTime(value: (left + right) / 2, timescale: 600)
                    let active = overlayFrames.filter { CMTimeRangeContainsTime($0.source.timeRange, time: midpoint) }
                    return FrameInstruction(timeRange: CMTimeRange(start: CMTime(value: left, timescale: 600), end: CMTime(value: right, timescale: 600)),
                                            sources: instruction.sources, transition: instruction.transition, transitionRange: instruction.transitionRange,
                                            overlays: active, overlayPosePreview: overlayPosePreview)
                }
            }
        }
        for clip in project.audio where clip.start < project.duration {
            try Task.checkCancellation()
            guard let media = project.media.first(where: { $0.id == clip.mediaID }) else { continue }
            let asset = AVURLAsset(url: URL(fileURLWithPath: media.path))
            guard let source = try await asset.loadTracks(withMediaType: .audio).first else {
                throw ProjectError.invalid("No audio track in \(media.name).")
            }
            let duration = min(clip.duration, project.duration - clip.start)
            if let binding = try await insertAudio(source, into: composition,
                                                  range: CMTimeRange(start: time(clip.sourceIn), duration: time(duration)),
                                                  at: time(clip.start), duration: time(duration), owner: .music(clip.id)) {
                audioTracks.append(binding)
            }
        }
        let video = AVMutableVideoComposition()
        let lyrics = includeTextLayers ? project.timedLyrics : []
        for instruction in instructions {
            instruction.fillCanvas = exportSettings?.fillFrame ?? false
            guard includeTextLayers else { continue }
            instruction.textClips = project.textClips.filter { $0.start < CMTimeRangeGetEnd(instruction.timeRange).seconds && $0.end > instruction.timeRange.start.seconds }
            instruction.lyrics = lyrics.filter { $0.start < CMTimeRangeGetEnd(instruction.timeRange).seconds && $0.end > instruction.timeRange.start.seconds }
        }
        video.customVideoCompositorClass = FrameCompositor.self
        video.renderSize = size
        video.frameDuration = CMTime(value: 1, timescale: CMTimeScale(exportSettings?.frameRate ?? 30))
        video.instructions = instructions
        guard try await video.isValid(for: composition, timeRange: CMTimeRange(start: .zero, duration: composition.duration), validationDelegate: nil) else {
            throw ProjectError.invalid("The video timeline contains invalid frame timing. Your edits are preserved, but this preview cannot be rendered.")
        }
        try Task.checkCancellation()
        return RenderBundle(composition: composition, videoComposition: video, audioMix: audioMix(for: project, tracks: audioTracks),
                            project: project, includeTextLayers: includeTextLayers, audioTracks: audioTracks,
                            overlayPosePreview: overlayPosePreview)
    }

    private static func insertCanvas(into track: AVMutableCompositionTrack, at start: CMTime, duration: CMTime) async throws {
        let url: URL
        if let cached = canvasURL, FileManager.default.fileExists(atPath: cached.path) { url = cached }
        else {
            let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("CutRoom/RenderCarriers")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            url = directory.appendingPathComponent("canvas-v1.mov")
            if !FileManager.default.fileExists(atPath: url.path) {
                let staging = directory.appendingPathComponent("canvas-\(UUID().uuidString).mov")
                defer { try? FileManager.default.removeItem(at: staging) }
                try await DemoMedia.create(at: staging, seconds: 1, width: 32, height: 32, solidBlack: true)
                // Concurrent preview builds can both reach this await; publish only a finished carrier.
                if !FileManager.default.fileExists(atPath: url.path) { try FileManager.default.moveItem(at: staging, to: url) }
            }
            canvasURL = url
        }
        let asset = AVURLAsset(url: url)
        guard let source = try await asset.loadTracks(withMediaType: .video).first else {
            throw ProjectError.invalid("Cannot create picture or music canvas.")
        }
        // Scaling a real carrier track gives AVFoundation decodable samples for every still request.
        let range = CMTimeRange(start: .zero, duration: time(1))
        try track.insertTimeRange(range, of: source, at: start)
        track.scaleTimeRange(CMTimeRange(start: start, duration: range.duration), toDuration: duration)
    }

    private static func insertAudio(_ source: AVAssetTrack, into composition: AVMutableComposition,
                                    range: CMTimeRange, at start: CMTime, duration: CMTime,
                                    owner: AudioTrackBinding.Owner) async throws -> AudioTrackBinding? {
        let available = CMTimeRangeGetIntersection(range, otherRange: try await source.load(.timeRange))
        guard available.duration.seconds > 0 else { return nil }
        guard let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw ProjectError.invalid("Cannot create an audio track.")
        }
        let scale = duration.seconds / range.duration.seconds
        let offset = time((available.start.seconds - range.start.seconds) * scale)
        let insertion = CMTimeAdd(start, offset)
        let actualDuration = time(available.duration.seconds * scale)
        try track.insertTimeRange(available, of: source, at: insertion)
        track.scaleTimeRange(CMTimeRange(start: insertion, duration: available.duration), toDuration: actualDuration)
        return AudioTrackBinding(owner: owner, trackID: track.trackID,
                                 available: CMTimeRange(start: insertion, duration: actualDuration))
    }

    fileprivate static func audioMix(for project: Project, tracks: [AudioTrackBinding]) -> AVMutableAudioMix {
        let mix = AVMutableAudioMix()
        let schedule = project.schedule
        mix.inputParameters = tracks.compactMap { binding in
            switch binding.owner {
            case .main(let id):
                guard let timing = schedule.first(where: { $0.clip.id == id }) else { return nil }
                let clip = timing.clip
                return audioParameters(binding, duration: time(timing.duration), volume: clip.volume,
                                       fadeIn: clip.fadeIn, fadeOut: clip.fadeOut, timing: timing)
            case .overlay(let id):
                guard let overlay = project.overlays.first(where: { $0.id == id }) else { return nil }
                let clip = overlay.clip
                let duration = time(min(overlay.duration, project.duration - overlay.start))
                let timing = ClipTiming(clip: clip, start: time(overlay.start).seconds, duration: duration.seconds, incoming: nil, outgoing: nil)
                return audioParameters(binding, duration: duration, volume: clip.volume,
                                       fadeIn: clip.fadeIn, fadeOut: clip.fadeOut, timing: timing)
            case .music(let id):
                guard let clip = project.audio.first(where: { $0.id == id }) else { return nil }
                return audioParameters(binding, duration: time(min(clip.duration, project.duration - clip.start)),
                                       volume: clip.volume, fadeIn: clip.fadeIn, fadeOut: clip.fadeOut, music: clip)
            }
        }
        return mix
    }

    private static func audioParameters(_ binding: AudioTrackBinding, duration: CMTime, volume: Double,
                                        fadeIn: Double, fadeOut: Double, timing: ClipTiming? = nil, music: AudioClip? = nil) -> AVMutableAudioMixInputParameters {
        let insertion = binding.available.start
        let actualDuration = binding.available.duration
        let parameters = AVMutableAudioMixInputParameters()
        parameters.trackID = binding.trackID
        parameters.audioTimePitchAlgorithm = .spectral
        if let music, !(music.volumePoints ?? []).isEmpty {
            applyMusicEnvelope(parameters, clip: music, duration: duration.seconds,
                               availableStart: insertion.seconds, availableEnd: CMTimeAdd(insertion, actualDuration).seconds)
            return parameters
        }
        if let timing, timing.incoming != nil || timing.outgoing != nil || !(timing.clip.volumePoints ?? []).isEmpty {
            applyTransitionEnvelope(parameters, timing: timing, availableStart: insertion.seconds, availableEnd: CMTimeAdd(insertion, actualDuration).seconds)
            return parameters
        }
        parameters.setVolume(Float(volume), at: insertion)
        let incoming = min(fadeIn, actualDuration.seconds / 2)
        let outgoing = min(fadeOut, actualDuration.seconds / 2)
        if incoming > 0 {
            parameters.setVolumeRamp(fromStartVolume: 0, toEndVolume: Float(volume), timeRange: CMTimeRange(start: insertion, duration: time(incoming)))
        }
        if outgoing > 0 {
            parameters.setVolumeRamp(fromStartVolume: Float(volume), toEndVolume: 0,
                                     timeRange: CMTimeRange(start: CMTimeSubtract(CMTimeAdd(insertion, actualDuration), time(outgoing)), duration: time(outgoing)))
        }
        return parameters
    }

    private static func applyMusicEnvelope(_ parameters: AVMutableAudioMixInputParameters, clip: AudioClip, duration: Double, availableStart: Double, availableEnd: Double) {
        let incoming = min(clip.fadeIn, duration / 2)
        let outgoing = min(clip.fadeOut, duration / 2)
        let end = clip.start + duration
        var boundaries = [availableStart, availableEnd, clip.start + incoming, end - outgoing]
        boundaries += (clip.volumePoints ?? []).map { clip.start + $0.time - clip.sourceIn }
        let ticks = Set(boundaries.filter { $0 >= availableStart && $0 <= availableEnd }.map { time($0).value }).sorted()
        func gain(_ seconds: Double) -> Float {
            let elapsed = seconds - clip.start
            var value = clip.volume * clip.envelopeGain(at: clip.sourceIn + elapsed)
            if incoming > 0 { value *= max(0, min(1, elapsed / incoming)) }
            if outgoing > 0 { value *= max(0, min(1, (end - seconds) / outgoing)) }
            return Float(value)
        }
        for (left, right) in zip(ticks, ticks.dropFirst()) where right > left {
            let fading = (incoming > 0 && Double(left) / 600 < clip.start + incoming)
                || (outgoing > 0 && Double(right) / 600 > end - outgoing)
            let step: Int64 = fading ? 5 : right - left
            for tick in stride(from: left, to: right, by: Int(step)) {
                let next = min(right, tick + step)
                parameters.setVolumeRamp(fromStartVolume: gain(Double(tick) / 600), toEndVolume: gain(Double(next) / 600),
                                         timeRange: CMTimeRange(start: CMTime(value: tick, timescale: 600), end: CMTime(value: next, timescale: 600)))
            }
        }
    }

    private static func applyTransitionEnvelope(_ parameters: AVMutableAudioMixInputParameters, timing: ClipTiming, availableStart: Double, availableEnd: Double) {
        let start = timing.start
        let end = timing.end
        let incomingFade = min(timing.clip.fadeIn, timing.duration / 2)
        let outgoingFade = min(timing.clip.fadeOut, timing.duration / 2)
        let mapping = timing.timeMapping
        var boundaries = [availableStart, availableEnd, start + incomingFade, end - outgoingFade]
        boundaries += (timing.clip.volumePoints ?? []).map { mapping.projectTime(atSourceTime: $0.time) }
        if let transition = timing.incoming {
            boundaries += [start, start + transition.duration]
            if transition.audio == .cut { boundaries.append(start + transition.duration / 2) }
        }
        if let transition = timing.outgoing {
            boundaries += [end - transition.duration, end]
            if transition.audio == .cut { boundaries.append(end - transition.duration / 2) }
        }
        let ticks = Set(boundaries.filter { $0 >= availableStart && $0 <= availableEnd }.map { time($0).value }).sorted()
        func gain(_ seconds: Double) -> Float {
            var value = timing.clip.volume
            let elapsed = seconds - start
            value *= timing.clip.audioEnvelope.envelopeGain(at: mapping.sourceTime(atProjectTime: seconds))
            if incomingFade > 0 { value *= max(0, min(1, elapsed / incomingFade)) }
            if outgoingFade > 0 { value *= max(0, min(1, (end - seconds) / outgoingFade)) }
            if let transition = timing.incoming {
                value *= transition.audio.gain(progress: elapsed / transition.duration, incoming: true)
            }
            if let transition = timing.outgoing {
                value *= transition.audio.gain(progress: (seconds - (end - transition.duration)) / transition.duration, incoming: false)
            }
            return Float(value)
        }
        for (left, right) in zip(ticks, ticks.dropFirst()) where right > left {
            let first = gain(Double(left) / 600)
            let last = gain(Double(right) / 600 - 0.0000001)
            let middle = gain(Double(left + right) / 1200)
            let changing = abs(first - last) > 0.000001 || abs(first - middle) > 0.000001
            let step: Int64 = changing ? 5 : right - left
            for tick in stride(from: left, to: right, by: Int(step)) {
                let next = min(right, tick + step)
                parameters.setVolumeRamp(fromStartVolume: gain(Double(tick) / 600),
                                         toEndVolume: gain(Double(next) / 600 - 0.0000001),
                                         timeRange: CMTimeRange(start: CMTime(value: tick, timescale: 600), end: CMTime(value: next, timescale: 600)))
            }
        }
    }

    private static func time(_ seconds: Double) -> CMTime {
        // Match TimeMapping's nearest-tick schedule. CMTime(seconds:) truncates floating-point
        // roundoff, which can create instruction gaps or request a track before it starts.
        CMTime(value: Int64((seconds * 600).rounded()), timescale: 600)
    }
}