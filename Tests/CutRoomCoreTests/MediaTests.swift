import XCTest
import AVFoundation
import ImageIO
import UniformTypeIdentifiers
@testable import CutRoomCore

final class MediaTests: XCTestCase {
    func temporaryDirectory() throws -> URL {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let directory = root.appendingPathComponent(".build/test-media/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    func testPortableSaveReplaceAndReopen() throws {
        let directory = try temporaryDirectory()
        let source = directory.appendingPathComponent("source.mov")
        try Data("fixture".utf8).write(to: source)
        var project = Project()
        let media = MediaItem(name: "Source", path: source.path, duration: 2, kind: .video)
        project.media = [media]
        project.clips = [Clip(mediaID: media.id, sourceOut: 2)]
        let package = directory.appendingPathComponent("Film.cutroom")
        try ProjectStorage.save(project, to: package)
        var loaded = try ProjectStorage.load(from: package)
        XCTAssertEqual(loaded.clips, project.clips)
        XCTAssertTrue(loaded.media[0].path.hasPrefix(package.path))
        loaded.name = "Updated"
        try ProjectStorage.save(loaded, to: package)
        try FileManager.default.removeItem(at: source)
        XCTAssertEqual(try ProjectStorage.load(from: package).name, "Updated")
        XCTAssertTrue(FileManager.default.fileExists(atPath: loaded.media[0].path))
        var broken = loaded
        broken.media[0].path = directory.appendingPathComponent("missing.mov").path
        XCTAssertThrowsError(try ProjectStorage.save(broken, to: package))
        XCTAssertEqual(try ProjectStorage.load(from: package).name, "Updated", "Failed save must preserve the previous project")
    }

    func testPathTraversalIsRejected() throws {
        let directory = try temporaryDirectory()
        var project = Project()
        project.media = [MediaItem(name: "Bad", path: "../outside.mov", duration: 2, kind: .video)]
        try JSONEncoder().encode(project).write(to: directory.appendingPathComponent("project.json"))
        XCTAssertThrowsError(try ProjectStorage.load(from: directory))
    }

    @MainActor
    func testRealExportWithEffectsSpeedTitlesAndAudio() async throws {
        let directory = try temporaryDirectory()
        let source = directory.appendingPathComponent("source.mov")
        try await DemoMedia.create(at: source, seconds: 2, width: 320, height: 180)
        let sourceGenerator = AVAssetImageGenerator(asset: AVURLAsset(url: source))
        let sourceFrame = try await sourceGenerator.image(at: CMTime(seconds: 0.4, preferredTimescale: 600)).image
        XCTAssertGreaterThan(Set(sourceFrame.dataProvider!.data! as Data).count, 25, "Source fixture must not be blank")
        let audioURL = directory.appendingPathComponent("tone.wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
        let samples = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 88200)!
        samples.frameLength = 88200
        for index in 0..<88200 { samples.floatChannelData![0][index] = Float(sin(Double(index) * 440 * 2 * .pi / 44100) * 0.1) }
        do {
            let file = try AVAudioFile(forWriting: audioURL, settings: format.settings)
            try file.write(from: samples)
        }
        var project = Project()
        let media = MediaItem(name: "Demo", path: source.path, duration: 2, kind: .video)
        let audio = MediaItem(name: "Tone", path: audioURL.path, duration: 2, kind: .audio)
        project.media = [media, audio]
        var clip = Clip(mediaID: media.id, sourceOut: 2)
        clip.sourceIn = 0.2
        clip.speed = 2
        clip.look = .monochrome
        clip.title = "An original film"
        clip.fadeIn = 0.1
        project.clips = [clip]
        var soundtrack = AudioClip(mediaID: audio.id, sourceOut: 2)
        soundtrack.fadeIn = 0.1
        soundtrack.fadeOut = 0.1
        project.audio = [soundtrack]
        let bundle = try await CompositionBuilder.build(project, renderScale: 1.0 / 6)
        XCTAssertEqual(bundle.composition.duration.seconds, 0.9, accuracy: 0.02)
        XCTAssertEqual(bundle.audioMix.inputParameters.count, 1)
        let output = directory.appendingPathComponent("export.mp4")
        let session = try bundle.exporter(to: output)
        await session.export()
        XCTAssertEqual(session.status, .completed, session.error?.localizedDescription ?? "Export failed")
        let asset = AVURLAsset(url: output)
        let duration = try await asset.load(.duration)
        XCTAssertEqual(duration.seconds, 0.9, accuracy: 0.08)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(tracks.count, 1)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let frame = try await generator.image(at: CMTime(seconds: 0.4, preferredTimescale: 600)).image
        XCTAssertEqual(frame.width, 320)
        XCTAssertEqual(frame.height, 180)
        let data = frame.dataProvider!.data! as Data
        XCTAssertGreaterThan(Set(data).count, 25, "Rendered frame should contain visible image content")
        let pixels = rgba(frame)
        let chroma = stride(from: 0, to: pixels.count, by: 4).map { abs(Int(pixels[$0]) - Int(pixels[$0 + 1])) + abs(Int(pixels[$0 + 1]) - Int(pixels[$0 + 2])) }
        XCTAssertLessThan(Double(chroma.reduce(0, +)) / Double(chroma.count), 5, "Monochrome filter must remove chroma")
        let whitePixels = stride(from: 0, to: pixels.count, by: 4).filter { pixels[$0] > 230 && pixels[$0 + 1] > 230 && pixels[$0 + 2] > 230 }
        XCTAssertGreaterThan(whitePixels.count, 10, "Title must render white glyphs")
        let reader = try AVAssetReader(asset: asset)
        let audioOutput = AVAssetReaderTrackOutput(track: tracks[0], outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM])
        reader.add(audioOutput)
        XCTAssertTrue(reader.startReading())
        XCTAssertNotNil(audioOutput.copyNextSampleBuffer(), "Export must contain decodable audio samples")
    }

