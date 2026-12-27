import AppKit
import AVFoundation
import CoreImage
import CutRoomCore
import SwiftUI
import XCTest
@testable import CutRoom

@MainActor
private final class TimelineClickFixture {
    let editor: EditorStore
    let window: NSWindow
    let host: NSHostingView<CutRoom.TimelineView>
    let surface: CutRoom.TimelineView.TimelineKeyboardShortcuts.Surface
    let scroll: NSScrollView
    let clip: Clip
    let text: TextClip
    let audio: AudioClip

    init(directory: URL, videoURL: URL, audioURL: URL) throws {
        _ = NSApplication.shared
        editor = EditorStore(recoveryDirectory: directory)
        let media = MediaItem(name: "Video", path: videoURL.path, duration: 10, kind: .video)
        let music = MediaItem(name: "Audio", path: audioURL.path, duration: 10, kind: .audio)
        let clip = Clip(mediaID: media.id, sourceOut: 10)
        let text = TextClip(start: 1, duration: 4)
        let audio = AudioClip(mediaID: music.id, sourceOut: 10)
        self.clip = clip
        self.text = text
        self.audio = audio
        editor.edit("Timeline fixture") {
            $0.media = [media, music]
            $0.clips = [clip]
            $0.textClips = [text]
            $0.audio = [audio]
        }
        editor.selectClip(clip.id)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
                          styleMask: [.borderless], backing: .buffered, defer: false)
        host = NSHostingView(rootView: CutRoom.TimelineView(editor: editor))
        let container = NSView(frame: try XCTUnwrap(window.contentView).bounds)
        host.frame = container.bounds
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        window.contentView = container
        window.layoutIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))

        func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
            if let result = view as? T { return result }
            for child in view.subviews {
                if let result = find(type, in: child) { return result }
            }
            return nil
        }
        surface = try XCTUnwrap(find(CutRoom.TimelineView.TimelineKeyboardShortcuts.Surface.self, in: host))
        scroll = try XCTUnwrap(find(NSScrollView.self, in: host))
    }

    func position(time: Double, y: Double) -> NSPoint {
        let viewport = NSPoint(x: surface.timelineFrame.minX + time * surface.pixelsPerSecond,
                               y: surface.timelineFrame.minY + y)
        let local = NSPoint(x: viewport.x, y: surface.isFlipped ? viewport.y : surface.bounds.height - viewport.y)
        return surface.convert(local, to: nil)
    }

    func send(_ type: NSEvent.EventType, at location: NSPoint,
              modifiers: NSEvent.ModifierFlags = []) throws {
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location, modifierFlags: modifiers,
                                                     timestamp: ProcessInfo.processInfo.systemUptime,
                                                     windowNumber: window.windowNumber, context: nil,
                                                     eventNumber: 1, clickCount: 1, pressure: 1))
        _ = surface.handle(event)
    }

    func click(time: Double, y: Double) throws {
        let point = position(time: time, y: y)
        try send(.leftMouseDown, at: point)
        try send(.leftMouseUp, at: point)
    }
}

