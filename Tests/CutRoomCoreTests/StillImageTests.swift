import XCTest
import AppKit
import AVFoundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers
@testable import CutRoomCore

final class StillImageTests: XCTestCase {
    @MainActor
    func testTextContentFramingRendersInPreviewExportAndReopenedProject() async throws {
        let directory = try fixtureDirectory()
        var title = TextClip(start: 0, duration: 3)
        title.text = "FRAMING TEST"; title.size = 0.2
        title.resetAppearance()
        var animation = GIFAnimation.noEffects
        animation.entrance = .fade; animation.entranceDuration = 0.5
        title.clipAnimation = animation
        var project = Project()
        project.textClips = [title]
        try project.setFramingKeyframe(clipID: title.id, at: 0, transform: FramingTransform())
        try project.setFramingKeyframe(clipID: title.id, at: 3, transform: FramingTransform(centerX: 0.25, zoom: 2, rotation: 20))
        let settings = ExportPreset.small.settings
        let bundle = try await CompositionBuilder.build(project, exportSettings: settings)
        let preview = generator(bundle)
        let movie = directory.appendingPathComponent("text-framing.mp4")
        try await MovieExporter().write(bundle, to: movie, settings: settings) { _ in }
        let exported = AVAssetImageGenerator(asset: AVURLAsset(url: movie))
        exported.requestedTimeToleranceBefore = .zero
        exported.requestedTimeToleranceAfter = .zero
        for time in [0.2, 1.0, 2.4] {
            let live = try await frame(preview, at: time)
            let encoded = try await frame(exported, at: time)
            XCTAssertLessThan(difference(live, encoded), 4)
        }
        let framed = try await frame(preview, at: 2.4)
        var unframed = project
        unframed.textClips[0].contentFramingKeyframes = nil
        let baseline = try await frame(generator(try await CompositionBuilder.build(unframed, exportSettings: settings)), at: 2.4)
        XCTAssertGreaterThan(difference(framed, baseline), 0.05)
        let package = directory.appendingPathComponent("framed-text.cutroom")
        try ProjectStorage.save(project, to: package)
        let reopened = try ProjectStorage.load(from: package)
        XCTAssertEqual(reopened.textClips, project.textClips)
        let restored = try await frame(generator(try await CompositionBuilder.build(reopened, exportSettings: settings)), at: 2.4)
        XCTAssertLessThan(difference(framed, restored), 1)
    }

    @MainActor
    func testTextClipAnimationRendersInPreviewExportAndReopenedProject() async throws {
        let directory = try fixtureDirectory()
        var title = TextClip(start: 0, duration: 3)
        title.text = "Animated"
        title.size = 0.2
        title.resetAppearance()
        title.size = 0.2
        var animation = GIFAnimation.noEffects
        animation.entrance = .fade
        animation.entranceDuration = 0.4
        animation.emphasis = .pulse
        animation.emphasisStart = 0.7
        animation.emphasisDuration = 0.6
        animation.exit = .fade
        animation.exitDuration = 0.4
        title.clipAnimation = animation
        _ = try title.setKeyframe(at: 0.2, pose: TextPose())
        var project = Project()
        project.textClips = [title]
        let settings = ExportPreset.small.settings
        let bundle = try await CompositionBuilder.build(project, exportSettings: settings)
        let preview = generator(bundle), movie = directory.appendingPathComponent("text-animation.mp4")
        try await MovieExporter().write(bundle, to: movie, settings: settings) { _ in }
        let exported = AVAssetImageGenerator(asset: AVURLAsset(url: movie))
        exported.requestedTimeToleranceBefore = .zero
        exported.requestedTimeToleranceAfter = .zero
        for time in [0.1, 0.6, 1.0, 2.9] {
            let live = try await frame(preview, at: time), encoded = try await frame(exported, at: time)
            XCTAssertLessThan(difference(live, encoded), 4)
        }
        func ink(_ image: CGImage) -> Int {
            let bytes = rgba(image)
            return stride(from: 0, to: bytes.count, by: 4).reduce(0) { $0 + Int(bytes[$1]) }
        }
        let entering = try await frame(preview, at: 0.1)
        let steady = try await frame(preview, at: 0.6)
        let emphasized = try await frame(preview, at: 1.0)
        let exiting = try await frame(preview, at: 2.9)
        XCTAssertLessThan(ink(entering), ink(steady) / 2)
        XCTAssertGreaterThan(ink(emphasized), ink(steady) * 13 / 10)
        XCTAssertLessThan(ink(exiting), ink(steady) / 2)
        let package = directory.appendingPathComponent("text.cutroom")
        try ProjectStorage.save(project, to: package)
        let reopened = try ProjectStorage.load(from: package)
        XCTAssertEqual(reopened.textClips, project.textClips)
        let reopenedFrame = try await frame(generator(try await CompositionBuilder.build(reopened, exportSettings: settings)), at: 1)
        XCTAssertLessThan(difference(reopenedFrame, emphasized), 1)
    }