    @MainActor
    func testReverseVideoAndAudioRespectTheSelectedTrim() async throws {
        let directory = try temporaryDirectory()
        let videoURL = directory.appendingPathComponent("moving.mov")
        try await DemoMedia.create(at: videoURL, seconds: 2, width: 320, height: 180)
        let audioURL = directory.appendingPathComponent("rising-tone.wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
        let tone = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 96_000)!
        tone.frameLength = 96_000
        for index in 0..<Int(tone.frameLength) {
            let amplitude = Double(index) / Double(tone.frameLength)
            tone.floatChannelData![0][index] = Float(sin(Double(index) * 440 * 2 * .pi / 48_000) * amplitude * 0.5)
        }
        try AVAudioFile(forWriting: audioURL, settings: format.settings).write(from: tone)
        let source = AVURLAsset(url: videoURL)
        let audio = AVURLAsset(url: audioURL)
        let combined = AVMutableComposition()
        let videoTrack = try XCTUnwrap(combined.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid))
        let audioTrack = try XCTUnwrap(combined.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid))
        let sourceVideos = try await source.loadTracks(withMediaType: .video)
        let sourceAudios = try await audio.loadTracks(withMediaType: .audio)
        let sourceVideo = try XCTUnwrap(sourceVideos.first)
        let sourceAudio = try XCTUnwrap(sourceAudios.first)
        try videoTrack.insertTimeRange(CMTimeRange(start: .zero, duration: CMTime(seconds: 2, preferredTimescale: 600)), of: sourceVideo, at: .zero)
        try audioTrack.insertTimeRange(CMTimeRange(start: .zero, duration: CMTime(seconds: 2, preferredTimescale: 600)), of: sourceAudio, at: .zero)
        let combinedURL = directory.appendingPathComponent("combined.mov")
        let fixtureExport = try XCTUnwrap(AVAssetExportSession(asset: combined, presetName: AVAssetExportPresetPassthrough))
        fixtureExport.outputURL = combinedURL
        fixtureExport.outputFileType = .mov
        await fixtureExport.export()
        XCTAssertEqual(fixtureExport.status, .completed, fixtureExport.error?.localizedDescription ?? "Could not create test media")

        let trim = CMTimeRange(start: CMTime(seconds: 0.25, preferredTimescale: 600), end: CMTime(seconds: 1.75, preferredTimescale: 600))
        let reversed = try await ReversedMediaCache.media(at: combinedURL, range: trim)
        let reversedAudio = try AVAudioFile(forReading: XCTUnwrap(reversed.audioURL))
        let samples = AVAudioPCMBuffer(pcmFormat: reversedAudio.processingFormat, frameCapacity: AVAudioFrameCount(reversedAudio.length))!
        try reversedAudio.read(into: samples)
        let channel = try XCTUnwrap(samples.floatChannelData).pointee
        func meanAbsolute(_ range: Range<Int>) -> Double {
            range.reduce(0) { $0 + abs(Double(channel[$1])) } / Double(range.count)
        }
        XCTAssertGreaterThan(meanAbsolute(0..<4000), meanAbsolute((Int(samples.frameLength) - 4000)..<Int(samples.frameLength)) * 4,
                             "Reversed audio should begin with the source trim's loud end")

        var project = Project()
        let media = MediaItem(name: "Combined", path: combinedURL.path, duration: 2, kind: .video)
        project.media = [media]
        var clip = Clip(mediaID: media.id, sourceOut: 1.75)
        clip.sourceIn = 0.25
        clip.speed = 1.5
        clip.isReversed = true
        project.clips = [clip]
        let bundle = try await CompositionBuilder.build(project, renderScale: 1.0 / 6)
        let rendered = AVAssetImageGenerator(asset: bundle.composition)
        rendered.videoComposition = bundle.videoComposition
        let sourceFrames = AVAssetImageGenerator(asset: AVURLAsset(url: combinedURL))
        let first = try await rendered.image(at: CMTime(seconds: 0.05, preferredTimescale: 600)).image
        let last = try await rendered.image(at: CMTime(seconds: 0.95, preferredTimescale: 600)).image
        let sourceAtEnd = try await sourceFrames.image(at: CMTime(seconds: 1.65, preferredTimescale: 600)).image
        let sourceAtStart = try await sourceFrames.image(at: CMTime(seconds: 0.35, preferredTimescale: 600)).image
        func imageDifference(_ lhs: CGImage, _ rhs: CGImage) -> Double {
            let left = rgba(lhs)
            let right = rgba(rhs)
            return zip(left, right).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(left.count)
        }
        XCTAssertLessThan(imageDifference(first, sourceAtEnd), imageDifference(first, sourceAtStart),
                          "The reversed clip should start near the selected source range's end")
        XCTAssertLessThan(imageDifference(last, sourceAtStart), imageDifference(last, sourceAtEnd),
                          "The reversed clip should finish near the selected source range's start")
    }

    @MainActor
    func testRangeInsertionSaveReopenAndRenderedBoundaries() async throws {
        let directory = try temporaryDirectory()
        let source = directory.appendingPathComponent("source.mov")
        try await DemoMedia.create(at: source, seconds: 6, width: 320, height: 180)
        var baseline = Project()
        let media = MediaItem(name: "Original fixture", path: source.path, duration: 6, kind: .video)
        baseline.media = [media]
        var clip = Clip(mediaID: media.id, sourceOut: 5)
        clip.sourceIn = 1
        clip.speed = 2
        clip.exposure = 1
        var tail = Clip(mediaID: media.id, sourceOut: 2)
        tail.exposure = -1
        baseline.clips = [clip, tail]
        baseline.transitions = [ClipTransition(from: clip.id, to: tail.id, durationFrames: 15)]
        baseline.lyrics = [LyricTrack(clipID: clip.id, cues: [LyricCue(start: 2, end: 4, text: "ORIGINAL WORDS")])]
        var inserted = baseline
        try inserted.insertVideoRange(mediaID: media.id, sourceIn: 4, sourceOut: 4.5, at: 0.75)
        XCTAssertNil(try XCTUnwrap(inserted.clips[0].framingKeyframes?.last).linkID,
                     "Insertion separates the split halves, so their old boundary must be unlinked before saving")
        XCTAssertNil(try XCTUnwrap(inserted.clips[2].framingKeyframes?.first).linkID)
        let package = directory.appendingPathComponent("Insertion.cutroom")
        try ProjectStorage.save(inserted, to: package)
        let reopened = try ProjectStorage.load(from: package)
        XCTAssertEqual(reopened.clips, inserted.clips)
        XCTAssertEqual(reopened.lyrics, inserted.lyrics)
        XCTAssertEqual(reopened.transitions, inserted.transitions)
        XCTAssertEqual(reopened.version, Project.currentVersion)
        var rangeOnly = Project()
        rangeOnly.media = reopened.media
        rangeOnly.clips = [reopened.clips[1]]

        func generator(_ bundle: RenderBundle) -> AVAssetImageGenerator {
            let result = AVAssetImageGenerator(asset: bundle.composition)
            result.videoComposition = bundle.videoComposition
            result.requestedTimeToleranceBefore = .zero
            result.requestedTimeToleranceAfter = .zero
            return result
        }
        for fps in [24, 25, 30, 60] {
            var settings = ExportPreset.whatsapp.settings
            settings.resolution = 360
            settings.frameRate = fps
            let oldBundle = try await CompositionBuilder.build(baseline, exportSettings: settings)
            let rangeBundle = try await CompositionBuilder.build(rangeOnly, exportSettings: settings)
            let bundle = try await CompositionBuilder.build(reopened, exportSettings: settings)
            XCTAssertEqual(bundle.composition.duration.seconds, 4, accuracy: 1.0 / 600)
            let transitionInstructions = bundle.videoComposition.instructions.compactMap { $0 as? FrameInstruction }.filter { $0.transition != nil }
            XCTAssertEqual(transitionInstructions.count, 1)
            XCTAssertEqual(try XCTUnwrap(transitionInstructions.first).timeRange.duration.seconds, 0.5, accuracy: 1.0 / 600)
            let output = directory.appendingPathComponent("inserted-\(fps).mp4")
            try await MovieExporter().write(bundle, to: output, settings: settings) { _ in }
            let asset = AVURLAsset(url: output)
            let duration = try await asset.load(.duration)
            XCTAssertEqual(duration.seconds, 4, accuracy: 1.0 / Double(fps))
            let tracks = try await asset.loadTracks(withMediaType: .video)
            let track = try XCTUnwrap(tracks.first)
            let rate = try await track.load(.nominalFrameRate)
            XCTAssertEqual(rate, Float(fps), accuracy: 0.1)
            let oldFrames = generator(oldBundle)
            let rangeFrames = generator(rangeBundle)
            let exported = AVAssetImageGenerator(asset: asset)
            exported.requestedTimeToleranceBefore = .zero
            exported.requestedTimeToleranceAfter = .zero
            let frameRate = Double(fps)
            let frames = [floor(0.75 * frameRate) - 1, ceil(0.75 * frameRate) + 1,
                          floor(1.25 * frameRate) - 1, ceil(1.25 * frameRate) + 1,
                          round(2.25 * frameRate), round(3.2 * frameRate)]
            for frame in frames {
                let time = frame / frameRate
                let inRange = time >= 0.75 && time < 1.25
                let reference = inRange ? rangeFrames : oldFrames
                let referenceTime = inRange ? time - 0.75 : (time < 0.75 ? time : time - 0.5)
                let expected = rgba(try await reference.image(at: CMTime(seconds: referenceTime, preferredTimescale: 600)).image)
                let actual = rgba(try await exported.image(at: CMTime(seconds: time, preferredTimescale: 600)).image)
                XCTAssertEqual(actual.count, expected.count)
                let difference = zip(expected, actual).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(expected.count)
                XCTAssertLessThan(difference, 8, "Insertion changed source/lyric/transition pixels at \(time)s, \(fps) fps")
            }
        }
    }

    @MainActor
    func testConfiguredMovieExport() async throws {
        let directory = try temporaryDirectory()
        let source = directory.appendingPathComponent("source.mov")
        try await DemoMedia.create(at: source, seconds: 1, width: 320, height: 180)
        var project = Project()
        let media = MediaItem(name: "Source", path: source.path, duration: 1, kind: .video)
        project.media = [media]
        project.clips = [Clip(mediaID: media.id, sourceOut: 1)]
        project.clips[0].title = "EXPORT CHECK"
        let toneURL = directory.appendingPathComponent("tone.wav")
        let toneFormat = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1))
        let samples = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: toneFormat, frameCapacity: 44100))
        samples.frameLength = 44100
        for index in 0..<44100 { samples.floatChannelData![0][index] = Float(sin(Double(index) * 440 * 2 * .pi / 44100) * 0.1) }
        do { let file = try AVAudioFile(forWriting: toneURL, settings: toneFormat.settings); try file.write(from: samples) }
        let music = MediaItem(name: "Tone", path: toneURL.path, duration: 1, kind: .audio)
        project.media.append(music)
        project.audio = [AudioClip(mediaID: music.id, sourceOut: 1)]
        for format in ExportFormat.allCases where format != .gif {
            var settings = ExportPreset.whatsapp.settings
            settings.format = format
            settings.frameRate = 24
            let bundle = try await CompositionBuilder.build(project, exportSettings: settings)
            let output = directory.appendingPathComponent("\(try XCTUnwrap(format.codec).rawValue)-\(format.fileExtension).\(format.fileExtension)")
            try await MovieExporter().write(bundle, to: output, settings: settings) { _ in }
            let asset = AVURLAsset(url: output)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            let track = try XCTUnwrap(tracks.first)
            let size = try await track.load(.naturalSize)
            XCTAssertEqual(size, CGSize(width: 854, height: 480))
            let fps = try await track.load(.nominalFrameRate)
            XCTAssertEqual(fps, 24, accuracy: 0.1)
            let descriptions = try await track.load(.formatDescriptions)
            let codec = CMFormatDescriptionGetMediaSubType(try XCTUnwrap(descriptions.first))
            XCTAssertEqual(codec, format == .hevc ? kCMVideoCodecType_HEVC : format == .proRes ? kCMVideoCodecType_AppleProRes422LT : kCMVideoCodecType_H264)
            let duration = try await asset.load(.duration)
            XCTAssertEqual(duration.seconds, 1, accuracy: 0.08)
            let audioTracks = try await asset.loadTracks(withMediaType: .audio)
            XCTAssertEqual(audioTracks.count, 1)
            let audioDescriptions = try await XCTUnwrap(audioTracks.first).load(.formatDescriptions)
            XCTAssertEqual(CMFormatDescriptionGetMediaSubType(try XCTUnwrap(audioDescriptions.first)), kAudioFormatMPEG4AAC)
            let expectedRMS = try audioRMS(bundle, from: 0.3, to: 0.7, channels: 2)
            XCTAssertEqual(try audioRMS(asset: asset, tracks: audioTracks, mix: nil, from: 0.3, to: 0.7, channels: 2), expectedRMS, accuracy: 0.01)
            let image = try await AVAssetImageGenerator(asset: asset).image(at: CMTime(seconds: 0.5, preferredTimescale: 600)).image
            XCTAssertGreaterThan(Set(rgba(image)).count, 25)
        }
    }

    @MainActor
    func testAnimatedGIFExportContainsRenderedFrames() async throws {
        let directory = try temporaryDirectory()
        let source = directory.appendingPathComponent("source.mov")
        try await DemoMedia.create(at: source, seconds: 1, width: 320, height: 180)
        var project = Project()
        let media = MediaItem(name: "Source", path: source.path, duration: 1, kind: .video)
        project.media = [media]
        project.clips = [Clip(mediaID: media.id, sourceOut: 1)]
        var settings = ExportPreset.whatsapp.settings
        settings.format = .gif
        settings.resolution = 360
        settings.frameRate = 24
        let bundle = try await CompositionBuilder.build(project, exportSettings: settings)
        let output = directory.appendingPathComponent("animated.gif")
        try await MovieExporter().write(bundle, to: output, settings: settings) { _ in }

        let sourceGIF = try XCTUnwrap(CGImageSourceCreateWithURL(output as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetType(sourceGIF) as String?, UTType.gif.identifier)
        XCTAssertGreaterThanOrEqual(CGImageSourceGetCount(sourceGIF), 20)
        let firstFrame = try XCTUnwrap(CGImageSourceCreateImageAtIndex(sourceGIF, 0, nil))
        XCTAssertEqual(firstFrame.width, 640)
        XCTAssertEqual(firstFrame.height, 360)
        XCTAssertGreaterThan(Set(rgba(firstFrame)).count, 25)
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(sourceGIF, 0, nil) as? [CFString: Any])
        let gifProperties = try XCTUnwrap(properties[kCGImagePropertyGIFDictionary] as? [CFString: Any])
        let delay = try XCTUnwrap(gifProperties[kCGImagePropertyGIFDelayTime] as? Double)
        XCTAssertEqual(delay, 1.0 / 24.0, accuracy: 0.005)
        XCTAssertTrue(settings.estimatedBytes(duration: 1, canvas: .landscape).isNaN)
    }

    @MainActor
    func testSmallGIFExportAndSwitchingToMovie() async throws {
        let directory = try temporaryDirectory()
        let source = directory.appendingPathComponent("source.mov")
        try await DemoMedia.create(at: source, seconds: 1, width: 320, height: 180)
        var project = Project()
        let media = MediaItem(name: "Source", path: source.path, duration: 1, kind: .video)
        project.media = [media]
        project.clips = [Clip(mediaID: media.id, sourceOut: 1)]
        var settings = ExportSettings()
        settings.selectFormat(.gif)
        settings.resolution = 64
        settings.frameRate = 10
        let bundle = try await CompositionBuilder.build(project, exportSettings: settings)
        let output = directory.appendingPathComponent("small.gif")
        try await MovieExporter().write(bundle, to: output, settings: settings) { _ in }

        let gif = try XCTUnwrap(CGImageSourceCreateWithURL(output as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetCount(gif), 10)
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(gif, 0, nil))
        XCTAssertEqual(image.width, 114)
        XCTAssertEqual(image.height, 64)
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(gif, 0, nil) as? [CFString: Any])
        let gifProperties = try XCTUnwrap(properties[kCGImagePropertyGIFDictionary] as? [CFString: Any])
        XCTAssertEqual(try XCTUnwrap(gifProperties[kCGImagePropertyGIFDelayTime] as? Double), 0.1, accuracy: 0.005)

        var invalidMovie = settings
        invalidMovie.format = .mp4
        XCTAssertThrowsError(try invalidMovie.validate())
        settings.selectFormat(.mp4)
        XCTAssertEqual(settings.resolution, 360)
        XCTAssertEqual(settings.frameRate, 24)
        XCTAssertNoThrow(try settings.validate())
        settings.resolution = 720
        settings.frameRate = 30
        settings.selectFormat(.gif)
        settings.selectFormat(.mov)
        XCTAssertEqual(settings.resolution, 720)
        XCTAssertEqual(settings.frameRate, 30)
    }

    @MainActor
    func testExportPresetSizesFramingAndCompression() async throws {
        let directory = try temporaryDirectory()
        let source = directory.appendingPathComponent("source.mov")
        try await DemoMedia.create(at: source, seconds: 1, width: 960, height: 540)
        var project = Project()
        let media = MediaItem(name: "Source", path: source.path, duration: 1, kind: .video)
        project.media = [media]
        project.clips = [Clip(mediaID: media.id, sourceOut: 1)]
        var fileSizes: [ExportPreset: Int] = [:]
        for (index, preset) in ExportPreset.allCases.enumerated() {
            let settings = preset.settings
            try settings.validate()
            let bundle = try await CompositionBuilder.build(project, exportSettings: settings)
            let destination = directory.appendingPathComponent("preset-\(index).\(settings.format.fileExtension)")
            try await MovieExporter().write(bundle, to: destination, settings: settings) { _ in }
            let asset = AVURLAsset(url: destination)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            let size = try await XCTUnwrap(tracks.first).load(.naturalSize)
            XCTAssertEqual(size, settings.size(for: .landscape), preset.rawValue)
            fileSizes[preset] = try destination.resourceValues(forKeys: [.fileSizeKey]).fileSize
            XCTAssertGreaterThan(fileSizes[preset] ?? 0, 1000)
        }
        XCTAssertLessThan(try XCTUnwrap(fileSizes[.whatsapp]), try XCTUnwrap(fileSizes[.fullHD]))
        var settings = ExportPreset.instagram.settings
        settings.resolution = 360
        settings.frameRate = 60
        var edgeLevels: [Double] = []
        for fill in [false, true] {
            settings.fillFrame = fill
            let bundle = try await CompositionBuilder.build(project, exportSettings: settings)
            let output = directory.appendingPathComponent("fill-\(fill).mp4")
            try await MovieExporter().write(bundle, to: output, settings: settings) { _ in }
            let asset = AVURLAsset(url: output)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            let fps = try await XCTUnwrap(tracks.first).load(.nominalFrameRate)
            XCTAssertEqual(fps, 60, accuracy: 0.1)
            let image = try await AVAssetImageGenerator(asset: asset).image(at: CMTime(seconds: 0.5, preferredTimescale: 600)).image
            let pixels = rgba(image)
            let offset = (image.width * image.height / 10 + image.width / 2) * 4
            edgeLevels.append(pixels[offset..<offset + 3].reduce(0.0) { $0 + Double($1) } / 3)
        }
        XCTAssertLessThan(edgeLevels[0], 5, "Fit must preserve the landscape source with letterboxing")
        XCTAssertGreaterThan(edgeLevels[1], 15, "Fill must crop the source to cover the portrait canvas")
        XCTAssertEqual(project.format, .landscape)
        XCTAssertEqual(ExportPreset.whatsapp.settings.estimatedBytes(duration: 60, canvas: .landscape), 8_466_600, accuracy: 1)
        for canvas in CanvasFormat.allCases {
            for preset in ExportPreset.allCases {
                let size = preset.settings.size(for: canvas)
                XCTAssertEqual(Int(size.width) % 2, 0)
                XCTAssertEqual(Int(size.height) % 2, 0)
            }
        }
        settings.videoMbps = .nan
        XCTAssertThrowsError(try settings.validate())
    }

    @MainActor
    func testPortraitMultiClipPreviewMatchesExport() async throws {
        let directory = try temporaryDirectory()
        let source = directory.appendingPathComponent("portrait.mov")
        try await DemoMedia.create(at: source, seconds: 2, width: 320, height: 180, rotated: true)
        var project = Project()
        project.format = .portrait
        let media = MediaItem(name: "Portrait", path: source.path, duration: 2, kind: .video)
        project.media = [media]
        var first = Clip(mediaID: media.id, sourceOut: 1.2)
        first.sourceIn = 0.2
        first.speed = 2
        var second = Clip(mediaID: media.id, sourceOut: 2)
        second.sourceIn = 1.2
        second.speed = 0.5
        second.look = .monochrome
        second.title = "Portrait"
        second.fadeIn = 5
        second.fadeOut = 5
        project.clips = [first, second]
        let bundle = try await CompositionBuilder.build(project, renderScale: 1.0 / 6)
        XCTAssertEqual(bundle.composition.duration.seconds, 2.1, accuracy: 0.02)
        let output = directory.appendingPathComponent("portrait.mp4")
        let exporter = try bundle.exporter(to: output)
        await exporter.export()
        XCTAssertEqual(exporter.status, .completed, exporter.error?.localizedDescription ?? "Export failed")
        let preview = AVAssetImageGenerator(asset: bundle.composition)
        preview.videoComposition = bundle.videoComposition
        preview.requestedTimeToleranceBefore = .zero
        preview.requestedTimeToleranceAfter = .zero
        let exported = AVAssetImageGenerator(asset: AVURLAsset(url: output))
        exported.requestedTimeToleranceBefore = .zero
        exported.requestedTimeToleranceAfter = .zero
        for seconds in [0.2, 1.3] {
            let time = CMTime(seconds: seconds, preferredTimescale: 600)
            let previewFrame = try await preview.image(at: time).image
            let exportFrame = try await exported.image(at: time).image
            XCTAssertEqual(exportFrame.width, 180)
            XCTAssertEqual(exportFrame.height, 320)
            let previewPixels = rgba(previewFrame)
            let exportPixels = rgba(exportFrame)
            let difference = zip(previewPixels, exportPixels).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(previewPixels.count)
            XCTAssertLessThan(difference, 8, "Preview and export should agree within compression tolerance")
            let center = (160 * 180 + 90) * 4
            XCTAssertGreaterThan(exportPixels[center], 15, "Speed-adjusted fades should still reach visible brightness")
            XCTAssertGreaterThan(exportPixels[4 * 180 * 10], 15, "Rotated portrait should fill the canvas, not letterbox at the top")
        }
    }

    @MainActor
    func testFractionalTrimAndSpeedProduceContinuousVideoInstructions() async throws {
        let directory = try temporaryDirectory()
        let source = directory.appendingPathComponent("fractional-timing.mov")
        try await DemoMedia.create(at: source, seconds: 6, width: 160, height: 90)
        var project = Project()
        let media = MediaItem(name: "Fractional timing", path: source.path, duration: 6, kind: .video)
        project.media = [media]
        project.clips = [Clip(mediaID: media.id, sourceOut: 5.725977604166669),
                         Clip(mediaID: media.id, sourceOut: 1.6336)]
        for speed in [0.5, 0.73, 1, 1.37, 2] {
            for frames in [0, 1, 12, 13] {
                project.clips[1].speed = speed
                guard frames <= project.maximumTransitionFrames(after: project.clips[0].id) else { continue }
                project.transitions = frames == 0 ? [] : [ClipTransition(from: project.clips[0].id, to: project.clips[1].id,
                                                                        style: .blurDissolve, durationFrames: frames)]
                let bundle = try await CompositionBuilder.build(project, renderScale: 1.0 / 12)
                let context = "speed=\(speed), transitionFrames=\(frames)"
                var end = CMTime.zero
                for instruction in bundle.videoComposition.instructions {
                    XCTAssertEqual(CMTimeCompare(instruction.timeRange.start, end), 0, "No instruction gap or overlap: \(context)")
                    end = CMTimeRangeGetEnd(instruction.timeRange)
                    for trackID in instruction.requiredSourceTrackIDs ?? [] {
                        let track = try XCTUnwrap(bundle.composition.track(withTrackID: (trackID as! NSNumber).int32Value))
                        let occupied = try XCTUnwrap(track.segments.first { !$0.isEmpty })
                        XCTAssertGreaterThanOrEqual(CMTimeCompare(instruction.timeRange.start, occupied.timeMapping.target.start), 0, context)
                        XCTAssertLessThanOrEqual(CMTimeCompare(end, CMTimeRangeGetEnd(occupied.timeMapping.target)), 0, context)
                    }
                }
                XCTAssertEqual(CMTimeCompare(end, bundle.composition.duration), 0, "Instructions cover the entire composition: \(context)")
                let valid = try await bundle.videoComposition.isValid(for: bundle.composition,
                    timeRange: CMTimeRange(start: .zero, duration: bundle.composition.duration), validationDelegate: nil)
                XCTAssertTrue(valid, context)
            }
        }

        project.clips[1].speed = 0.5
        project.transitions = [ClipTransition(from: project.clips[0].id, to: project.clips[1].id, style: .blurDissolve, durationFrames: 12)]
        let package = directory.appendingPathComponent("Fractional.cutroom")
        try ProjectStorage.save(project, to: package)
        let reopened = try ProjectStorage.load(from: package)
        XCTAssertEqual(reopened.clips, project.clips)
        XCTAssertEqual(reopened.transitions, project.transitions)
        let bundle = try await CompositionBuilder.build(reopened, renderScale: 1.0 / 12)
        let preview = AVAssetImageGenerator(asset: bundle.composition)
        preview.videoComposition = bundle.videoComposition
        preview.requestedTimeToleranceBefore = .zero
        preview.requestedTimeToleranceAfter = .zero
        let output = directory.appendingPathComponent("fractional-export.mp4")
        let exporter = try bundle.exporter(to: output)
        await exporter.export()
        XCTAssertEqual(exporter.status, .completed, exporter.error?.localizedDescription ?? "Export failed")
        let exported = AVAssetImageGenerator(asset: AVURLAsset(url: output))
        for seconds in [0.5, 5.35, 5.6, 6.2, 8.4] {
            let time = CMTime(seconds: seconds, preferredTimescale: 600)
            for generator in [preview, exported] {
                let frame = try await generator.image(at: time).image
                XCTAssertGreaterThan(Set(frame.dataProvider!.data! as Data).count, 25, "Visible frame at \(seconds)")
            }
        }
    }

    @MainActor
    func testTransitionPixelsAndExportAgreement() async throws {
        let directory = try temporaryDirectory()
        let source = directory.appendingPathComponent("transition.mov")
        try await DemoMedia.create(at: source, seconds: 2, width: 320, height: 180)
        for style in TransitionStyle.allCases {
            var project = Project()
            let media = MediaItem(name: "Landscape", path: source.path, duration: 2, kind: .video)
            project.media = [media]
            var first = Clip(mediaID: media.id, sourceOut: 2)
            first.exposure = 1
            var second = Clip(mediaID: media.id, sourceOut: 2)
            second.exposure = -2
            project.clips = [first, second]
            project.transitions = [ClipTransition(from: first.id, to: second.id, style: style, durationFrames: 18)]
            let bundle = try await CompositionBuilder.build(project, renderScale: 1.0 / 6)
            XCTAssertEqual(bundle.composition.duration.seconds, 3.4, accuracy: 0.001)
            let preview = AVAssetImageGenerator(asset: bundle.composition)
            preview.videoComposition = bundle.videoComposition
            preview.requestedTimeToleranceBefore = .zero
            preview.requestedTimeToleranceAfter = .zero
            let url = directory.appendingPathComponent("\(style.rawValue).mp4")
            let session = try bundle.exporter(to: url)
            await session.export()
            XCTAssertEqual(session.status, .completed, session.error?.localizedDescription ?? "Export failed")
            let exported = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            exported.requestedTimeToleranceBefore = .zero
            exported.requestedTimeToleranceAfter = .zero
            for seconds in [1.4, 1.5, 1.7, 1.9, 2, 3.3] {
                let time = CMTime(seconds: seconds, preferredTimescale: 600)
                let expected = rgba(try await preview.image(at: time).image)
                let actual = rgba(try await exported.image(at: time).image)
                let difference = zip(expected, actual).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(expected.count)
                XCTAssertLessThan(difference, 8, "\(style.name) preview/export mismatch at \(seconds)")
            }
            let midpoint = rgba(try await preview.image(at: CMTime(seconds: 1.7, preferredTimescale: 600)).image)
            let mean = stride(from: 0, to: midpoint.count, by: 4).reduce(0.0) { $0 + Double(midpoint[$1]) } / Double(midpoint.count / 4)
            switch style {
            case .dipBlack: XCTAssertLessThan(mean, 30)
            case .dipWhite: XCTAssertGreaterThan(mean, 235)
            case .dissolve:
                let before = rgba(try await preview.image(at: CMTime(seconds: 1, preferredTimescale: 600)).image)
                let after = rgba(try await preview.image(at: CMTime(seconds: 2.5, preferredTimescale: 600)).image)
                let beforeMean = stride(from: 0, to: before.count, by: 4).reduce(0.0) { $0 + Double(before[$1]) } / Double(before.count / 4)
                let afterMean = stride(from: 0, to: after.count, by: 4).reduce(0.0) { $0 + Double(after[$1]) } / Double(after.count / 4)
                XCTAssertGreaterThan(mean, afterMean + 10)
                XCTAssertLessThan(mean, beforeMean - 10)
            default:
                XCTAssertGreaterThan(mean, 10, "\(style.name) must retain visible source content")
                XCTAssertLessThan(mean, 245)
            }
        }
    }

    @MainActor
    func testLiveAudioMixKeepsExistingTrackMapping() async throws {
        let directory = try temporaryDirectory()
        let silentURL = directory.appendingPathComponent("silent.mov")
        try await DemoMedia.create(at: silentURL, seconds: 3, width: 160, height: 90)
        let toneURL = directory.appendingPathComponent("tone.wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
        let samples = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100)!
        samples.frameLength = 44100
        for index in 0..<44100 { samples.floatChannelData![0][index] = Float(sin(Double(index) * 440 * 2 * .pi / 44100) * 0.1) }
        do { let file = try AVAudioFile(forWriting: toneURL, settings: format.settings); try file.write(from: samples) }
        let combined = AVMutableComposition()
        let videoAsset = AVURLAsset(url: silentURL)
        let audioAsset = AVURLAsset(url: toneURL)
        let video = try await videoAsset.loadTracks(withMediaType: .video)[0]
        let audio = try await audioAsset.loadTracks(withMediaType: .audio)[0]
        try combined.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!.insertTimeRange(
            CMTimeRange(start: .zero, duration: CMTime(seconds: 3, preferredTimescale: 600)), of: video, at: .zero)
        try combined.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!.insertTimeRange(
            CMTimeRange(start: .zero, duration: CMTime(seconds: 1, preferredTimescale: 600)), of: audio,
            at: CMTime(seconds: 0.4, preferredTimescale: 600))
        let voicedURL = directory.appendingPathComponent("late-audio.mov")
        let exporter = AVAssetExportSession(asset: combined, presetName: AVAssetExportPresetPassthrough)!
        exporter.outputURL = voicedURL
        exporter.outputFileType = .mov
        await exporter.export()
        XCTAssertEqual(exporter.status, .completed)
        let silent = MediaItem(name: "Silent", path: silentURL.path, duration: 3, kind: .video)
        let voiced = MediaItem(name: "Voiced", path: voicedURL.path, duration: 3, kind: .video)
        var project = Project()
        project.media = [silent, voiced]
        project.clips = [Clip(mediaID: silent.id, sourceOut: 1), Clip(mediaID: voiced.id, sourceOut: 3)]
        project.clips[1].speed = 1.37
        project.clips[1].volume = 0
        project.transitions = [ClipTransition(from: project.clips[0].id, to: project.clips[1].id, durationFrames: 12)]
        var overlay = OverlayClip(mediaID: voiced.id, sourceOut: 3)
        overlay.start = 1.5
        overlay.clip.speed = 0.73
        var excluded = overlay
        excluded.clip.id = UUID()
        excluded.start = 10
        project.overlays = [overlay, excluded]
        var music = AudioClip(mediaID: voiced.id, sourceOut: 3)
        music.volume = 0
        project.audio = [music]
        let bundle = try await CompositionBuilder.build(project, renderScale: 1.0 / 6)
        XCTAssertEqual(bundle.audioMix.inputParameters.count, 3, "Silent and out-of-range clips must not shift track ownership")
        let trackIDs = bundle.audioMix.inputParameters.map(\.trackID)
        let tracks = try await bundle.composition.loadTracks(withMediaType: .audio)
        for layer in 0..<3 {
            var edited = project
            if layer == 0 {
                edited.clips[1].volume = 0.6
                edited.clips[1].volumePoints = [VolumePoint(time: 0.4, gain: 0.3), VolumePoint(time: 1.4, gain: 1)]
                edited.transitions[0].audio = .linear
            } else if layer == 1 {
                edited.overlays[0].clip.volume = 0.8
                edited.overlays[0].clip.volumePoints = [VolumePoint(time: 0.4, gain: 0.8), VolumePoint(time: 1.4, gain: 0.2)]
            } else {
                edited.audio[0].volume = 0.5
                edited.audio[0].fadeIn = 1
                edited.audio[0].volumePoints = [VolumePoint(time: 0.4, gain: 0.2), VolumePoint(time: 1.4, gain: 1)]
            }
            let mix = try XCTUnwrap(bundle.updatedAudioMix(for: edited))
            XCTAssertEqual(mix.inputParameters.map(\.trackID), trackIDs)
            let rebuilt = try await CompositionBuilder.build(edited, renderScale: 1.0 / 6)
            var audible = false
            for position in [0.2, 0.6, 1.1, 1.5, 2.2, 2.6] {
                let live = try audioRMS(asset: bundle.composition, tracks: tracks, mix: mix, from: position, to: position + 0.04)
                XCTAssertEqual(live, try audioRMS(rebuilt, from: position, to: position + 0.04), accuracy: 0.001)
                audible = audible || live > 0.001
            }
            XCTAssertTrue(audible, "Each unmuted owner must reach its own composition track")
        }
        project.clips[1].speed = 1.38
        XCTAssertNil(try bundle.updatedAudioMix(for: project), "Timing changes require a new composition")
    }

    @MainActor
    func testVideoAsIndependentAudioSaveReopenAndOutput() async throws {
        let directory = try temporaryDirectory()
        let videoURL = directory.appendingPathComponent("video.mov")
        try await DemoMedia.create(at: videoURL, seconds: 2, width: 160, height: 90)
        let toneURL = directory.appendingPathComponent("tone.wav")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1))
        let samples = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 88200))
        samples.frameLength = 88200
        for index in 0..<88200 { samples.floatChannelData![0][index] = Float(sin(Double(index) * 440 * 2 * .pi / 44100) * 0.1) }
        do { let file = try AVAudioFile(forWriting: toneURL, settings: format.settings); try file.write(from: samples) }
        let combined = AVMutableComposition()
        let videoAsset = AVURLAsset(url: videoURL)
        let audioAsset = AVURLAsset(url: toneURL)
        let video = try await videoAsset.loadTracks(withMediaType: .video)[0]
        let audio = try await audioAsset.loadTracks(withMediaType: .audio)[0]
        let range = CMTimeRange(start: .zero, duration: CMTime(seconds: 2, preferredTimescale: 600))
        try combined.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!.insertTimeRange(range, of: video, at: .zero)
        try combined.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!.insertTimeRange(range, of: audio, at: .zero)
        let source = directory.appendingPathComponent("original-with-audio.mov")
        let fixtureExport = try XCTUnwrap(AVAssetExportSession(asset: combined, presetName: AVAssetExportPresetPassthrough))
        fixtureExport.outputURL = source
        fixtureExport.outputFileType = .mov
        await fixtureExport.export()
        XCTAssertEqual(fixtureExport.status, .completed, fixtureExport.error?.localizedDescription ?? "Fixture export failed")

        var project = Project()
        let media = MediaItem(name: "Original tone film", path: source.path, duration: 2, kind: .video)
        project.media = [media]
        var videoClip = Clip(mediaID: media.id, sourceOut: 2)
        videoClip.volume = 0.25
        project.clips = [videoClip]
        var soundtrack = AudioClip(mediaID: media.id, sourceOut: 2)
        soundtrack.start = 0.5
        project.audio = [soundtrack]
        try project.validate()
        let package = directory.appendingPathComponent("Audio from video.cutroom")
        try ProjectStorage.save(project, to: package)
        try FileManager.default.removeItem(at: source)
        var reopened = try ProjectStorage.load(from: package)
        XCTAssertEqual(reopened.audio, project.audio)
        XCTAssertEqual(reopened.clips, [videoClip], "Adding audio does not mute or change its video")
        XCTAssertEqual(reopened.media.count, 1, "Audio and video share the original packaged asset")
        XCTAssertEqual(reopened.media[0].kind, .video)
        XCTAssertTrue(reopened.overlays.isEmpty)
        XCTAssertEqual(reopened.duration, 2, "Audio tails do not extend the main timeline")

        let bundle = try await CompositionBuilder.build(reopened, renderScale: 1.0 / 6)
        XCTAssertEqual(bundle.audioMix.inputParameters.count, 2)
        XCTAssertEqual(try audioRMS(bundle, from: 0.18, to: 0.22), 0.0707 * 0.25, accuracy: 0.003)
        XCTAssertEqual(try audioRMS(bundle, from: 0.98, to: 1.02), 0.0707 * 0.95, accuracy: 0.003)
        let output = directory.appendingPathComponent("audio-from-video.mp4")
        let session = try bundle.exporter(to: output)
        await session.export()
        XCTAssertEqual(session.status, .completed, session.error?.localizedDescription ?? "Export failed")
        let exported = AVURLAsset(url: output)
        let tracks = try await exported.loadTracks(withMediaType: .audio)
        XCTAssertEqual(try audioRMS(asset: exported, tracks: tracks, mix: nil, from: 0.18, to: 0.22), 0.0707 * 0.25, accuracy: 0.005)
        XCTAssertEqual(try audioRMS(asset: exported, tracks: tracks, mix: nil, from: 0.98, to: 1.02), 0.0707 * 0.95, accuracy: 0.005)
        let duration = try await exported.load(.duration)
        XCTAssertEqual(duration.seconds, 2, accuracy: 0.05)
        for volume in [0.0, 0.4] {
            reopened.audio[0].volume = volume
            let adjusted = try await CompositionBuilder.build(reopened, renderScale: 1.0 / 6)
            XCTAssertEqual(try audioRMS(adjusted, from: 0.98, to: 1.02), 0.0707 * (0.25 + volume), accuracy: 0.003)
            XCTAssertEqual(reopened.clips, [videoClip])
        }
        reopened.clips = []
        let audioOnly = try await CompositionBuilder.build(reopened, renderScale: 1.0 / 6)
        XCTAssertEqual(audioOnly.composition.duration.seconds, 2.5, accuracy: 0.01)
        XCTAssertEqual(try audioRMS(audioOnly, from: 0.98, to: 1.02), 0.0707 * 0.4, accuracy: 0.003)
    }

    @MainActor
    func testTransitionAudioEnvelopes() async throws {
        let directory = try temporaryDirectory()
        let videoURL = directory.appendingPathComponent("video.mov")
        try await DemoMedia.create(at: videoURL, seconds: 2, width: 160, height: 90)
        let toneURL = directory.appendingPathComponent("tone.wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
        let samples = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 88200)!
        samples.frameLength = 88200
        for index in 0..<88200 { samples.floatChannelData![0][index] = Float(sin(Double(index) * 440 * 2 * .pi / 44100) * 0.1) }
        do { let file = try AVAudioFile(forWriting: toneURL, settings: format.settings); try file.write(from: samples) }
        let combined = AVMutableComposition()
        let videoAsset = AVURLAsset(url: videoURL)
        let audioAsset = AVURLAsset(url: toneURL)
        let video = try await videoAsset.loadTracks(withMediaType: .video)[0]
        let audio = try await audioAsset.loadTracks(withMediaType: .audio)[0]
        let range = CMTimeRange(start: .zero, duration: CMTime(seconds: 2, preferredTimescale: 600))
        try combined.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!.insertTimeRange(range, of: video, at: .zero)
        try combined.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!.insertTimeRange(range, of: audio, at: .zero)
        let source = directory.appendingPathComponent("with-audio.mov")
        let fixtureExport = AVAssetExportSession(asset: combined, presetName: AVAssetExportPresetPassthrough)!
        fixtureExport.outputURL = source
        fixtureExport.outputFileType = .mov
        await fixtureExport.export()
        XCTAssertEqual(fixtureExport.status, .completed, fixtureExport.error?.localizedDescription ?? "Fixture export failed")
        var project = Project()
        let media = MediaItem(name: "Tone film", path: source.path, duration: 2, kind: .video)
        project.media = [media]
        project.clips = [Clip(mediaID: media.id, sourceOut: 2), Clip(mediaID: media.id, sourceOut: 2)]
        project.transitions = [ClipTransition(from: project.clips[0].id, to: project.clips[1].id, durationFrames: 18)]
        for mode in TransitionAudio.allCases {
            project.transitions[0].audio = mode
            let bundle = try await CompositionBuilder.build(project, renderScale: 1.0 / 6)
            XCTAssertEqual(bundle.audioMix.inputParameters.count, 2)
            let rms = try audioRMS(bundle, from: 1.68, to: 1.72)
            XCTAssertEqual(rms, mode == .equalPower ? 0.1 : 0.0707, accuracy: 0.008, "Wrong \(mode.name) envelope")
        }
        project.transitions[0].audio = .equalPower
        project.clips[0].fadeOut = 1
        project.clips[1].fadeIn = 1
        let faded = try await CompositionBuilder.build(project, renderScale: 1.0 / 6)
        XCTAssertEqual(try audioRMS(faded, from: 1.68, to: 1.72), 0.03, accuracy: 0.005, "Clip fades and crossfade must multiply")
        project.transitions = []
        project.clips = [Clip(mediaID: media.id, sourceOut: 2)]
        for volume in [0.0, 0.3, 1, 2] {
            project.clips[0].volume = volume
            let adjusted = try await CompositionBuilder.build(project, renderScale: 1.0 / 6)
            XCTAssertEqual(try audioRMS(adjusted, from: 0.48, to: 0.52), 0.0707 * volume, accuracy: 0.005, "Source volume \(volume)")
        }
        project.clips[0].volume = 0
        var videoAutomation = project
        videoAutomation.clips[0].volume = 1
        videoAutomation.clips[0].speed = 2
        videoAutomation.clips[0].volumePoints = [VolumePoint(time: 0, gain: 0), VolumePoint(time: 2, gain: 1)]
        let fastAutomation = try await CompositionBuilder.build(videoAutomation, renderScale: 1.0 / 6)
        XCTAssertEqual(try audioRMS(fastAutomation, from: 0.48, to: 0.52), 0.03535, accuracy: 0.006)
        var insertion = videoAutomation
        insertion.clips[0].sourceIn = 0.2
        let beforeInsertion = try await CompositionBuilder.build(insertion, renderScale: 1.0 / 6)
        try insertion.insertVideoRange(mediaID: media.id, sourceIn: 0, sourceOut: 0.3, at: 0.4)
        let afterInsertion = try await CompositionBuilder.build(insertion, renderScale: 1.0 / 6)
        XCTAssertEqual(try audioRMS(afterInsertion, from: 0.18, to: 0.22), try audioRMS(beforeInsertion, from: 0.18, to: 0.22), accuracy: 0.006)
        XCTAssertEqual(try audioRMS(afterInsertion, from: 0.88, to: 0.92), try audioRMS(beforeInsertion, from: 0.58, to: 0.62), accuracy: 0.006, "Source gain must follow the retimed right half after insertion")
        videoAutomation.clips[0].speed = 1
        videoAutomation.clips[0].fadeIn = 1
        videoAutomation.clips[0].volumePoints = [VolumePoint(time: 0, gain: 1), VolumePoint(time: 1, gain: 0), VolumePoint(time: 2, gain: 1)]
        let opposingRamps = try await CompositionBuilder.build(videoAutomation, renderScale: 1.0 / 6)
        XCTAssertEqual(try audioRMS(opposingRamps, from: 0.48, to: 0.52), 0.017675, accuracy: 0.004)
        videoAutomation.clips[0].fadeIn = 0
        videoAutomation.clips[0].volumePoints = [VolumePoint(time: 0, gain: 0.5)]
        var incomingClip = videoAutomation.clips[0]
        incomingClip.id = UUID()
        videoAutomation.clips.append(incomingClip)
        videoAutomation.transitions = [ClipTransition(from: videoAutomation.clips[0].id, to: incomingClip.id, durationFrames: 18)]
        let mixedAutomation = try await CompositionBuilder.build(videoAutomation, renderScale: 1.0 / 6)
        XCTAssertEqual(try audioRMS(mixedAutomation, from: 1.68, to: 1.72), 0.05, accuracy: 0.006)
        var music = AudioClip(mediaID: media.id, sourceOut: 2)
        music.volume = 1
        music.volumePoints = [VolumePoint(time: 0, gain: 0), VolumePoint(time: 1, gain: 1), VolumePoint(time: 2, gain: 0)]
        project.audio = [music]
        let automated = try await CompositionBuilder.build(project, renderScale: 1.0 / 6)
        XCTAssertEqual(try audioRMS(automated, from: 0.48, to: 0.52), 0.03535, accuracy: 0.004)
        XCTAssertEqual(try audioRMS(automated, from: 1.48, to: 1.52), 0.03535, accuracy: 0.004)
        let musicExport = directory.appendingPathComponent("automated.mp4")
        let musicExporter = try automated.exporter(to: musicExport)
        await musicExporter.export()
        XCTAssertEqual(musicExporter.status, .completed)
        let exportedAsset = AVURLAsset(url: musicExport)
        let exportedTracks = try await exportedAsset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(try audioRMS(asset: exportedAsset, tracks: exportedTracks, mix: nil, from: 0.48, to: 0.52), 0.03535, accuracy: 0.005)
        project.audio[0].sourceIn = 0.5
        project.audio[0].start = 0.25
        project.audio[0].fadeIn = 0.5
        let trimmed = try await CompositionBuilder.build(project, renderScale: 1.0 / 6)
        XCTAssertEqual(try audioRMS(trimmed, from: 0.49, to: 0.51), 0.0707 * 0.75 * 0.5, accuracy: 0.004)
        project.audio = []
        var overlay = OverlayClip(mediaID: media.id, sourceOut: 2)
        overlay.start = 0.5
        overlay.clip.speed = 2
        overlay.clip.volume = 0.5
        overlay.clip.volumePoints = [VolumePoint(time: 0, gain: 0), VolumePoint(time: 2, gain: 1)]
        project.overlays = [overlay]
        let layeredAudio = try await CompositionBuilder.build(project, renderScale: 1.0 / 6)
        XCTAssertEqual(try audioRMS(layeredAudio, from: 0.2, to: 0.3), 0, accuracy: 0.001)
        XCTAssertEqual(try audioRMS(layeredAudio, from: 0.98, to: 1.02), 0.017675, accuracy: 0.004)
        XCTAssertEqual(try audioRMS(layeredAudio, from: 1.7, to: 1.8), 0, accuracy: 0.001)
        let overlayExport = directory.appendingPathComponent("overlay-audio.mp4")
        let overlayExporter = try layeredAudio.exporter(to: overlayExport)
        await overlayExporter.export()
        XCTAssertEqual(overlayExporter.status, .completed)
        let overlayAsset = AVURLAsset(url: overlayExport)
        let overlayTracks = try await overlayAsset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(try audioRMS(asset: overlayAsset, tracks: overlayTracks, mix: nil, from: 0.98, to: 1.02), 0.017675, accuracy: 0.005)
    }

    @MainActor
    func testConsecutivePortraitTransitionsReuseTracks() async throws {
        let directory = try temporaryDirectory()
        let source = directory.appendingPathComponent("portrait.mov")
        try await DemoMedia.create(at: source, seconds: 2, width: 320, height: 180, rotated: true)
        var project = Project()
        project.format = .portrait
        let media = MediaItem(name: "Portrait", path: source.path, duration: 2, kind: .video)
        project.media = [media]
        project.clips = (0..<3).map { _ in Clip(mediaID: media.id, sourceOut: 2) }
        project.clips[2].speed = 2
        project.transitions = [
            ClipTransition(from: project.clips[0].id, to: project.clips[1].id, style: .dissolve, durationFrames: 18),
            ClipTransition(from: project.clips[1].id, to: project.clips[2].id, style: .dipWhite, durationFrames: 15)
        ]
        let bundle = try await CompositionBuilder.build(project, renderScale: 1.0 / 6)
        XCTAssertEqual(bundle.composition.duration.seconds, 3.9, accuracy: 0.001)
        let output = directory.appendingPathComponent("consecutive.mp4")
        let exporter = try bundle.exporter(to: output)
        await exporter.export()
        XCTAssertEqual(exporter.status, .completed, exporter.error?.localizedDescription ?? "Export failed")
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: output))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        for seconds in [0.2, 1.4, 1.7, 2, 2.9, 3.1, 3.4, 3.8] {
            let frame = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
            XCTAssertEqual(frame.width, 180)
            XCTAssertEqual(frame.height, 320)
            XCTAssertGreaterThan(Set(rgba(frame)).count, 15, "Missing source content at \(seconds)")
        }
    }

    @MainActor
    func testMusicOnlyLyricVideoExport() async throws {
        let directory = try temporaryDirectory()
        let source = directory.appendingPathComponent("music.wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)!
        let samples = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48000)!
        samples.frameLength = 48000
        for index in 0..<48000 { samples.floatChannelData![0][index] = Float(sin(Double(index) * 220 * 2 * .pi / 16000) * 0.1) }
        do { let file = try AVAudioFile(forWriting: source, settings: format.settings); try file.write(from: samples) }
        var project = Project()
        let media = MediaItem(name: "Local music", path: source.path, duration: 3, kind: .audio)
        project.media = [media]
        var music = AudioClip(mediaID: media.id, sourceOut: 3)
        music.start = 0.3
        project.audio = [music]
        var track = LyricTrack(clipID: music.id, cues: [LyricCue(start: 0.5, end: 1.5, text: "A new morning, a new song")])
        track.position = .center
        project.lyrics = [track]
        let bundle = try await CompositionBuilder.build(project, renderScale: 1.0 / 3)
        let preview = AVAssetImageGenerator(asset: bundle.composition)
        preview.videoComposition = bundle.videoComposition
        preview.requestedTimeToleranceBefore = .zero
        preview.requestedTimeToleranceAfter = .zero
        let before = rgba(try await preview.image(at: CMTime(seconds: 0.4, preferredTimescale: 600)).image)
        let during = rgba(try await preview.image(at: CMTime(seconds: 1, preferredTimescale: 600)).image)
        let after = rgba(try await preview.image(at: CMTime(seconds: 2, preferredTimescale: 600)).image)
        XCTAssertLessThan(stride(from: 0, to: before.count, by: 4).map { before[$0] }.max() ?? 255, 10)
        XCTAssertGreaterThan(stride(from: 0, to: during.count, by: 4).filter { during[$0] > 180 }.count, 50)
        XCTAssertLessThan(after.enumerated().filter { $0.offset % 4 != 3 }.map(\.element).max() ?? 255, 10, "Canvas should return to black after the lyric ends")
        let url = directory.appendingPathComponent("lyrics.mp4")
        let session = try bundle.exporter(to: url)
        await session.export()
        XCTAssertEqual(session.status, .completed, session.error?.localizedDescription ?? "Lyric export failed")
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertFalse(tracks.isEmpty)
        let duration = try await asset.load(.duration)
        XCTAssertEqual(duration.seconds, 3.3, accuracy: 0.05)
        let exported = AVAssetImageGenerator(asset: asset)
        exported.requestedTimeToleranceBefore = .zero
        exported.requestedTimeToleranceAfter = .zero
        let actual = rgba(try await exported.image(at: CMTime(seconds: 1, preferredTimescale: 600)).image)
        let error = zip(actual, during).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(actual.count)
        XCTAssertLessThan(error, 5)
        let videoURL = directory.appendingPathComponent("lyric-background.mov")
        try await DemoMedia.create(at: videoURL, seconds: 3, width: 320, height: 180)
        let videoMedia = MediaItem(name: "Background", path: videoURL.path, duration: 3, kind: .video)
        project.media.append(videoMedia)
        project.clips = [Clip(mediaID: videoMedia.id, sourceOut: 3)]
        project.format = .portrait
        let withLyrics = try await CompositionBuilder.build(project, renderScale: 1.0 / 3)
        let videoPreview = AVAssetImageGenerator(asset: withLyrics.composition)
        videoPreview.videoComposition = withLyrics.videoComposition
        videoPreview.requestedTimeToleranceBefore = .zero
        videoPreview.requestedTimeToleranceAfter = .zero
        let visible = rgba(try await videoPreview.image(at: CMTime(seconds: 1, preferredTimescale: 600)).image)
        project.lyrics[0].enabled = false
        let withoutLyrics = try await CompositionBuilder.build(project, renderScale: 1.0 / 3)
        videoPreview.videoComposition = withoutLyrics.videoComposition
        let hidden = rgba(try await videoPreview.image(at: CMTime(seconds: 1, preferredTimescale: 600)).image)
        let textDifference = zip(visible, hidden).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(visible.count)
        XCTAssertGreaterThan(textDifference, 1, "Lyrics must also render on portrait video")
    }

    func testTransitionDirectionsAndEndpoints() {
        let context = CIContext()
        let bounds = CGRect(x: 0, y: 0, width: 160, height: 90)
        let outgoing = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: bounds)
        let incoming = CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(to: bounds)
        func pixel(_ image: CIImage, x: Double, y: Double) -> [UInt8] {
            var bytes = [UInt8](repeating: 0, count: 4)
            context.render(image, toBitmap: &bytes, rowBytes: 4, bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
            return bytes
        }
        for style in TransitionStyle.allCases {
            let start = TransitionRenderer.render(style, from: outgoing, to: incoming, progress: 0, bounds: bounds)
            let end = TransitionRenderer.render(style, from: outgoing, to: incoming, progress: 1, bounds: bounds)
            XCTAssertEqual(pixel(start, x: 20, y: 20), [255, 0, 0, 255], style.name)
            XCTAssertEqual(pixel(end, x: 20, y: 20), [0, 0, 255, 255], style.name)
        }
        let directions: [(TransitionStyle, Double, Double, Double, Double)] = [
            (.wipeLeft, 20, 45, 140, 45), (.wipeRight, 140, 45, 20, 45), (.wipeUp, 80, 10, 80, 80), (.wipeDown, 80, 80, 80, 10),
            (.slideLeft, 20, 45, 140, 45), (.slideRight, 140, 45, 20, 45), (.slideUp, 80, 10, 80, 80), (.slideDown, 80, 80, 80, 10),
            (.pushLeft, 20, 45, 140, 45), (.pushRight, 140, 45, 20, 45), (.pushUp, 80, 10, 80, 80), (.pushDown, 80, 80, 80, 10),
            (.irisOpen, 80, 45, 2, 2), (.irisClose, 2, 2, 80, 45)
        ]
        for (style, incomingX, incomingY, outgoingX, outgoingY) in directions {
            let middle = TransitionRenderer.render(style, from: outgoing, to: incoming, progress: 0.5, bounds: bounds)
            XCTAssertEqual(pixel(middle, x: incomingX, y: incomingY), [0, 0, 255, 255], style.name)
            XCTAssertEqual(pixel(middle, x: outgoingX, y: outgoingY), [255, 0, 0, 255], style.name)
        }
    }

    @MainActor
    func testOverlayRenderingAndTransitionContinuity() async throws {
        let directory = try temporaryDirectory()
        let source = directory.appendingPathComponent("layers.mov")
        try await DemoMedia.create(at: source, seconds: 2, width: 320, height: 180)
        var project = Project()
        let media = MediaItem(name: "Layers", path: source.path, duration: 2, kind: .video)
        project.media = [media]
        var base = Clip(mediaID: media.id, sourceOut: 2)
        base.exposure = -2
        project.clips = [base, Clip(mediaID: media.id, sourceOut: 2)]
        project.clips[1].exposure = -2
        project.transitions = [ClipTransition(from: base.id, to: project.clips[1].id, style: .pushLeft, durationFrames: 18)]
        func generator(_ bundle: RenderBundle) -> AVAssetImageGenerator {
            let result = AVAssetImageGenerator(asset: bundle.composition)
            result.videoComposition = bundle.videoComposition
            result.requestedTimeToleranceBefore = .zero
            result.requestedTimeToleranceAfter = .zero
            return result
        }
        let time = CMTime(seconds: 1.7, preferredTimescale: 600)
        let baseline = generator(try await CompositionBuilder.build(project, renderScale: 1.0 / 6))
        let baselinePixels = rgba(try await baseline.image(at: time).image)
        var overlay = OverlayClip(mediaID: media.id, sourceOut: 1)
        overlay.start = 1.6
        overlay.clip.exposure = 2
        overlay.fill = true
        overlay.opacity = 0
        project.overlays = [overlay]
        let transparent = generator(try await CompositionBuilder.build(project, renderScale: 1.0 / 6))
        let transparentPixels = rgba(try await transparent.image(at: time).image)
        let transparentError = zip(baselinePixels, transparentPixels).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(baselinePixels.count)
        XCTAssertLessThan(transparentError, 1, "Overlay interval must not restart underlying transition")
        project.overlays[0].opacity = 1
        let visible = generator(try await CompositionBuilder.build(project, renderScale: 1.0 / 6))
        for seconds in [1.5, 2.7] {
            let outside = CMTime(seconds: seconds, preferredTimescale: 600)
            let expected = rgba(try await baseline.image(at: outside).image)
            let actual = rgba(try await visible.image(at: outside).image)
            XCTAssertEqual(actual, expected, "Overlay must be absent outside its time range")
        }
        project.overlays[0].clip.fadeIn = 0.3
        let fading = generator(try await CompositionBuilder.build(project, renderScale: 1.0 / 6))
        let fadeStart = CMTime(seconds: 1.6, preferredTimescale: 600)
        let unfadedBase = rgba(try await baseline.image(at: fadeStart).image)
        let fadedOverlay = rgba(try await fading.image(at: fadeStart).image)
        XCTAssertEqual(fadedOverlay, unfadedBase, "Overlay must fade from transparent, not black")
        project.overlays[0].clip.fadeIn = 0
        for preset in OverlayPreset.allCases {
            project.overlays[0].apply(preset)
            project.overlays[0].opacity = 0.8
            let bundle = try await CompositionBuilder.build(project, renderScale: 1.0 / 6)
            XCTAssertEqual(bundle.composition.duration.seconds, 3.4, accuracy: 0.001)
            let preview = generator(bundle)
            let expected = rgba(try await preview.image(at: time).image)
            XCTAssertNotEqual(expected, baselinePixels, "Overlay \(preset.rawValue) must be visible")
            let export = directory.appendingPathComponent("\(preset.rawValue).mp4")
            let session = try bundle.exporter(to: export)
            await session.export()
            XCTAssertEqual(session.status, .completed, session.error?.localizedDescription ?? "Overlay export failed")
            let rendered = AVAssetImageGenerator(asset: AVURLAsset(url: export))
            rendered.requestedTimeToleranceBefore = .zero
            rendered.requestedTimeToleranceAfter = .zero
            let actual = rgba(try await rendered.image(at: time).image)
            let difference = zip(expected, actual).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(expected.count)
            XCTAssertLessThan(difference, 8, "\(preset.rawValue) preview/export mismatch")
        }
        project.overlays[0].apply(.topRight)
        project.overlays[0].rotation = 25
        project.overlays[0].clip.speed = 2
        project.overlays[0].clip.fadeIn = 0.2
        for mode in OverlayBlend.allCases {
            project.overlays[0].blend = mode
            let preview = generator(try await CompositionBuilder.build(project, renderScale: 1.0 / 6))
            let pixels = rgba(try await preview.image(at: time).image)
            XCTAssertGreaterThan(Set(pixels).count, 25)
        }
        var upper = project.overlays[0]
        upper.clip.id = UUID()
        upper.apply(.bottomLeft)
        project.overlays.append(upper)
        let stacked = generator(try await CompositionBuilder.build(project, renderScale: 1.0 / 6))
        let stackedPixels = rgba(try await stacked.image(at: time).image)
        XCTAssertGreaterThan(Set(stackedPixels).count, 25)
        project.overlays[0] = overlay
        project.overlays[0].opacity = 1
        upper = project.overlays[0]
        upper.clip.id = UUID()
        upper.clip.exposure = -2
        project.overlays[1] = upper
        let darkOnTop = generator(try await CompositionBuilder.build(project, renderScale: 1.0 / 6))
        let darkPixels = rgba(try await darkOnTop.image(at: time).image)
        project.overlays.reverse()
        let brightOnTop = generator(try await CompositionBuilder.build(project, renderScale: 1.0 / 6))
        let brightPixels = rgba(try await brightOnTop.image(at: time).image)
        let orderDifference = zip(darkPixels, brightPixels).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(darkPixels.count)
        XCTAssertGreaterThan(orderDifference, 2, "Layer order must determine the visible foreground")
    }

    private func audioRMS(_ bundle: RenderBundle, from start: Double, to end: Double, channels: Int = 1) throws -> Double {
        try audioRMS(asset: bundle.composition, tracks: bundle.audioMix.inputParameters.compactMap { bundle.composition.track(withTrackID: $0.trackID) }, mix: bundle.audioMix, from: start, to: end, channels: channels)
    }

    private func audioRMS(asset: AVAsset, tracks: [AVAssetTrack], mix: AVAudioMix?, from start: Double, to end: Double, channels: Int = 1) throws -> Double {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44100, AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false
        ])
        output.audioMix = mix
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var power = 0.0
        var count = 0
        while let sample = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            var values = [Float](repeating: 0, count: length / MemoryLayout<Float>.size)
            let result = values.withUnsafeMutableBytes { bytes in CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: bytes.baseAddress!) }
            XCTAssertEqual(result, kCMBlockBufferNoErr)
            let timestamp = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            for (index, value) in values.enumerated() {
                let position = timestamp + Double(index / channels) / 44100
                if position >= start && position < end { power += Double(value * value); count += 1 }
            }
        }
        XCTAssertEqual(reader.status, .completed)
        XCTAssertGreaterThan(count, 100)
        return sqrt(power / Double(max(1, count)))
    }

    private func rgba(_ image: CGImage) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        pixels.withUnsafeMutableBytes { storage in
            let context = CGContext(data: storage.baseAddress, width: image.width, height: image.height,
                                    bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                    space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return pixels
    }
}