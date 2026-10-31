import XCTest
import AVFoundation
@testable import CutRoomCore

final class MediaTests: XCTestCase {
    func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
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
            }
        }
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

    private func audioRMS(_ bundle: RenderBundle, from start: Double, to end: Double) throws -> Double {
        try audioRMS(asset: bundle.composition, tracks: bundle.audioMix.inputParameters.compactMap { bundle.composition.track(withTrackID: $0.trackID) }, mix: bundle.audioMix, from: start, to: end)
    }

    private func audioRMS(asset: AVAsset, tracks: [AVAssetTrack], mix: AVAudioMix?, from start: Double, to end: Double) throws -> Double {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1,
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
                let position = timestamp + Double(index) / 44100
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