import AppKit
import AVFoundation
import CoreImage
import CutRoomCore
import SwiftUI
import XCTest
@testable import CutRoom

final class MediaSelectionTests: XCTestCase {
    func testPreviewShowsSelectedClipAtCutAndKeepsExactPlayhead() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let blackURL = directory.appendingPathComponent("black.mov")
        let landscapeURL = directory.appendingPathComponent("landscape.mov")
        try await DemoMedia.create(at: blackURL, seconds: 1, width: 64, height: 64, solidBlack: true)
        try await DemoMedia.create(at: landscapeURL, seconds: 1, width: 64, height: 64)
        let blackMedia = MediaItem(name: "Black", path: blackURL.path, duration: 1, kind: .video)
        let landscapeMedia = MediaItem(name: "Landscape", path: landscapeURL.path, duration: 1, kind: .video)
        let first = Clip(mediaID: blackMedia.id, sourceOut: 1)
        let second = Clip(mediaID: landscapeMedia.id, sourceOut: 1)
        let firstTitle = TextClip(start: 0, duration: 1)
        let secondTitle = TextClip(start: 1, duration: 1)
        let editor = await MainActor.run {
            let editor = EditorStore(recoveryDirectory: directory)
            var project = Project()
            project.media = [blackMedia, landscapeMedia]
            project.clips = [first, second]
            project.textClips = [firstTitle, secondTitle]
            editor.reset(project, url: nil)
            return editor
        }
        func waitForPreview() async throws {
            for _ in 0..<300 {
                if await MainActor.run(body: { !editor.isBuilding }) { return }
                try await Task.sleep(for: .milliseconds(50))
            }
            XCTFail("Preview did not finish")
        }
        func waitForSeek(_ time: Double) async throws {
            for _ in 0..<200 {
                if await MainActor.run(body: { abs(editor.player.currentTime().seconds - time) < 0.002 }) { return }
                try await Task.sleep(for: .milliseconds(25))
            }
            XCTFail("Preview did not seek to \(time)")
        }
        try await waitForPreview()
        let output = try await MainActor.run {
            XCTAssertNil(editor.error)
            let item = try XCTUnwrap(editor.player.currentItem)
            let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            item.add(output)
            return output
        }
        func previewBrightness(at time: Double) async throws -> CGFloat {
            for _ in 0..<100 {
                let brightness = try await MainActor.run { () throws -> CGFloat? in
                    let requested = CMTime(seconds: time, preferredTimescale: 600)
                    guard output.hasNewPixelBuffer(forItemTime: requested),
                          let buffer = output.copyPixelBuffer(forItemTime: requested, itemTimeForDisplay: nil) else { return nil }
                    let image = CIImage(cvPixelBuffer: buffer)
                    let cgImage = try XCTUnwrap(CIContext().createCGImage(image, from: image.extent))
                    let bitmap = NSBitmapImageRep(cgImage: cgImage)
                    let color = try XCTUnwrap(bitmap.colorAt(x: cgImage.width / 2, y: cgImage.height / 2)?.usingColorSpace(.deviceRGB))
                    return color.redComponent + color.greenComponent + color.blueComponent
                }
                if let brightness { return brightness }
                try await Task.sleep(for: .milliseconds(25))
            }
            throw NSError(domain: "PreviewTest", code: 1, userInfo: [NSLocalizedDescriptionKey: "Preview did not provide a frame"])
        }