    @MainActor
    func testArtPositionFramesRenderExportPersistAndSurviveSplit() async throws {
        let directory = try fixtureDirectory(), url = directory.appendingPathComponent("moving.png")
        try fixture(at: url, width: 40, height: 40)
        let media = try StillImage.importMedia(from: url)
        var art = OverlayClip(mediaID: media.id, sourceOut: 2)
        var animation = GIFAnimation()
        animation.entrance = .none; animation.exit = .none
        art.gifAnimation = animation
        let left = ArtPose(x: 0.05, y: 0.3, width: 0.2, height: 0.2, rotation: 0)
        let middle = ArtPose(x: 0.4, y: 0.3, width: 0.2, height: 0.2, rotation: 0)
        let right = ArtPose(x: 0.75, y: 0.3, width: 0.2, height: 0.2, rotation: 0)
        art.artKeyframes = [ArtKeyframe(time: 0, pose: left, arrive: .linear, depart: .linear),
                            ArtKeyframe(time: 0.5, pose: middle, arrive: .linear, depart: .linear),
                            ArtKeyframe(time: 1, pose: right, arrive: .linear, depart: .linear)]
        var project = Project()
        project.media = [media]; project.overlays = [art]
        XCTAssertEqual(art.artPose(at: 0.25).x, 0.225, accuracy: 1e-9)
        let settings = ExportPreset.small.settings
        let bundle = try await CompositionBuilder.build(project, exportSettings: settings)
        let preview = generator(bundle), movie = directory.appendingPathComponent("moving.mp4")
        try await MovieExporter().write(bundle, to: movie, settings: settings) { _ in }
        let exported = AVAssetImageGenerator(asset: AVURLAsset(url: movie))
        exported.requestedTimeToleranceBefore = .zero; exported.requestedTimeToleranceAfter = .zero
        for (time, x) in [(0.2, 0.22), (1.0, 0.5), (1.8, 0.78)] {
            let image = try await frame(preview, at: time)
            let encoded = try await frame(exported, at: time)
            XCTAssertGreaterThan(pixel(image, x: x, y: 0.4).prefix(3).max() ?? 0, 100)
            XCTAssertLessThan(difference(image, encoded), 4)
        }
        let package = directory.appendingPathComponent("moving.cutroom")
        try ProjectStorage.save(project, to: package)
        XCTAssertEqual(try ProjectStorage.load(from: package).overlays, project.overlays)
        try project.splitOverlay(art.id, at: 0.7)
        for t in [0.0, 0.3, 0.7, 1.0, 1.8] {
            let split = t < 0.7 ? project.overlays[0] : project.overlays[1]
            XCTAssertEqual(split.artPose(at: (t - split.start) / split.duration).x, art.artPose(at: t / art.duration).x, accuracy: 1e-9)
        }
        art.artKeyframes?[0].depart = .spring
        art.artKeyframes?[1].arrive = .spring
        var eased = Project()
        eased.media = [media]; eased.overlays = [art]
        try eased.splitOverlay(art.id, at: 0.7)
        for t in [0.2, 0.6, 0.7, 0.9] {
            let split = t < 0.7 ? eased.overlays[0] : eased.overlays[1]
            XCTAssertEqual(split.artPose(at: (t - split.start) / split.duration).x, art.artPose(at: t / art.duration).x, accuracy: 1e-9)
        }
        var invalid = project
        invalid.overlays[0].artKeyframes?[0].pose.x = 2
        XCTAssertThrowsError(try invalid.validate())
    }

