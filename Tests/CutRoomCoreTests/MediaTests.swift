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