        await MainActor.run {
            editor.selectTimelineItem(TimelineNavigationItem(selection: .video(first.id), start: 0, end: 1), at: 1)
            XCTAssertEqual(editor.playhead, 1, accuracy: 0.001)
        }
        try await waitForSeek(1 - 1.0 / 30)
        let firstBrightness = try await previewBrightness(at: 1 - 1.0 / 30)
        await MainActor.run { editor.togglePlayback() }
        var resumedPastCut = false
        for _ in 0..<100 {
            if await MainActor.run(body: { editor.player.rate > 0 && editor.player.currentTime().seconds > 1.02 }) {
                resumedPastCut = true
                break
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(resumedPastCut, "Playback should continue past the cut")
        await MainActor.run {
            if editor.player.rate != 0 { editor.togglePlayback() }
            editor.selectTimelineItem(TimelineNavigationItem(selection: .video(second.id), start: 1, end: 2), at: 1)
            XCTAssertEqual(editor.playhead, 1, accuracy: 0.001)
        }
        try await waitForSeek(1)
        let secondBrightness = try await previewBrightness(at: 1)
        XCTAssertGreaterThan(secondBrightness, firstBrightness + 0.2, "The preview frame must switch with the selected clip at the same cut")

        await MainActor.run {
            editor.seek(1.99)
            XCTAssertEqual(editor.previewPresentationTime, 1.99, accuracy: 0.001, "A position inside the final frame must not be moved to an earlier cut")
        }
        try await waitForSeek(1.99)

        await MainActor.run {
            editor.selectText(firstTitle.id, at: firstTitle.end)
            let overlay = TextPreviewOverlayView(frame: NSRect(x: 0, y: 0, width: 640, height: 360))
            overlay.update(editor, canvas: CGSize(width: 640, height: 360))
            XCTAssertNotNil(overlay.displayedImage, "The title ending at the playhead should remain visible")
            XCTAssertNotNil(overlay.movePoint, "The displayed title should remain selected")
            editor.rebuild(reload: true)
        }
        try await waitForPreview()
        await MainActor.run {
            XCTAssertNil(editor.error)
            XCTAssertEqual(editor.playhead, firstTitle.end, accuracy: 0.001, "Rebuilding must preserve the exact timeline boundary")
        }
        try await waitForSeek(1 - 1.0 / 30)
    }

    func testSelectedAudioAndMediaHaveVisibleYellowOutlines() async throws {
        try await MainActor.run {
            _ = NSApplication.shared
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let editor = EditorStore(recoveryDirectory: directory)
            let media = MediaItem(name: "Audio", path: "/audio.mov", duration: 5, kind: .video)
            let audio = AudioClip(mediaID: media.id, sourceOut: 5)
            editor.edit("Add media and audio") { $0.media = [media]; $0.audio = [audio] }
            @MainActor func yellowPixels<V: View>(_ view: V) throws -> Int {
                let renderer = ImageRenderer(content: view)
                let image = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
                var count = 0
                for y in 0..<image.pixelsHigh {
                    for x in 0..<image.pixelsWide {
                        guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                        if color.redComponent > 0.8, color.greenComponent > 0.8, color.blueComponent < 0.3 { count += 1 }
                    }
                }
                return count
            }

            let audioView = AudioTimelineStrip(editor: editor, clip: audio, pixelsPerSecond: 65,
                                               dragStarted: {}, dragEnded: {}).frame(width: 300, height: 72)
            @MainActor func mediaView() -> some View {
                EditorView(editor: editor).mediaTile(media).frame(width: 140)
            }
            let initialAudio = try yellowPixels(audioView)
            editor.selectAudio(audio.id)
            XCTAssertGreaterThan(try yellowPixels(audioView), initialAudio, "Selecting audio should draw a yellow outline")
            let initialMedia = try yellowPixels(mediaView())
            editor.preview(media)
            XCTAssertGreaterThan(try yellowPixels(mediaView()), initialMedia, "Selecting media should draw a yellow outline")
            XCTAssertEqual(try yellowPixels(audioView), initialAudio, "Source preview should clear the audio outline")
        }
    }

    func testPreviewSelectionTracksMediaIdentityAndRemoval() async {
        await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let editor = EditorStore(recoveryDirectory: directory)
            let first = MediaItem(name: "Same name", path: "/first.mov", duration: 2, kind: .video)
            let second = MediaItem(name: "Same name", path: "/second.mov", duration: 2, kind: .video)
            editor.edit("Add media") { $0.media = [first, second] }

            editor.preview(first)
            XCTAssertEqual(editor.selectedMediaID, first.id)
            editor.preview(second)
            XCTAssertEqual(editor.selectedMediaID, second.id)
            editor.rebuild()
            XCTAssertNil(editor.selectedMediaID, "Returning to the timeline clears the library selection")
            editor.preview(second)
            editor.removeMedia(second.id)
            XCTAssertNil(editor.selectedMediaID)
            editor.undo()
            XCTAssertNil(editor.selectedMediaID, "Undoing removal must not silently select media")
        }
    }