    private func fixtureDirectory() throws -> URL {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let directory = root.appendingPathComponent(".build/framing-fixtures/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    private func fixture(at url: URL, width: Int = 240, height: Int = 120, orientation: Int = 1, transparent: Bool = false) throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let colors: [CGColor] = [CGColor(red: 1, green: 0, blue: 0, alpha: 1), CGColor(red: 0, green: 1, blue: 0, alpha: 1),
                                 CGColor(red: 0, green: 0, blue: 1, alpha: 1), CGColor(red: 1, green: 1, blue: 0, alpha: transparent ? 0 : 1)]
        for (index, color) in colors.enumerated() {
            context.setFillColor(color)
            context.fill(CGRect(x: (index % 2) * width / 2, y: (index / 2) * height / 2, width: width / 2, height: height / 2))
        }
        let type = url.pathExtension == "tiff" ? UTType.tiff : UTType.png
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), [kCGImagePropertyOrientation: orientation] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }

    private func rgba(_ image: CGImage) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        pixels.withUnsafeMutableBytes {
            let context = CGContext(data: $0.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                    bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return pixels
    }

    private func pixel(_ image: CGImage, x: Double, y: Double) -> [UInt8] {
        let bytes = rgba(image)
        let offset = (min(image.height - 1, Int(y * Double(image.height))) * image.width + min(image.width - 1, Int(x * Double(image.width)))) * 4
        return Array(bytes[offset..<(offset + 4)])
    }

    private func difference(_ first: CGImage, _ second: CGImage) -> Double {
        XCTAssertEqual(first.width, second.width)
        XCTAssertEqual(first.height, second.height)
        let a = rgba(first), b = rgba(second)
        return zip(a, b).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(a.count)
    }

    private func generator(_ bundle: RenderBundle) -> AVAssetImageGenerator {
        let generator = AVAssetImageGenerator(asset: bundle.composition)
        generator.videoComposition = bundle.videoComposition
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        return generator
    }

    private func frame(_ generator: AVAssetImageGenerator, at seconds: Double) async throws -> CGImage {
        try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
    }

    private func gifFixture(at url: URL) throws {
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, 2, nil))
        for (color, delay) in [(CGColor(red: 1, green: 0, blue: 0, alpha: 1), 0.2),
                               (CGColor(red: 0, green: 1, blue: 0, alpha: 1), 0.4)] {
            let context = try XCTUnwrap(CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 160,
                                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(color)
            context.fill(CGRect(x: 10, y: 10, width: 20, height: 20))
            CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()),
                                      [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]] as CFDictionary)
        }
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }

    @MainActor
    func testPictureArtTrackAnimatesInPreviewAndExport() async throws {
        let directory = try fixtureDirectory(), url = directory.appendingPathComponent("art.png")
        try fixture(at: url, width: 40, height: 40, transparent: true)
        let media = try StillImage.importMedia(from: url)
        var overlay = OverlayClip(mediaID: media.id, sourceOut: 2)
        overlay.start = 0.2; overlay.x = 0.25; overlay.y = 0.25; overlay.width = 0.5; overlay.height = 0.5
        var animation = GIFAnimation()
        animation.entranceDuration = 0.4; animation.exitDuration = 0.4
        animation.emphasis = .pulse; animation.emphasisStart = 0.5; animation.emphasisDuration = 0.6
        overlay.gifAnimation = animation
        var project = Project()
        project.media = [media]; project.overlays = [overlay]
        let settings = ExportPreset.small.settings
        let bundle = try await CompositionBuilder.build(project, exportSettings: settings)
        let preview = generator(bundle), movie = directory.appendingPathComponent("art.mp4")
        try await MovieExporter().write(bundle, to: movie, settings: settings) { _ in }
        let encoded = AVAssetImageGenerator(asset: AVURLAsset(url: movie))
        encoded.requestedTimeToleranceBefore = .zero; encoded.requestedTimeToleranceAfter = .zero
        for time in [0.3, 0.65, 1.0, 2.1] {
            let live = try await frame(preview, at: time), exported = try await frame(encoded, at: time)
            XCTAssertLessThan(difference(live, exported), 3)
        }
        let fading = try await frame(preview, at: 0.3), steady = try await frame(preview, at: 0.65)
        let steadyPixel = pixel(steady, x: 0.4, y: 0.4), fadedPixel = pixel(fading, x: 0.4, y: 0.4)
        XCTAssertGreaterThan(steadyPixel.prefix(3).max() ?? 0, 230)
        let quarterFadeSRGB = 255 * (1.055 * pow(0.15625, 1 / 2.4) - 0.055)
        XCTAssertEqual(Double(fadedPixel.prefix(3).max() ?? 0), quarterFadeSRGB, accuracy: 8, "Pictures must use the entrance animation")
        let emphasized = try await frame(preview, at: 1.0)
        func inkCount(_ image: CGImage) -> Int {
            let bytes = rgba(image)
            return stride(from: 0, to: bytes.count, by: 4).filter { max(bytes[$0], bytes[$0 + 1], bytes[$0 + 2]) > 150 }.count
        }
        XCTAssertGreaterThan(inkCount(emphasized), Int(Double(inkCount(steady)) * 1.4), "Pictures must use the emphasis animation")
        let exiting = try await frame(preview, at: 2.1)
        XCTAssertEqual(Double(pixel(exiting, x: 0.4, y: 0.4).prefix(3).max() ?? 0), quarterFadeSRGB, accuracy: 8, "Pictures must use the exit animation")
        let package = directory.appendingPathComponent("art.cutroom")
        try ProjectStorage.save(project, to: package)
        let loaded = try ProjectStorage.load(from: package)
        XCTAssertEqual(loaded.overlays, project.overlays)
        let reopened = generator(try await CompositionBuilder.build(loaded, exportSettings: settings))
        let reopenedFrame = try await frame(reopened, at: 1)
        XCTAssertLessThan(difference(reopenedFrame, emphasized), 1)
    }

    func testGIFFrameDelaysLoopTransparencyAndInvalidInput() throws {
        let directory = try fixtureDirectory(), url = directory.appendingPathComponent("animation.gif")
        try gifFixture(at: url)
        let gif = try AnimatedGIF(url: url), context = CIContext()
        XCTAssertEqual(gif.duration, 0.6, accuracy: 0.001)
        for (time, red) in [(0.0, true), (0.19, true), (0.2, false), (0.59, false), (0.6, true), (0.61, true), (0.8, false), (1.2, true)] {
            let image = gif.frame(at: time)
            let decoded = try XCTUnwrap(context.createCGImage(image, from: image.extent))
            let center = pixel(decoded, x: 0.5, y: 0.5)
            XCTAssertGreaterThan(center[red ? 0 : 1], 240, "Incorrect GIF frame at \(time)")
            XCTAssertEqual(pixel(decoded, x: 0, y: 0)[3], 0, "GIF transparency must be retained")
        }
        let invalid = directory.appendingPathComponent("invalid.gif")
        try Data("not a GIF".utf8).write(to: invalid)
        XCTAssertThrowsError(try GIFAnimation.importMedia(from: invalid))
        let png = directory.appendingPathComponent("picture.png")
        try fixture(at: png)
        XCTAssertThrowsError(try GIFAnimation.importMedia(from: png))
    }

    func testGIFPhaseTimingValidationAndLegacyOverlayDecoding() throws {
        var animation = GIFAnimation()
        animation.entranceDuration = 4; animation.exitDuration = 4
        XCTAssertEqual(animation.pose(at: 0, duration: 2).opacity, 0)
        XCTAssertEqual(animation.pose(at: 1, duration: 2).opacity, 1, accuracy: 0.001)
        XCTAssertEqual(animation.pose(at: 1.5, duration: 2).opacity, 0.5, accuracy: 0.001)
        XCTAssertEqual(animation.pose(at: 2, duration: 2).opacity, 0)
        animation.entrance = .none; animation.exit = .none
        animation.emphasis = .pulse; animation.emphasisStart = 1; animation.emphasisDuration = 2
        XCTAssertEqual(animation.pose(at: 0.5, duration: 5).scale, 1)
        XCTAssertEqual(animation.pose(at: 2, duration: 5).scale, 1.25, accuracy: 0.001)
        XCTAssertEqual(animation.pose(at: 3, duration: 5).scale, 1)
        animation.emphasis = .spin
        XCTAssertEqual(animation.pose(at: 2, duration: 5).rotation, 180, accuracy: 0.001)
        animation.emphasis = .bounce
        XCTAssertLessThan(animation.pose(at: 1.5, duration: 5).y, -0.1)
        animation.emphasis = .none; animation.entrance = .flyLeft; animation.entranceDuration = 1
        animation.exit = .flyDown; animation.exitDuration = 1
        XCTAssertEqual(animation.pose(at: 0, duration: 5).x, -1)
        XCTAssertEqual(animation.pose(at: 4.5, duration: 5).y, 0.5, accuracy: 0.001)
        animation.emphasisDuration = .nan
        XCTAssertThrowsError(try animation.validate())
        animation.emphasisDuration = 0
        XCTAssertThrowsError(try animation.validate())

        let media = MediaItem(name: "GIF", path: "/fixture.gif", duration: 5, kind: .image)
        let legacy = OverlayClip(mediaID: media.id, sourceOut: 5)
        var project = Project()
        project.media = [media]; project.overlays = [legacy]
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(project)) as? [String: Any])
        json["version"] = 18
        let decoded = try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(decoded.overlays[0].gifAnimation)
        try decoded.validate()
        project.overlays[0].gifAnimation = GIFAnimation()
        XCTAssertFalse(project.canReusePreview(for: decoded))
        XCTAssertEqual(try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project)), project)
        project.overlays[0].gifAnimation?.exitDuration = -1
        XCTAssertThrowsError(try project.validate())
    }

    @MainActor
    func testGIFTrackPreviewExportPhasesAndPortableSave() async throws {
        let directory = try fixtureDirectory(), url = directory.appendingPathComponent("animation.gif")
        try gifFixture(at: url)
        let media = try GIFAnimation.importMedia(from: url)
        var overlay = OverlayClip(mediaID: media.id, sourceOut: 3)
        overlay.start = 0.2; overlay.x = 0.25; overlay.y = 0.25; overlay.width = 0.5; overlay.height = 0.5
        var animation = GIFAnimation()
        animation.entranceDuration = 0.4; animation.exitDuration = 0.4
        animation.emphasis = .pulse; animation.emphasisStart = 1; animation.emphasisDuration = 1
        overlay.gifAnimation = animation
        var project = Project()
        project.media = [media]; project.overlays = [overlay]
        let package = directory.appendingPathComponent("gif.cutroom")
        try ProjectStorage.save(project, to: package)
        let loaded = try ProjectStorage.load(from: package)
        XCTAssertEqual(loaded.overlays, project.overlays)
        XCTAssertEqual(URL(fileURLWithPath: loaded.media[0].path).pathExtension, "gif")
        var settings = ExportPreset.small.settings
        settings.frameRate = 30
        let bundle = try await CompositionBuilder.build(loaded, exportSettings: settings, includeTextLayers: false)
        let preview = generator(bundle), movie = directory.appendingPathComponent("gif.mp4")
        try await MovieExporter().write(bundle, to: movie, settings: settings) { _ in }
        let encoded = AVAssetImageGenerator(asset: AVURLAsset(url: movie))
        encoded.requestedTimeToleranceBefore = .zero; encoded.requestedTimeToleranceAfter = .zero
        for time in [0.0, 0.3, 0.65, 0.85, 1.2, 1.7, 2.9, 3.1] {
            let live = try await frame(preview, at: time), exported = try await frame(encoded, at: time)
            XCTAssertLessThan(difference(live, exported), 3, "Export differs from preview at \(time)")
        }
        let early = try await frame(preview, at: 0.3), steady = try await frame(preview, at: 0.85)
        let quarterFadeSRGB = 255 * (1.055 * pow(0.15625, 1 / 2.4) - 0.055)
        XCTAssertEqual(Double(pixel(early, x: 0.5, y: 0.5)[0]), quarterFadeSRGB, accuracy: 8, "Entrance should fade GIF pixels in linear light")
        XCTAssertGreaterThan(pixel(steady, x: 0.5, y: 0.5)[0], 230)
        let green = try await frame(preview, at: 0.65)
        XCTAssertGreaterThan(pixel(green, x: 0.5, y: 0.5)[1], 230, "GIF must advance beyond its first frame")
        XCTAssertLessThan(pixel(steady, x: 0.3, y: 0.5)[0], 10, "Transparent margins should show the canvas")
        let pulse = try await frame(preview, at: 1.7)
        let plain = try await frame(preview, at: 1.2)
        func inkCount(_ image: CGImage) -> Int {
            let pixels = rgba(image)
            return stride(from: 0, to: pixels.count, by: 4).filter { max(pixels[$0], pixels[$0 + 1]) > 150 }.count
        }
        XCTAssertGreaterThan(inkCount(pulse), Int(Double(inkCount(plain)) * 1.4), "Emphasis should enlarge the GIF")
        let exiting = try await frame(preview, at: 3.1)
        XCTAssertEqual(Double(max(pixel(exiting, x: 0.5, y: 0.5)[0], pixel(exiting, x: 0.5, y: 0.5)[1])), quarterFadeSRGB, accuracy: 8)

        animation.entrance = .flyLeft; animation.exit = .flyRight
        project.overlays[0].gifAnimation = animation
        let flying = generator(try await CompositionBuilder.build(project, exportSettings: settings))
        let entering = try await frame(flying, at: 0.2)
        XCTAssertEqual(inkCount(entering), 0, "GIF should enter from outside the canvas")
        let resting = try await frame(flying, at: 0.85), gone = try await frame(flying, at: 3.19)
        XCTAssertGreaterThan(inkCount(resting), 500)
        XCTAssertEqual(inkCount(gone), 0, "GIF should fly out of the canvas")

        let blackURL = directory.appendingPathComponent("black.mov")
        try await DemoMedia.create(at: blackURL, seconds: 1, width: 160, height: 90, solidBlack: true)
        let black = MediaItem(name: "Black", path: blackURL.path, duration: 1, kind: .video)
        project.media.append(black)
        project.clips = [Clip(mediaID: black.id, sourceOut: 1)]
        animation.entrance = .none; animation.exit = .fade
        project.overlays[0].gifAnimation = animation
        let clipped = generator(try await CompositionBuilder.build(project, exportSettings: settings))
        let nearEnd = try await frame(clipped, at: 0.9)
        XCTAssertEqual(Double(pixel(nearEnd, x: 0.5, y: 0.5)[0]), quarterFadeSRGB, accuracy: 8, "Exit should finish at the visible video end")
    }

    @MainActor
    func testRichTextPreviewMatchesExport() async throws {
        let directory = try fixtureDirectory()
        let styled = NSMutableAttributedString(string: "Rich\nText", attributes: [
            .font: NSFont.systemFont(ofSize: 24), .foregroundColor: NSColor.white
        ])
        styled.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 24), range: NSRange(location: 0, length: 4))
        styled.addAttribute(.strikethroughStyle, value: 1, range: NSRange(location: 5, length: 4))
        styled.addAttribute(.superscript, value: 1, range: NSRange(location: 7, length: 2))
        var title = TextClip(start: 0, duration: 1)
        title.text = styled.string
        title.richText = try RichTextDocument.write(styled)
        var project = Project()
        project.textClips = [title]
        let settings = ExportPreset.small.settings
        let bundle = try await CompositionBuilder.build(project, exportSettings: settings)
        let preview = generator(bundle)
        let movie = directory.appendingPathComponent("rich.mp4")
        try await MovieExporter().write(bundle, to: movie, settings: settings) { _ in }
        let exported = AVAssetImageGenerator(asset: AVURLAsset(url: movie))
        exported.requestedTimeToleranceBefore = .zero
        exported.requestedTimeToleranceAfter = .zero
        let source = try await frame(preview, at: 0.5)
        let result = try await frame(exported, at: 0.5)
        XCTAssertLessThan(difference(source, result), 3)
        XCTAssertTrue(rgba(result).enumerated().contains { index, value in index % 4 != 3 && value > 150 })
    }

    func testTextPoseRotatesAndScalesCenteredGlyphs() throws {
        let renderer = TextLayerRenderer(), canvas = CGSize(width: 400, height: 300)
        var title = TextClip(start: 4, duration: 2)
        title.text = "WWWW"; title.size = 0.06
        try title.setKeyframe(at: 0, pose: TextPose(x: 0.2, y: 0.3))
        try title.setKeyframe(at: 1, pose: TextPose(x: 0.65, y: 0.6, zoom: 2, rotation: 90))
        let context = CIContext()
        func ink(at time: Double) throws -> CGRect {
            let image = try XCTUnwrap(renderer.image(textClips: [title], lyrics: [], at: time, canvas: canvas))
            let bytes = rgba(try XCTUnwrap(context.createCGImage(image, from: image.extent)))
            var result = CGRect.null
            for i in stride(from: 0, to: bytes.count, by: 4) where bytes[i + 3] > 128 {
                let p = i / 4
                result = result.union(CGRect(x: p % Int(canvas.width), y: p / Int(canvas.width), width: 1, height: 1))
            }
            return result
        }
        let first = try ink(at: 4), second = try ink(at: 5)
        XCTAssertGreaterThan(first.width, 3 * first.height)
        XCTAssertEqual(second.width, 2 * first.height, accuracy: 3)
        XCTAssertEqual(second.height, 2 * first.width, accuracy: 3)
        XCTAssertEqual(second.midX, canvas.width * 0.65, accuracy: 5)
        XCTAssertEqual(second.midY, canvas.height * 0.6, accuracy: 5)
    }

    @MainActor
    func testLiveTextOverlayMatchesCompositedAndExportedMotion() async throws {
        let directory = try fixtureDirectory()
        let url = directory.appendingPathComponent("black.mov")
        try await DemoMedia.create(at: url, seconds: 1, width: 160, height: 90, solidBlack: true)
        let media = MediaItem(name: "Black", path: url.path, duration: 1, kind: .video)
        let video = Clip(mediaID: media.id, sourceOut: 1)
        var title = TextClip(start: 0, duration: 1)
        title.text = "MOTION\nTEXT"; title.color = .yellow
        title.alignment = .right; title.lineSpacing = 0.4
        title.outlineWidth = 0.08; title.outlineColor = .white
        title.shadowEnabled = true; title.shadowColor = .black
        let a = try title.setKeyframe(at: 0, pose: TextPose(x: 0.25, y: 0.3))
        let b = try title.setKeyframe(at: 1, pose: TextPose(x: 0.75, y: 0.7, zoom: 2, rotation: 90))
        try title.setAnimations(id: a, enter: .fade, exit: .pop)
        try title.setAnimations(id: b, enter: .slideUp, exit: .fade)
        var project = Project()
        project.media = [media]; project.clips = [video]; project.textClips = [title]
        var track = LyricTrack(clipID: video.id, cues: [LyricCue(start: 0.4, end: 0.9, text: "On top")])
        track.position = .center; project.lyrics = [track]
        let settings = ExportPreset.small.settings
        let editorBundle = try await CompositionBuilder.build(project, exportSettings: settings, includeTextLayers: false)
        let base = generator(editorBundle)
        let bundle = try await CompositionBuilder.build(project, exportSettings: settings)
        var edited = project
        edited.textClips[0].text = "Changed title"; edited.clips[0].volume = 0.25
        XCTAssertNotNil(try editorBundle.updatedAudioMix(for: edited))
        XCTAssertNil(try bundle.updatedAudioMix(for: edited))
        let full = generator(bundle)
        let movie = directory.appendingPathComponent("motion.mp4")
        try await MovieExporter().write(bundle, to: movie, settings: settings) { _ in }
        let encoded = AVAssetImageGenerator(asset: AVURLAsset(url: movie))
        encoded.requestedTimeToleranceBefore = .zero
        encoded.requestedTimeToleranceAfter = .zero
        let renderer = TextLayerRenderer(), context = CIContext()
        for t in [0.2, 0.6, 0.8] {
            let background = CIImage(cgImage: try await frame(base, at: t))
            let layer = try XCTUnwrap(renderer.image(for: project, at: t, canvas: background.extent.size))
            XCTAssertEqual(layer.extent, background.extent)
            let live = try XCTUnwrap(context.createCGImage(layer.composited(over: background), from: background.extent))
            let baked = try await frame(full, at: t)
            let exported = try await frame(encoded, at: t)
            XCTAssertLessThan(difference(live, baked), 1)
            XCTAssertLessThan(difference(live, exported), 3)
            let baseImage = try XCTUnwrap(context.createCGImage(background, from: background.extent))
            XCTAssertGreaterThan(difference(live, baseImage), 0.3)
        }
    }

    @MainActor
    func testTextOnlyPreviewExportOverlapAndPlacement() async throws {
        let directory = try fixtureDirectory()
        var title = TextClip(start: 0.1, duration: 1)
        title.text = "MMMM"
        title.size = 0.17
        title.x = 0.25
        title.y = 0.25
        var upper = title
        upper.id = UUID()
        upper.color = .yellow
        upper.start = 0.4
        upper.duration = 0.4
        var project = Project()
        project.textClips = [title, upper]
        var settings = ExportPreset.small.settings
        settings.frameRate = 30
        let bundle = try await CompositionBuilder.build(project, exportSettings: settings)
        var edited = project
        edited.textClips[0].animation = .fade
        XCTAssertFalse(project.canReusePreview(for: edited))
        XCTAssertNil(try bundle.updatedAudioMix(for: edited))
        let preview = generator(bundle)
        let url = directory.appendingPathComponent("titles.mp4")
        try await MovieExporter().write(bundle, to: url, settings: settings) { _ in }
        let encoded = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        encoded.requestedTimeToleranceBefore = .zero
        encoded.requestedTimeToleranceAfter = .zero
        for source in [preview, encoded] {
            for (time, color) in [(0.0, "black"), (0.2, "white"), (0.5, "yellow"), (0.8, "white")] {
                let image = try await frame(source, at: time)
                let pixels = rgba(image)
                let ink = stride(from: 0, to: pixels.count, by: 4).filter { pixels[$0] > 170 }
                if color == "black" {
                    XCTAssertTrue(ink.isEmpty)
                } else {
                    XCTAssertGreaterThan(ink.count, 200)
                    let yellow = ink.filter { pixels[$0 + 1] > 170 && pixels[$0 + 2] < 60 }
                    XCTAssertEqual(yellow.count > ink.count / 2, color == "yellow")
                    let positions = ink.map { $0 / 4 }
                    let centerX = Double(positions.reduce(0) { $0 + $1 % image.width }) / Double(max(1, positions.count) * image.width)
                    let centerY = Double(positions.reduce(0) { $0 + $1 / image.width }) / Double(max(1, positions.count) * image.height)
                    XCTAssertEqual(centerX, title.x, accuracy: 0.04)
                    XCTAssertEqual(centerY, title.y, accuracy: 0.04)
                }
            }
        }
    }

    @MainActor
    func testTextAnimationAcrossCutAndShortClip() async throws {
        let directory = try fixtureDirectory()
        let source = directory.appendingPathComponent("black.mov")
        try await DemoMedia.create(at: source, seconds: 1, width: 160, height: 90, solidBlack: true)
        let media = MediaItem(name: "Black", path: source.path, duration: 1, kind: .video)
        var project = Project()
        project.media = [media]
        project.clips = [Clip(mediaID: media.id, sourceOut: 0.5), Clip(mediaID: media.id, sourceOut: 0.5)]
        var title = TextClip(start: 0.2, duration: 0.6)
        title.text = "Motion"
        title.size = 0.2
        var short = title
        short.id = UUID()
        short.start = 0.9
        short.duration = 1.0 / 30
        short.animation = .fade
        let outside = TextClip(start: 1, duration: 4)
        for animation in [TextAnimation.fade, .slideUp, .pop] {
            title.animation = animation
            project.textClips = [title, short, outside]
            let bundle = try await CompositionBuilder.build(project, renderScale: 1.0 / 6)
            XCTAssertEqual(bundle.composition.duration.seconds, 1, accuracy: 0.002)
            let source = generator(bundle)
            func ink(_ seconds: Double) async throws -> (count: Int, row: Double, peak: UInt8) {
                let image = try await frame(source, at: seconds)
                let pixels = rgba(image)
                var peak: UInt8 = 0, count = 0, total = 0
                for i in stride(from: 0, to: pixels.count, by: 4) {
                    peak = max(peak, pixels[i])
                    if pixels[i] > 70 { count += 1; total += i / 4 / image.width }
                }
                return (count, Double(total) / Double(max(1, count)), peak)
            }
            let early = try await ink(0.2333333333)
            let middle = try await ink(0.5)
            let end = try await ink(0.8)
            let brief = try await ink(0.9)
            XCTAssertGreaterThan(middle.count, 100, "Title must not restart at the cut")
            XCTAssertEqual(end.count, 0)
            XCTAssertGreaterThan(brief.count, 100, "A one-frame fade should remain legible")
            switch animation {
            case .fade: XCTAssertGreaterThan(Int(middle.peak) - Int(early.peak), 40)
            case .pop: XCTAssertGreaterThan(middle.count, early.count + 50)
            case .slideUp: XCTAssertGreaterThan(early.row - middle.row, 8)
            default: XCTFail("Unexpected test preset")
            }
        }

    }

    @MainActor
    func testShortestTextOnlyProjectHasAFrame() async throws {
        var project = Project()
        var title = TextClip(start: 0, duration: 1.0 / 600)
        title.animation = .fade
        project.textClips = [title]
        let bundle = try await CompositionBuilder.build(project, renderScale: 1.0 / 6)
        let image = try await frame(generator(bundle), at: 0)
        let bytes = rgba(image)
        XCTAssertTrue(stride(from: 0, to: bytes.count, by: 4).contains { bytes[$0] > 170 })
    }

    func testOrientedOriginalAndThumbnailAndInvalidImport() throws {
        let directory = try fixtureDirectory()
        let original = directory.appendingPathComponent("original.tiff")
        let rotated = directory.appendingPathComponent("rotated.tiff")
        try fixture(at: original)
        try fixture(at: rotated, orientation: 6)
        let source = try StillImage.image(at: original)
        let image = try StillImage.load(from: rotated)
        XCTAssertEqual(image.width, 120)
        XCTAssertEqual(image.height, 240)
        // EXIF 6 rotates the source clockwise: top-left pixels move to top-right.
        XCTAssertEqual(pixel(image, x: 0.75, y: 0.25), pixel(source, x: 0.25, y: 0.25))
        XCTAssertEqual(pixel(image, x: 0.25, y: 0.25), pixel(source, x: 0.25, y: 0.75))
        let thumbnail = try StillImage.load(from: rotated, maximumDimension: 60)
        XCTAssertEqual(thumbnail.width, 30)
        XCTAssertEqual(thumbnail.height, 60)
        XCTAssertEqual(pixel(thumbnail, x: 0.75, y: 0.25), pixel(image, x: 0.75, y: 0.25))
        let media = try StillImage.importMedia(from: rotated)
        XCTAssertEqual(media.kind, .image)
        XCTAssertEqual(media.duration, 5)
        XCTAssertTrue(StillImage.isSupported(rotated))
        let broken = directory.appendingPathComponent("broken.png")
        try Data("not a picture".utf8).write(to: broken)
        XCTAssertThrowsError(try StillImage.importMedia(from: broken))
        XCTAssertThrowsError(try StillImage.thumbnail(at: original, maxPixelSize: 0))
    }

    @MainActor
    func testPictureOnlyPreviewAndExportStretchSplitSaveReopen() async throws {
        let directory = try fixtureDirectory()
        let url = directory.appendingPathComponent("quadrants.png")
        try fixture(at: url)
        var project = Project()
        let media = try StillImage.importMedia(from: url)
        project.media = [media]
        project.clips = [Clip(mediaID: media.id, sourceOut: media.duration)]
        let id = project.clips[0].id
        try project.setFramingKeyframe(clipID: id, at: 0, transform: .init(centerX: 0.25, centerY: 0.25, zoom: 2))
        try project.setFramingKeyframe(clipID: id, at: 2.5, transform: .init(centerX: 0.75, centerY: 0.25, zoom: 3, rotation: 45))
        try project.setFramingKeyframe(clipID: id, at: 5, transform: .init(centerX: 0.75, centerY: 0.75, zoom: 2, rotation: 90))
        try project.setStillDuration(clipID: id, duration: 8)
        XCTAssertEqual(project.clips[0].framingKeyframes!.map(\.time), [0, 4, 8])
        let baseline = project
        try project.split(at: 3)
        try project.split(at: 6)
        let package = directory.appendingPathComponent("Pictures.cutroom")
        try ProjectStorage.save(project, to: package)
        try FileManager.default.removeItem(at: url)
        let reopened = try ProjectStorage.load(from: package)
        XCTAssertEqual(reopened.clips, project.clips)
        var reference = baseline
        reference.media = reopened.media
        let original = generator(try await CompositionBuilder.build(reference, renderScale: 1.0 / 6))
        let bundle = try await CompositionBuilder.build(reopened, renderScale: 1.0 / 6)
        XCTAssertEqual(bundle.composition.duration.seconds, 8, accuracy: 1.0 / 600)
        XCTAssertTrue(bundle.audioMix.inputParameters.isEmpty)
        let preview = generator(bundle)
        let early = try await frame(preview, at: 0)
        let late = try await frame(preview, at: 7.8)
        XCTAssertGreaterThan(difference(early, late), 40, "Animated stills must not be frozen or blank")
        for time in [0.0, 1.5, 2.9, 3.0, 3.1, 5.9, 6.0, 7.8] {
            let expected = try await frame(original, at: time)
            let actual = try await frame(preview, at: time)
            XCTAssertLessThan(difference(expected, actual), 0.5, "Splits changed the camera path at \(time)")
        }
        let output = directory.appendingPathComponent("pictures.mp4")
        let exporter = try bundle.exporter(to: output)
        await exporter.export()
        XCTAssertEqual(exporter.status, .completed, exporter.error?.localizedDescription ?? "")
        let asset = AVURLAsset(url: output)
        let duration = try await asset.load(.duration)
        XCTAssertEqual(duration.seconds, 8, accuracy: 1.0 / 30)
        let exported = AVAssetImageGenerator(asset: asset)
        exported.requestedTimeToleranceBefore = .zero
        exported.requestedTimeToleranceAfter = .zero
        for time in [0.2, 3.2, 6.2, 7.8] {
            let expected = try await frame(preview, at: time)
            let actual = try await frame(exported, at: time)
            XCTAssertLessThan(difference(expected, actual), 6, "Export must match the preview camera at \(time)")
        }
        let boundary = reopened.clips[1].framingKeyframes!.first!
        var edited = reopened
        let pose = FramingTransform(centerX: 0.15, centerY: 0.4, zoom: 4, rotation: -20)
        try edited.updateFramingKeyframe(clipID: edited.clips[1].id, keyframeID: boundary.id, transform: pose)
        try ProjectStorage.save(edited, to: package)
        let linked = try ProjectStorage.load(from: package)
        XCTAssertEqual(linked.clips[0].framingTransform(at: 3), pose)
        XCTAssertEqual(linked.clips[1].framingTransform(at: 3), pose)
        let linkedFrames = generator(try await CompositionBuilder.build(linked, renderScale: 1.0 / 6))
        let nearLeft = try await frame(linkedFrames, at: 3 - 1.0 / 30)
        let nearRight = try await frame(linkedFrames, at: 3)
        XCTAssertLessThan(difference(nearLeft, nearRight), 12, "Edited linked boundary should remain visually continuous")
    }

    @MainActor
    func testAspectOrientationTransparencyAndCameraGeometry() async throws {
        let directory = try fixtureDirectory()
        let url = directory.appendingPathComponent("portrait.tiff")
        try fixture(at: url, orientation: 6, transparent: true)
        let source = try StillImage.image(at: url)
        var project = Project()
        let media = try StillImage.importMedia(from: url)
        project.media = [media]
        project.clips = [Clip(mediaID: media.id, sourceOut: 1)]
        let preview = generator(try await CompositionBuilder.build(project, renderScale: 1.0 / 6))
        let image = try await frame(preview, at: 0.5)
        XCTAssertEqual(Array(pixel(image, x: 0.1, y: 0.5).prefix(3)), [0, 0, 0], "Portrait picture should be pillarboxed, not stretched")
        let sourcePixel = pixel(source, x: 0.25, y: 0.25)
        let outputPixel = pixel(image, x: 0.43, y: 0.25)
        XCTAssertEqual(Array(outputPixel.prefix(3)), Array(sourcePixel.prefix(3)))
        let id = project.clips[0].id
        try project.setFramingKeyframe(clipID: id, at: 0, transform: .init(centerX: 0.25, centerY: 0.25, zoom: 4, rotation: 90))
        try project.setFramingKeyframe(clipID: id, at: 1, transform: .init(centerX: 0.25, centerY: 0.25, zoom: 4, rotation: 90))
        let framed = generator(try await CompositionBuilder.build(project, renderScale: 1.0 / 6))
        let framedImage = try await frame(framed, at: 0.5)
        XCTAssertEqual(Array(pixel(framedImage, x: 0.5, y: 0.5).prefix(3)), Array(sourcePixel.prefix(3)), "The requested source camera center must land at the output center")
        XCTAssertGreaterThan(difference(image, framedImage), 30)
        // Camera rotation is inverse image rotation: a source point right of camera center moves upward.
        let square = CIImage(color: .red).cropped(to: CGRect(x: 75, y: 45, width: 10, height: 10))
        let transformed = FramingRenderer.apply(.init(rotation: 90), to: square.composited(over: CIImage(color: .clear).cropped(to: CGRect(x: 0, y: 0, width: 100, height: 100))), bounds: CGRect(x: 0, y: 0, width: 100, height: 100))
        let rotated = try XCTUnwrap(CIContext().createCGImage(transformed, from: CGRect(x: 0, y: 0, width: 100, height: 100)))
        XCTAssertEqual(pixel(rotated, x: 0.5, y: 0.2)[0], 255)
        XCTAssertEqual(pixel(rotated, x: 0.8, y: 0.5)[3], 0)
    }

    @MainActor
    func testSplittingLegacyStaticZoomPreservesFitAndFillPixels() async throws {
        let directory = try fixtureDirectory()
        let pictureURL = directory.appendingPathComponent("portrait.tiff")
        let movieURL = directory.appendingPathComponent("portrait.mov")
        try fixture(at: pictureURL, orientation: 6)
        try await DemoMedia.create(at: movieURL, seconds: 2, width: 320, height: 180, rotated: true)
        let sources = [try StillImage.importMedia(from: pictureURL), MediaItem(name: "Video", path: movieURL.path, duration: 2, kind: .video)]
        for media in sources {
            var project = Project()
            project.media = [media]
            var clip = Clip(mediaID: media.id, sourceOut: 2)
            clip.zoom = 1.7
            clip.speed = 2
            project.clips = [clip]
            var split = project
            try split.split(at: 0.5)
            for fill in [false, true] {
                var settings = ExportPreset.whatsapp.settings
                settings.resolution = 360
                settings.fillFrame = fill
                let original = generator(try await CompositionBuilder.build(project, exportSettings: settings))
                let divided = generator(try await CompositionBuilder.build(split, exportSettings: settings))
                for time in [0.2, 0.5, 0.8] {
                    let expected = try await frame(original, at: time)
                    let actual = try await frame(divided, at: time)
                    XCTAssertLessThan(difference(expected, actual), 0.1, "Seeding a split must preserve legacy \(media.kind) fit/fill pixels")
                }
            }
        }
    }

    @MainActor
    func testMixedPictureVideoTransitionOverlayAndConfiguredExport() async throws {
        let directory = try fixtureDirectory()
        let pictureURL = directory.appendingPathComponent("overlay.png")
        let movieURL = directory.appendingPathComponent("movie.mov")
        try fixture(at: pictureURL, transparent: true)
        try await DemoMedia.create(at: movieURL, seconds: 2, width: 320, height: 180, rotated: true)
        let picture = try StillImage.importMedia(from: pictureURL)
        let movie = MediaItem(name: "Original movie", path: movieURL.path, duration: 2, kind: .video)
        var project = Project()
        project.media = [picture, movie]
        var first = Clip(mediaID: picture.id, sourceOut: 1.7)
        first.speed = 1.3
        var second = Clip(mediaID: movie.id, sourceOut: 1.8)
        second.sourceIn = 0.1
        second.speed = 1.5
        project.clips = [first, second]
        try project.setFramingKeyframe(clipID: second.id, at: 0.1, transform: .init(zoom: 1))
        try project.setFramingKeyframe(clipID: second.id, at: 1.8, transform: .init(centerX: 0.7, zoom: 2, rotation: -25))
        project.transitions = [ClipTransition(from: first.id, to: second.id, durationFrames: 12)]
        var overlay = OverlayClip(mediaID: picture.id, sourceOut: 0.9)
        overlay.start = 0.2
        overlay.fill = true
        overlay.rotation = 15
        project.overlays = [overlay]
        try project.setFramingKeyframe(clipID: overlay.id, at: 0, transform: .init(zoom: 1))
        try project.setFramingKeyframe(clipID: overlay.id, at: 0.9, transform: .init(centerX: 0.3, zoom: 2, rotation: 60))
        try project.splitOverlay(overlay.id, at: 0.7)
        var settings = ExportPreset.whatsapp.settings
        settings.resolution = 360
        settings.frameRate = 25
        let bundle = try await CompositionBuilder.build(project, exportSettings: settings)
        let preview = generator(bundle)
        let transitionTime = project.schedule[1].start + 0.2
        let output = directory.appendingPathComponent("mixed.mp4")
        try await MovieExporter().write(bundle, to: output, settings: settings) { _ in }
        let exported = AVAssetImageGenerator(asset: AVURLAsset(url: output))
        exported.requestedTimeToleranceBefore = .zero
        exported.requestedTimeToleranceAfter = .zero
        for time in [0.0, 0.4, 0.72, (transitionTime * 25).rounded() / 25, 1.8] {
            let expected = try await frame(preview, at: time)
            let actual = try await frame(exported, at: time)
            XCTAssertGreaterThan(Set(rgba(actual)).count, 20, "Mixed still/video output must decode visible pixels")
            XCTAssertLessThan(difference(expected, actual), 8, "Mixed preview/export mismatch at \(time)")
        }
    }
}
