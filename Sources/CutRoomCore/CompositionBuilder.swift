import AVFoundation
import AppKit

public struct RenderBundle {
    public let composition: AVMutableComposition
    public let videoComposition: AVMutableVideoComposition
    public let audioMix: AVMutableAudioMix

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

@MainActor
public enum CompositionBuilder {
    public static func build(_ project: Project, renderScale: Double = 1) async throws -> RenderBundle {
        try project.validate()
        guard !project.clips.isEmpty else { throw ProjectError.invalid("Add a video clip before previewing or exporting.") }
        let composition = AVMutableComposition()
        guard let videoTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw ProjectError.invalid("Cannot create a video track.")
        }
        let size = CGSize(width: Double(project.format.width) * renderScale, height: Double(project.format.height) * renderScale)
        var cursor = CMTime.zero
        var instructions: [FrameInstruction] = []
        var audioParameters: [AVMutableAudioMixInputParameters] = []
        for clip in project.clips {
            try Task.checkCancellation()
            guard let media = project.media.first(where: { $0.id == clip.mediaID }) else { continue }
            let asset = AVURLAsset(url: URL(fileURLWithPath: media.path))
            guard let source = try await asset.loadTracks(withMediaType: .video).first else {
                throw ProjectError.invalid("No video track in \(media.name). Relink or reimport the media.")
            }
            let range = CMTimeRange(start: time(clip.sourceIn), end: time(clip.sourceOut))
            let duration = time(clip.duration)
            try videoTrack.insertTimeRange(range, of: source, at: cursor)
            videoTrack.scaleTimeRange(CMTimeRange(start: cursor, duration: range.duration), toDuration: duration)
            let transform = try await source.load(.preferredTransform)
            instructions.append(FrameInstruction(timeRange: CMTimeRange(start: cursor, duration: duration),
                                                 trackID: videoTrack.trackID, transform: transform, clip: clip,
                                                 titleImage: makeTitle(clip, size: size)))
            if let sourceAudio = try await asset.loadTracks(withMediaType: .audio).first {
                if let parameter = try await insertAudio(sourceAudio, into: composition, range: range,
                                                  at: cursor, duration: duration, volume: clip.volume,
                                                  fadeIn: clip.fadeIn, fadeOut: clip.fadeOut) {
                    audioParameters.append(parameter)
                }
            }
            cursor = CMTimeAdd(cursor, duration)
        }
        for clip in project.audio where clip.start < project.duration {
            try Task.checkCancellation()
            guard let media = project.media.first(where: { $0.id == clip.mediaID }) else { continue }
            let asset = AVURLAsset(url: URL(fileURLWithPath: media.path))
            guard let source = try await asset.loadTracks(withMediaType: .audio).first else {
                throw ProjectError.invalid("No audio track in \(media.name).")
            }
            let duration = min(clip.duration, project.duration - clip.start)
            if let parameter = try await insertAudio(source, into: composition,
                                              range: CMTimeRange(start: time(clip.sourceIn), duration: time(duration)),
                                              at: time(clip.start), duration: time(duration), volume: clip.volume,
                                              fadeIn: clip.fadeIn, fadeOut: clip.fadeOut) {
                audioParameters.append(parameter)
            }
        }
        let video = AVMutableVideoComposition()
        video.customVideoCompositorClass = FrameCompositor.self
        video.renderSize = size
        video.frameDuration = CMTime(value: 1, timescale: 30)
        video.instructions = instructions
        let mix = AVMutableAudioMix()
        mix.inputParameters = audioParameters
        return RenderBundle(composition: composition, videoComposition: video, audioMix: mix)
    }

    private static func insertAudio(_ source: AVAssetTrack, into composition: AVMutableComposition,
                                    range: CMTimeRange, at start: CMTime, duration: CMTime,
                                    volume: Double, fadeIn: Double, fadeOut: Double) async throws -> AVMutableAudioMixInputParameters? {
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
        let parameters = AVMutableAudioMixInputParameters(track: track)
        parameters.audioTimePitchAlgorithm = .spectral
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

    private static func time(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 600) }
}