    func testTimelineAndSourceSelectionsFollowPreviewMode() async {
        await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let editor = EditorStore(recoveryDirectory: directory)
            let media = MediaItem(name: "Video", path: "/video.mov", duration: 10, kind: .video)
            let first = Clip(mediaID: media.id, sourceOut: 5)
            let second = Clip(mediaID: media.id, sourceOut: 5)
            var audio = AudioClip(mediaID: media.id, sourceOut: 2)
            audio.start = 3
            var overlay = OverlayClip(mediaID: media.id, sourceOut: 2)
            overlay.start = 4
            let text = TextClip(start: 2, duration: 2)
            var project = Project()
            project.media = [media]
            project.clips = [first, second]
            project.audio = [audio]
            project.overlays = [overlay]
            project.textClips = [text]

            editor.reset(project, url: nil)
            XCTAssertEqual(editor.selectedClipID, first.id, "A loaded project selects the clip shown at the start")
            XCTAssertNil(editor.selectedMediaID)

            @MainActor func selectSource() {
                editor.preview(media)
                XCTAssertEqual(editor.selectedMediaID, media.id)
                XCTAssertNil(editor.navigableTimelineSelection)
                XCTAssertNil(editor.selectedBoundaryFrom)
            }
            @MainActor func assertTimeline(_ selection: TimelineClipSelection) {
                XCTAssertEqual(editor.navigableTimelineSelection, selection)
                XCTAssertNil(editor.selectedMediaID)
                XCTAssertNil(editor.sourceName)
            }

            selectSource()
            editor.selectClip(second.id)
            assertTimeline(.video(second.id))
            XCTAssertEqual(editor.playhead, 5, accuracy: 0.01)
            selectSource()
            editor.selectAudio(audio.id)
            assertTimeline(.audio(audio.id))
            XCTAssertEqual(editor.playhead, audio.start, accuracy: 0.01)
            selectSource()
            editor.selectOverlay(overlay.id)
            assertTimeline(.overlay(overlay.id))
            XCTAssertEqual(editor.playhead, overlay.start, accuracy: 0.01)
            selectSource()
            editor.selectText(text.id, at: text.start)
            assertTimeline(.text(text.id))
            selectSource()
            editor.selectBoundary(after: first.id)
            XCTAssertEqual(editor.selectedBoundaryFrom, first.id)
            XCTAssertNil(editor.selectedMediaID)
            XCTAssertNil(editor.sourceName)
            selectSource()
            editor.rebuild()
            assertTimeline(.video(first.id))

            selectSource()
            editor.add(media)
            XCTAssertNil(editor.selectedMediaID)
            XCTAssertNil(editor.sourceName)
            XCTAssertEqual(editor.selectedClipID, editor.project.clips.last?.id)
            XCTAssertEqual(editor.playhead, 10, accuracy: 0.01)
        }
    }

    func testInitialSelectionUsesOnlyClipsAtTheStart() async {
        await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let editor = EditorStore(recoveryDirectory: directory)
            let media = MediaItem(name: "Audio", path: "/audio.mov", duration: 4, kind: .audio)
            var audio = AudioClip(mediaID: media.id, sourceOut: 2)
            audio.start = 1
            var project = Project()
            project.media = [media]
            project.audio = [audio]
            editor.reset(project, url: nil)
            XCTAssertNil(editor.navigableTimelineSelection, "Nothing is selected when the start is empty")
            audio.start = 0
            project.audio = [audio]
            editor.reset(project, url: nil)
            XCTAssertEqual(editor.selectedAudioID, audio.id)
            editor.reset(Project(), url: nil)
            XCTAssertNil(editor.navigableTimelineSelection)
            XCTAssertNil(editor.selectedMediaID)
        }
    }

    func testFailedPreviewRestoresSelectionForTheReadyPreview() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let videoURL = directory.appendingPathComponent("video.mov")
        try await DemoMedia.create(at: videoURL, seconds: 1, width: 64, height: 64)
        let media = MediaItem(name: "Good", path: videoURL.path, duration: 1, kind: .video)
        let missing = MediaItem(name: "Missing", path: directory.appendingPathComponent("missing.mov").path, duration: 1, kind: .video)
        let clip = Clip(mediaID: media.id, sourceOut: 1)
        let editor = await MainActor.run {
            let editor = EditorStore(recoveryDirectory: directory)
            var project = Project()
            project.media = [media, missing]
            project.clips = [clip]
            editor.reset(project, url: nil)
            return editor
        }
        func waitForPreview() async throws {
            for _ in 0..<300 {
                if await MainActor.run(body: { !editor.isBuilding }) { return }
                try await Task.sleep(for: .milliseconds(50))
            }
            XCTFail("Preview did not finish")
        }

        try await waitForPreview()
        await MainActor.run {
            XCTAssertNil(editor.error)
            XCTAssertEqual(editor.selectedClipID, clip.id)
            editor.preview(missing)
        }
        try await waitForPreview()
        await MainActor.run {
            XCTAssertNotNil(editor.error)
            XCTAssertNil(editor.sourceName)
            XCTAssertNil(editor.selectedMediaID)
            XCTAssertEqual(editor.selectedClipID, clip.id)
            editor.preview(media)
        }
        try await waitForPreview()
        await MainActor.run {
            XCTAssertNil(editor.error)
            XCTAssertEqual(editor.selectedMediaID, media.id)
            XCTAssertNil(editor.selectedClipID)
            editor.preview(missing)
        }
        try await waitForPreview()
        await MainActor.run {
            XCTAssertNotNil(editor.error)
            XCTAssertEqual(editor.sourceName, media.name)
            XCTAssertEqual(editor.selectedMediaID, media.id)
            XCTAssertNil(editor.navigableTimelineSelection)

            var replacement = editor.project
            replacement.clips[0].mediaID = missing.id
            editor.reset(replacement, url: nil)
        }
        try await waitForPreview()
        await MainActor.run {
            XCTAssertNotNil(editor.error)
            XCTAssertNil(editor.selectedMediaID, "A failed new project must not select media from the previous project")
            XCTAssertNil(editor.navigableTimelineSelection, "A failed new project must not select a clip from an unavailable preview")
        }
    }
}