final class TimelineClickTests: XCTestCase {
    func testTimelineBackgroundSeekDoesNotOverridePositionDotSelection() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let videoURL = directory.appendingPathComponent("video.mov")
        try await DemoMedia.create(at: videoURL, seconds: 10, width: 64, height: 64)
        let audioURL = directory.appendingPathComponent("audio.caf")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 441_000))
        buffer.frameLength = 441_000
        try AVAudioFile(forWriting: audioURL, settings: format.settings).write(from: buffer)
        let imageURL = directory.appendingPathComponent("art.png")
        try CIContext().writePNGRepresentation(of: CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 40, height: 40)),
                                               to: imageURL, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        let media = try StillImage.importMedia(from: imageURL)
        let fixture = try await MainActor.run {
            try TimelineClickFixture(directory: directory, videoURL: videoURL, audioURL: audioURL)
        }
        let art: OverlayClip = {
            var art = OverlayClip(mediaID: media.id, sourceOut: 4)
            art.start = 1.745673076923077
            art.gifAnimation = GIFAnimation()
            art.setArtFrame(ArtKeyframe(time: 0.5, pose: art.artPose))
            return art
        }()
        await MainActor.run {
            fixture.editor.edit("Art fixture") { $0.media.append(media); $0.overlays.append(art) }
        }
        for frame in art.editableArtFrames {
            let keyTime = art.start + frame.time * art.duration
            try await MainActor.run {
                let point = fixture.position(time: keyTime + 11 / fixture.surface.pixelsPerSecond, y: 30 + 110 + 16)
                try fixture.send(.leftMouseDown, at: point)
                try fixture.send(.leftMouseUp, at: point)
                // SwiftUI's dot gesture runs after the local event monitor queues its background seek.
                fixture.editor.selectArtFrame(art, frame: frame)
            }
            try await Task.sleep(for: .milliseconds(100))
            await MainActor.run {
                XCTAssertEqual(fixture.editor.selectedArtKeyID, frame.id)
                XCTAssertNil(fixture.editor.error)
                XCTAssertTrue(fixture.editor.inspectingArtFrame, "Background clicks must not cancel art-dot inspection")
                XCTAssertEqual(fixture.editor.playhead, keyTime, accuracy: 1e-9)
                if frame.time == 1 {
                    XCTAssertEqual(fixture.editor.previewPresentationTime, keyTime - 1.0 / 30, accuracy: 1e-9)
                }
            }
        }
        try await MainActor.run {
            let point = fixture.position(time: 2.5, y: 30 + 110 + 16)
            try fixture.send(.leftMouseDown, at: point)
            try fixture.send(.leftMouseUp, at: point)
        }
        try await Task.sleep(for: .milliseconds(100))
        await MainActor.run {
            XCTAssertEqual(fixture.editor.playhead, 2.5, accuracy: 1e-9)
            XCTAssertFalse(fixture.editor.inspectingArtFrame, "An ordinary timeline click must still scrub")
            fixture.editor.reset(Project(), url: nil)
        }
    }

    func testTimelineMouseMonitorSeeksClicksButNotDragsOrModifiedClicks() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let videoURL = directory.appendingPathComponent("video.mov")
        try await DemoMedia.create(at: videoURL, seconds: 10, width: 64, height: 64)
        let audioURL = directory.appendingPathComponent("audio.caf")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 441_000))
        buffer.frameLength = 441_000
        let file = try AVAudioFile(forWriting: audioURL, settings: format.settings)
        try file.write(from: buffer)
        let fixture = try await MainActor.run {
            try TimelineClickFixture(directory: directory, videoURL: videoURL, audioURL: audioURL)
        }
        try await Task.sleep(for: .milliseconds(500))
        await MainActor.run {
            XCTAssertGreaterThan(fixture.surface.timelineFrame.width, 0)
            XCTAssertNil(fixture.editor.error)
        }

        try await MainActor.run {
            try fixture.click(time: 2.4, y: 30 + 110 + 16)
            fixture.editor.selectText(fixture.text.id, at: 2.4)
        }
        try await Task.sleep(for: .milliseconds(200))
        await MainActor.run {
            XCTAssertEqual(fixture.editor.selectedTextID, fixture.text.id)
            XCTAssertEqual(fixture.editor.playhead, 2.4, accuracy: 0.02)
        }
        try await MainActor.run { try fixture.click(time: 6, y: 30 + 20) }
        try await Task.sleep(for: .milliseconds(200))
        await MainActor.run {
            fixture.editor.selectClip(fixture.clip.id, preservingPlayhead: true)
            XCTAssertEqual(fixture.editor.selectedClipID, fixture.clip.id)
            XCTAssertEqual(fixture.editor.playhead, 6, accuracy: 0.02, "A delayed clip-selection gesture must not undo the click seek")
        }
        try await MainActor.run {
            try fixture.click(time: 3, y: 30 + 110 + 32 + TextTimelineTrack.rowHeight + 10)
            fixture.editor.selectAudio(fixture.audio.id)
        }
        try await Task.sleep(for: .milliseconds(200))
        await MainActor.run {
            XCTAssertEqual(fixture.editor.selectedAudioID, fixture.audio.id)
            XCTAssertEqual(fixture.editor.playhead, 3, accuracy: 0.02)
        }
        try await MainActor.run { try fixture.click(time: 5.5, y: 30 + 110 + 16) }
        try await Task.sleep(for: .milliseconds(200))
        await MainActor.run {
            XCTAssertEqual(fixture.editor.playhead, 5.5, accuracy: 0.02)
            XCTAssertEqual(fixture.editor.selectedAudioID, fixture.audio.id)
            fixture.scroll.contentView.scroll(to: NSPoint(x: 250, y: 0))
            fixture.scroll.reflectScrolledClipView(fixture.scroll.contentView)
        }
        try await Task.sleep(for: .milliseconds(200))
        try await MainActor.run { try fixture.click(time: 7, y: 30 + 110 + 16) }
        try await Task.sleep(for: .milliseconds(200))
        await MainActor.run { XCTAssertEqual(fixture.editor.playhead, 7, accuracy: 0.02) }
        try await MainActor.run { try fixture.click(time: 11, y: 30 + 110 + 16) }
        try await Task.sleep(for: .milliseconds(200))
        await MainActor.run {
            XCTAssertEqual(fixture.editor.playhead, 10, accuracy: 0.02)
            fixture.scroll.contentView.scroll(to: .zero)
            fixture.scroll.reflectScrolledClipView(fixture.scroll.contentView)
        }
        try await Task.sleep(for: .milliseconds(200))
        try await MainActor.run {
            let start = fixture.position(time: 2, y: 30 + 110 + 16)
            let end = fixture.position(time: 3, y: 30 + 110 + 16)
            try fixture.send(.leftMouseDown, at: start)
            try fixture.send(.leftMouseDragged, at: end)
            try fixture.send(.leftMouseUp, at: end)
            try fixture.send(.leftMouseDown, at: start, modifiers: .control)
            try fixture.send(.leftMouseUp, at: start, modifiers: .control)
            let label = fixture.position(time: -0.5, y: 30 + 110 + 16)
            try fixture.send(.leftMouseDown, at: label)
            try fixture.send(.leftMouseUp, at: label)
        }
        try await Task.sleep(for: .milliseconds(300))
        await MainActor.run { XCTAssertEqual(fixture.editor.playhead, 10, accuracy: 0.02) }

        try await MainActor.run {
            fixture.editor.preview(fixture.editor.project.media[0])
            try fixture.click(time: 4.5, y: 30 + 110 + 16)
        }
        try await Task.sleep(for: .milliseconds(500))
        await MainActor.run {
            XCTAssertNil(fixture.editor.sourceName)
            XCTAssertNil(fixture.editor.selectedMediaID)
            XCTAssertEqual(fixture.editor.playhead, 4.5, accuracy: 0.02)
            XCTAssertNil(fixture.editor.error)
        }
    }

    func testClipSelectionCanPreserveClickPositionWithoutChangingKeyboardSelection() async throws {
        await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let editor = EditorStore(recoveryDirectory: directory)
            let video = MediaItem(name: "Video", path: directory.appendingPathComponent("video.mov").path, duration: 10, kind: .video)
            let picture = MediaItem(name: "Picture", path: directory.appendingPathComponent("picture.png").path, duration: 5, kind: .image)
            let videoClip = Clip(mediaID: video.id, sourceOut: 10)
            let pictureClip = Clip(mediaID: picture.id, sourceOut: 5)
            editor.edit("Clip selection") {
                $0.media = [video, picture]
                $0.clips = [videoClip, pictureClip]
            }

            editor.seek(6)
            editor.selectClip(videoClip.id, preservingPlayhead: true)
            XCTAssertEqual(editor.playhead, 6, accuracy: 0.001)
            editor.seek(12)
            editor.selectClip(pictureClip.id, preservingPlayhead: true)
            XCTAssertEqual(editor.playhead, 12, accuracy: 0.001)
            editor.seek(15)
            editor.selectClip(pictureClip.id, preservingPlayhead: true)
            XCTAssertEqual(editor.playhead, 15, accuracy: 0.001)
            editor.selectClip(videoClip.id, preservingPlayhead: true)
            XCTAssertEqual(editor.playhead, 0, accuracy: 0.001)
            editor.seek(12)
            editor.selectClip(pictureClip.id)
            XCTAssertEqual(editor.playhead, 10, accuracy: 0.001)
        }
    }
}
