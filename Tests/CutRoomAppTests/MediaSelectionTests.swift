import AppKit
import AVFoundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import CutRoomCore
import SwiftUI
import XCTest
@testable import CutRoom

final class MediaSelectionTests: XCTestCase {
    @MainActor
    func testInspectorVolumeEndpointsCoverVisibleRangeAndRounding() throws {
        var audio = AudioClip(mediaID: UUID(), sourceOut: 6)
        audio.sourceIn = 1
        audio.start = 1
        audio.volumePoints = [VolumePoint(time: 1, gain: 0.5), VolumePoint(time: 6, gain: 1.5)]
        let visible = audio.timelineEnvelope(projectDuration: 3)
        XCTAssertEqual(visible.sourceOut, 3)
        XCTAssertEqual(visible.missingVolumeEndpointTimes, [3])
        XCTAssertEqual(visible.envelopeGain(at: 3), 0.9, accuracy: 1e-9)
        XCTAssertEqual(visible.visibleVolumePoints.map(\.time), [1])
        XCTAssertEqual(audio.volumePoints?.last?.time, 6)
        var rounded = visible
        rounded.volumePoints?.append(VolumePoint(time: 3 + 0.0001, gain: 0.9))
        XCTAssertTrue(rounded.missingVolumeEndpointTimes.isEmpty)
        XCTAssertEqual(rounded.visibleVolumePoints.count, 2)
        rounded.volumePoints = nil
        XCTAssertEqual(rounded.missingVolumeEndpointTimes, [1, 3])
    }

    @MainActor
    func testInspectorVolumeLineShiftPreservesShapeBoundsAndUndo() throws {
        let editor = EditorStore(recoveryDirectory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { editor.reset(Project(), url: nil) }
        let media = MediaItem(name: "Audio", path: "/fixture.wav", duration: 6, kind: .audio)
        var audio = AudioClip(mediaID: media.id, sourceOut: 6)
        audio.sourceIn = 1
        audio.volumePoints = [
            VolumePoint(time: 0, gain: 0.2),
            VolumePoint(time: 1, gain: 0.5),
            VolumePoint(time: 3, gain: 1),
            VolumePoint(time: 6, gain: 1.5)
        ]
        editor.edit("Envelope fixture") { $0.media = [media]; $0.audio = [audio] }
        editor.selectAudio(audio.id)
        let original = editor.project
        let raised = audio.shiftedVolumePoints(by: 1)
        for (old, new) in zip(try XCTUnwrap(audio.volumePoints), raised) {
            XCTAssertEqual(new.id, old.id)
            XCTAssertEqual(new.time, old.time)
            XCTAssertEqual(new.gain, old.gain + 0.5, accuracy: 1e-9)
        }
        editor.setVolumeEnvelope(raised)
        XCTAssertEqual(editor.project.audio[0].volume, audio.volume)
        XCTAssertEqual(editor.project.audio[0].volumePoints, raised)
        let changed = editor.project
        editor.undo()
        XCTAssertEqual(editor.project, original)
        editor.redo()
        XCTAssertEqual(editor.project, changed)
        let lowered = audio.shiftedVolumePoints(by: -1)
        for (old, new) in zip(try XCTUnwrap(audio.volumePoints), lowered) {
            XCTAssertEqual(new.gain, old.gain - 0.2, accuracy: 1e-9)
        }
        audio.volumePoints = nil
        let neutralShift = audio.shiftedVolumePoints(by: -0.25)
        XCTAssertEqual(neutralShift.map(\.time), [1, 6])
        XCTAssertEqual(neutralShift.map(\.gain), [0.75, 0.75])
        XCTAssertNil(editor.error)
    }

    @MainActor
    func testInspectorVolumeEndDotIsRenderedWithoutStoredEndpoint() throws {
        _ = NSApplication.shared
        let editor = EditorStore(recoveryDirectory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { editor.reset(Project(), url: nil) }
        var audio = AudioClip(mediaID: UUID(), sourceOut: 6)
        audio.volumePoints = [VolumePoint(time: 0, gain: 1), VolumePoint(time: 6, gain: 1)]
        let visible = audio.timelineEnvelope(projectDuration: 3)
        let host = NSHostingView(rootView: VolumeEnvelopeView(editor: editor, clip: visible)
            .frame(width: 300, height: 250, alignment: .top)
            .background(Color.black).preferredColorScheme(.dark))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 250),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        var accentPixels = 0
        let scale = Double(bitmap.pixelsWide) / 300
        // Beyond the line's right edge, only the endpoint dot contributes accent pixels.
        for x in Int(294 * scale)..<Int(298 * scale) {
            for y in 0..<Int(130 * scale) {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if color.greenComponent > 0.5 && color.greenComponent > color.redComponent * 1.2 {
                    accentPixels += 1
                }
            }
        }
        XCTAssertGreaterThan(accentPixels, 10, "The visible end needs a dot even when the source endpoint is offscreen")
    }

    @MainActor
    func testApplyToAllFramesDefaultsAndAddingFramesSwitchesToSingleEditing() throws {
        let editor = EditorStore(recoveryDirectory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { editor.reset(Project(), url: nil) }
        let media = MediaItem(name: "Art", path: "/fixture.png", duration: 4, kind: .image)
        var art = OverlayClip(mediaID: media.id, sourceOut: 4)
        art.gifAnimation = .noEffects
        var text = TextClip(start: 0, duration: 4)
        text.resetAppearance()
        editor.edit("Frame fixture") { $0.media = [media]; $0.overlays = [art]; $0.textClips = [text] }
        XCTAssertTrue(editor.appliesToAllFrames(.overlay(art.id)))
        XCTAssertTrue(editor.appliesToAllFrames(.text(text.id)))
        editor.selectArtFrame(art, frame: try XCTUnwrap(art.editableArtFrames.first))
        let artPose = ArtPose(x: 0.2, y: 0.3, width: 0.4, height: 0.5, rotation: 20)
        editor.editArtPose(artPose)
        XCTAssertTrue(try XCTUnwrap(editor.selectedOverlay).editableArtFrames.allSatisfy { $0.pose == artPose })
        let allArt = editor.project
        editor.undo()
        XCTAssertEqual(editor.project.overlays[0], art)
        editor.redo()
        XCTAssertEqual(editor.project, allArt)
        let updatedArt = try XCTUnwrap(editor.selectedOverlay)
        editor.addArtFrame(updatedArt, at: 0.5)
        XCTAssertFalse(editor.appliesToAllFrames(.overlay(art.id)))
        XCTAssertEqual(editor.notice, "Now editing this frame only")
        var movedArt = artPose
        movedArt.x = 0.4
        editor.editArtPose(movedArt)
        XCTAssertEqual(editor.project.overlays[0].artPose(at: 0), artPose)
        XCTAssertEqual(editor.project.overlays[0].artPose(at: 0.5), movedArt)
        XCTAssertEqual(editor.project.overlays[0].artPose(at: 1), artPose)
        editor.applyToAllFrames[.overlay(art.id)] = true
        let beforeToggle = editor.project
        editor.addArtFrame(try XCTUnwrap(editor.selectedOverlay), at: 0.5)
        XCTAssertTrue(editor.appliesToAllFrames(.overlay(art.id)), "Selecting an existing frame must not uncheck the setting")
        XCTAssertEqual(editor.project, beforeToggle, "Checking the setting must not edit frames")

        editor.selectTextFrame(text, key: text.keyframes[0])
        let textPose = TextPose(x: 0.2, y: 0.3, zoom: 2, rotation: 20)
        editor.editTextPose(textPose)
        XCTAssertTrue(try XCTUnwrap(editor.selectedText).editableFrames.allSatisfy { $0.pose == textPose })
        editor.addTextFrame(text.id, at: 2)
        XCTAssertFalse(editor.appliesToAllFrames(.text(text.id)))
        var movedText = textPose
        movedText.x = 0.4
        editor.editTextPose(movedText)
        XCTAssertEqual(editor.project.textClips[0].pose(at: 0), textPose)
        XCTAssertEqual(editor.project.textClips[0].pose(at: 2), movedText)
        XCTAssertEqual(editor.project.textClips[0].pose(at: 4), textPose)
        editor.selectArtFrame(updatedArt, frame: try XCTUnwrap(updatedArt.editableArtFrames.first))
        XCTAssertTrue(editor.appliesToAllFrames(.overlay(art.id)), "Each clip retains its own choice while switching selection")
        editor.applyToAllFrames = [:]
        XCTAssertFalse(editor.appliesToAllFrames(.overlay(art.id)), "Existing position animation defaults to single-frame editing")
        XCTAssertFalse(editor.appliesToAllFrames(.text(text.id)))
        XCTAssertNil(editor.error)
    }

    @MainActor
    func testRecheckingAllFramesPreservesMotionSizeRatiosAndCurves() throws {
        let editor = EditorStore(recoveryDirectory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { editor.reset(Project(), url: nil) }
        let media = MediaItem(name: "Art", path: "/fixture.png", duration: 4, kind: .image)
        var art = OverlayClip(mediaID: media.id, sourceOut: 4)
        art.gifAnimation = .noEffects
        art.artKeyframes = [
            ArtKeyframe(time: 0, pose: ArtPose(x: 0.1, y: 0.2, width: 0.2, height: 0.2, rotation: 0)),
            ArtKeyframe(time: 0.5, pose: ArtPose(x: 0.3, y: 0.4, width: 0.3, height: 0.3, rotation: 10)),
            ArtKeyframe(time: 1, pose: ArtPose(x: 0.5, y: 0.6, width: 0.4, height: 0.4, rotation: 20))
        ]
        var text = TextClip(start: 0, duration: 4)
        text.keyframes = [
            TextKeyframe(time: 0, pose: TextPose(x: 0.1, y: 0.2, zoom: 1, rotation: 0)),
            TextKeyframe(time: 2, pose: TextPose(x: 0.3, y: 0.4, zoom: 2, rotation: 10)),
            TextKeyframe(time: 4, pose: TextPose(x: 0.5, y: 0.6, zoom: 3, rotation: 20))
        ]
        editor.edit("Motion fixture") { $0.media = [media]; $0.overlays = [art]; $0.textClips = [text] }
        editor.selectArtFrame(art, frame: art.editableArtFrames[1])
        XCTAssertFalse(editor.appliesToAllFrames(.overlay(art.id)))
        editor.applyToAllFrames[.overlay(art.id)] = true
        editor.editArtPose(ArtPose(x: 0.4, y: 0.5, width: 0.6, height: 0.6, rotation: 20))
        for (old, updated) in zip(art.editableArtFrames, editor.project.overlays[0].editableArtFrames) {
            XCTAssertEqual(updated.pose.x, old.pose.x + 0.1, accuracy: 1e-9)
            XCTAssertEqual(updated.pose.y, old.pose.y + 0.1, accuracy: 1e-9)
            XCTAssertEqual(updated.pose.width, old.pose.width * 2, accuracy: 1e-9)
            XCTAssertEqual(updated.pose.height, old.pose.height * 2, accuracy: 1e-9)
            XCTAssertEqual(updated.pose.rotation, old.pose.rotation + 10)
            XCTAssertEqual(updated.id, old.id)
            XCTAssertEqual(updated.time, old.time)
            XCTAssertEqual(updated.arrive, old.arrive)
            XCTAssertEqual(updated.depart, old.depart)
        }
        let movedArt = editor.project
        editor.undo()
        XCTAssertEqual(editor.project.overlays[0], art)
        editor.redo()
        XCTAssertEqual(editor.project, movedArt)
        editor.selectTextFrame(text, key: text.keyframes[1])
        editor.applyToAllFrames[.text(text.id)] = true
        editor.editTextPose(TextPose(x: 0.4, y: 0.5, zoom: 4, rotation: 20))
        let movedText = editor.project
        for (old, updated) in zip(text.keyframes, editor.project.textClips[0].keyframes) {
            XCTAssertEqual(updated.pose.x, old.pose.x + 0.1, accuracy: 1e-9)
            XCTAssertEqual(updated.pose.y, old.pose.y + 0.1, accuracy: 1e-9)
            XCTAssertEqual(updated.pose.zoom, old.pose.zoom * 2)
            XCTAssertEqual(updated.pose.rotation, old.pose.rotation + 10)
            XCTAssertEqual(updated.id, old.id)
            XCTAssertEqual(updated.time, old.time)
            XCTAssertEqual(updated.enter, old.enter)
            XCTAssertEqual(updated.arrive, old.arrive)
        }
        editor.undo()
        XCTAssertEqual(editor.project.textClips[0], text)
        editor.redo()
        XCTAssertEqual(editor.project, movedText)
        XCTAssertNil(editor.error)
    }

    @MainActor
    func testAllFrameEditsClampTogetherAndSyncLinkedBoundaries() throws {
        let editor = EditorStore(recoveryDirectory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { editor.reset(Project(), url: nil) }
        let media = MediaItem(name: "Art", path: "/fixture.png", duration: 4, kind: .image)
        var art = OverlayClip(mediaID: media.id, sourceOut: 2)
        art.gifAnimation = .noEffects
        art.artKeyframes = [
            ArtKeyframe(time: 0, pose: ArtPose(x: 0.1, y: 0.2, width: 0.2, height: 0.2, rotation: 0)),
            ArtKeyframe(time: 1, pose: ArtPose(x: 0.9, y: 0.2, width: 0.8, height: 0.8, rotation: 0))
        ]
        var neighbor = OverlayClip(mediaID: media.id, sourceOut: 2)
        neighbor.start = 2
        neighbor.gifAnimation = .noEffects
        editor.edit("Linked fixture") { project in
            project.media = [media]; project.overlays = [art, neighbor]
        }
        var linked = editor.project
        try linked.setArtBoundaryLink(art.id, direction: .next, linked: true)
        editor.edit("Link art") { $0 = linked }
        let source = editor.project.overlays[0]
        let neighborEnd = editor.project.overlays[1].artPose(at: 1)
        editor.selectArtFrame(source, frame: source.editableArtFrames[0])
        editor.applyToAllFrames[.overlay(art.id)] = true
        editor.editArtPose(ArtPose(x: 1, y: 0.2, width: 1, height: 1, rotation: 0))
        let updated = editor.project.overlays[0]
        XCTAssertEqual(updated.artPose(at: 0).x, 0.2, accuracy: 1e-9)
        XCTAssertEqual(updated.artPose(at: 1).x, 1, accuracy: 1e-9)
        XCTAssertEqual(updated.artPose(at: 0).width, 0.25, accuracy: 1e-9)
        XCTAssertEqual(updated.artPose(at: 1).width, 1, accuracy: 1e-9)
        XCTAssertEqual(editor.project.overlays[1].artPose(at: 0), updated.artPose(at: 1))
        XCTAssertEqual(editor.project.overlays[1].artPose(at: 1), neighborEnd)
        XCTAssertEqual(updated.linkedNextArtID, neighbor.id)
        let saved = try JSONEncoder().encode(editor.project)
        XCTAssertEqual(try JSONDecoder().decode(Project.self, from: saved), editor.project)
        let before = editor.project
        editor.editArtPose(ArtPose(x: .nan, y: 0, width: 0.2, height: 0.2, rotation: 0))
        XCTAssertNotNil(editor.error)
        XCTAssertEqual(editor.project, before)
    }

    @MainActor
    func testActiveContentFramingIsBrightInInspectorAndUnselectedTimelineClips() throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let editor = EditorStore(recoveryDirectory: directory)
        defer { editor.reset(Project(), url: nil) }
        let media = MediaItem(name: "Art", path: "/fixture.png", duration: 4, kind: .image)
        var art = OverlayClip(mediaID: media.id, sourceOut: 4)
        art.gifAnimation = .noEffects
        let text = TextClip(start: 0, duration: 4)
        editor.edit("Indicator fixture") {
            $0.media = [media]
            $0.clips = [Clip(mediaID: media.id, sourceOut: 4)]
            $0.overlays = [art]
            $0.textClips = [text]
        }

        func yellowPixels<V: View>(_ view: V, width: Double, height: Double) throws -> Int {
            let host = NSHostingView(rootView: view.frame(width: width, height: height)
                .background(Color.black).preferredColorScheme(.dark))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView = host
            defer { window.close() }
            host.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            var count = 0
            for y in 0..<bitmap.pixelsHigh {
                for x in 0..<bitmap.pixelsWide {
                    guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                    if color.redComponent > 0.8, color.greenComponent > 0.7, color.blueComponent < 0.35 { count += 1 }
                }
            }
            return count
        }
        for selection in [TimelineClipSelection.overlay(art.id), .text(text.id)] {
            editor.setTimelineSelection(selection)
            editor.elementInspectorTab = .animation
            let neutralInspector = try yellowPixels(InspectorView(editor: editor), width: 310, height: 1000)
            editor.setTimelineSelection(.video(editor.project.clips[0].id))
            let neutralTimeline = try yellowPixels(CutRoom.TimelineView(editor: editor), width: 600, height: 450)
            editor.edit("Activate content framing") {
                if selection == .overlay(art.id) { $0.overlays[0].clip.zoom = 1.5 }
                else { $0.textClips[0].contentFramingZoom = 1.5 }
            }
            let activeTimeline = try yellowPixels(CutRoom.TimelineView(editor: editor), width: 600, height: 450)
            XCTAssertGreaterThan(activeTimeline, neutralTimeline + 20, "An unselected clip must show the active framing icon")
            editor.setTimelineSelection(selection)
            editor.elementInspectorTab = .animation
            let activeInspector = try yellowPixels(InspectorView(editor: editor), width: 310, height: 1000)
            XCTAssertGreaterThan(activeInspector, neutralInspector + 100, "The active framing heading must be bright yellow")
            editor.edit("Reset content framing") {
                if selection == .overlay(art.id) { $0.overlays[0].clip.zoom = 1 }
                else { $0.textClips[0].contentFramingZoom = nil }
            }
            XCTAssertEqual(try yellowPixels(InspectorView(editor: editor), width: 310, height: 1000), neutralInspector)
        }
        XCTAssertNil(editor.error)
    }

    @MainActor
    func testFramingSeekUsesReversedClipTime() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let media = MediaItem(name: "Video", path: directory.appendingPathComponent("video.mov").path, duration: 10, kind: .video)
        var clip = Clip(mediaID: media.id, sourceOut: 10)
        clip.sourceIn = 2; clip.speed = 2; clip.isReversed = true
        var project = Project()
        project.media = [media]; project.clips = [clip]
        let editor = EditorStore(recoveryDirectory: directory)
        defer { editor.reset(Project(), url: nil) }
        editor.reset(project, url: nil)
        editor.seekFraming(clip.id, sourceTime: 9)
        XCTAssertEqual(editor.playhead, 0.5, accuracy: 1e-9)
    }

    @MainActor
    func testTextContentFramingEditorUndoDuplicateAndLivePreview() throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var title = TextClip(start: 0, duration: 3)
        title.text = "FRAMING TEST"; title.size = 0.2
        title.resetAppearance()
        var project = Project()
        project.textClips = [title]
        let editor = EditorStore(recoveryDirectory: directory)
        defer { editor.reset(Project(), url: nil) }
        editor.reset(project, url: nil)
        editor.selectText(title.id, at: 0.2)
        editor.openFramingEditor()
        XCTAssertTrue(editor.showFramingEditor)
        XCTAssertFalse(try XCTUnwrap(editor.framingClip).hasVisibleFramingChanges)
        let end = try XCTUnwrap(editor.framingClip?.framingKeyframes?.last)
        let transform = FramingTransform(centerX: 0.2, zoom: 2, rotation: 20)
        XCTAssertNotNil(editor.setFramingKeyframe(title.id, id: end.id, time: end.time, transform: transform))
        XCTAssertTrue(try XCTUnwrap(editor.framingClip).hasVisibleFramingChanges)
        editor.undo()
        XCTAssertFalse(try XCTUnwrap(editor.framingClip).hasVisibleFramingChanges)
        editor.redo()
        XCTAssertTrue(try XCTUnwrap(editor.framingClip).hasVisibleFramingChanges)

        let overlay = TextPreviewOverlayView(frame: NSRect(x: 0, y: 0, width: 640, height: 360))
        editor.seek(0.2)
        overlay.update(editor, canvas: CGSize(width: 640, height: 360))
        let first = try XCTUnwrap(overlay.displayedImage?.dataProvider?.data) as Data
        editor.seek(2.4)
        overlay.update(editor, canvas: CGSize(width: 640, height: 360))
        let second = try XCTUnwrap(overlay.displayedImage?.dataProvider?.data) as Data
        XCTAssertNotEqual(first, second, "Content framing must animate even when the outer text pose is unchanged")

        editor.duplicateText(title.id)
        let copy = try XCTUnwrap(editor.project.textClips.last)
        XCTAssertNotEqual(copy.id, title.id)
        let originalFrames = try XCTUnwrap(editor.project.textClips.first?.contentFramingKeyframes)
        let copiedFrames = try XCTUnwrap(copy.contentFramingKeyframes)
        XCTAssertTrue(Set(originalFrames.map(\.id)).isDisjoint(with: Set(copiedFrames.map(\.id))))
        XCTAssertEqual(copy.contentFramingClip.framingTransform(at: 2), editor.project.textClips[0].contentFramingClip.framingTransform(at: 2))
        XCTAssertNil(editor.error)
    }

    @MainActor
    func testClearingLegacyArtFadesKeepsAnimationAndSupportsUndo() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("art.png")
        try CIContext().writePNGRepresentation(of: CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 16, height: 16)),
                                               to: url, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        let media = try StillImage.importMedia(from: url)
        var art = OverlayClip(mediaID: media.id, sourceOut: 3)
        var animation = GIFAnimation.noEffects
        animation.entrance = .fade
        animation.exit = .pop
        art.gifAnimation = animation
        art.clip.fadeIn = 0.5
        art.clip.fadeOut = 1
        var ordinary = OverlayClip(mediaID: media.id, sourceOut: 3)
        ordinary.clip.fadeIn = 0.25
        var project = Project()
        project.media = [media]
        project.overlays = [art, ordinary]
        let editor = EditorStore(recoveryDirectory: directory)
        defer { editor.reset(Project(), url: nil) }
        editor.reset(project, url: nil)

        editor.clearLegacyArtFades(art.id)
        XCTAssertEqual(editor.project.overlays[0].clip.fadeIn, 0)
        XCTAssertEqual(editor.project.overlays[0].clip.fadeOut, 0)
        XCTAssertEqual(editor.project.overlays[0].gifAnimation, animation)
        XCTAssertEqual(editor.project.overlays[1], ordinary)
        editor.undo()
        XCTAssertEqual(editor.project, project)
        editor.redo()
        XCTAssertEqual(editor.project.overlays[0].clip.fadeIn, 0)
        XCTAssertEqual(editor.project.overlays[0].clip.fadeOut, 0)
        XCTAssertNil(editor.error)
    }

    @MainActor
    func testLinkedArtFrameEditsAndSplitUndoTogether() throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("art.png")
        try CIContext().writePNGRepresentation(of: CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 16, height: 16)),
                                               to: url, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        let media = try StillImage.importMedia(from: url)
        var first = OverlayClip(mediaID: media.id, sourceOut: 2)
        first.gifAnimation = .noEffects
        var second = OverlayClip(mediaID: media.id, sourceOut: 2)
        second.start = 2
        second.gifAnimation = .noEffects
        var project = Project()
        project.media = [media]
        project.overlays = [first, second]
        try project.setArtBoundaryLink(first.id, direction: .next, linked: true)
        let editor = EditorStore(recoveryDirectory: directory)
        defer { editor.reset(Project(), url: nil) }
        editor.reset(project, url: nil)
        let start = try XCTUnwrap(editor.project.overlays.first)
        XCTAssertEqual(editor.elementInspectorTab, .specific)
        editor.selectArtFrame(start, frame: try XCTUnwrap(start.editableArtFrames.last))
        XCTAssertEqual(editor.elementInspectorTab, .frame)
        editor.elementInspectorTab = .animation
        editor.selectArtFrame(start, frame: try XCTUnwrap(start.editableArtFrames.last))
        XCTAssertEqual(editor.elementInspectorTab, .frame)
        editor.selectOverlay(second.id)
        XCTAssertEqual(editor.elementInspectorTab, .specific)
        editor.selectArtFrame(start, frame: try XCTUnwrap(start.editableArtFrames.last))
        let pose = ArtPose(x: 0.1, y: 0.3, width: 0.4, height: 0.6, rotation: 20)
        editor.editArtPose(pose)
        XCTAssertEqual(editor.project.overlays[0].artPose(at: 1), pose)
        XCTAssertEqual(editor.project.overlays[1].artPose(at: 0), pose)
        editor.undo()
        XCTAssertEqual(editor.project, project)
        editor.redo()
        XCTAssertEqual(editor.project.overlays[1].artPose(at: 0), pose)

        editor.seek(1)
        let beforeSplit = editor.project
        editor.split()
        XCTAssertNil(editor.error)
        let right = editor.project.overlays[1]
        XCTAssertEqual(editor.project.overlays[0].linkedNextArtID, right.id)
        XCTAssertEqual(right.linkedNextArtID, second.id)
        editor.undo()
        XCTAssertEqual(editor.project, beforeSplit)
        editor.redo()
        editor.duplicate()
        XCTAssertNil(editor.selectedOverlay?.linkedNextArtID)

        var moving = first
        let middle = ArtKeyframe(time: 0.3, pose: ArtPose(x: 0.7, y: 0.4, width: 0.4, height: 0.5, rotation: 20))
        moving.artKeyframes = [
            ArtKeyframe(time: 0, pose: first.artPose),
            middle,
            ArtKeyframe(time: 1, pose: ArtPose(x: 0.9, y: 0.8, width: 0.5, height: 0.5, rotation: 60))
        ]
        project.overlays = [moving]
        try project.splitOverlay(moving.id, at: 1.5)
        let package = directory.appendingPathComponent("linked-art.cutroom")
        try ProjectStorage.save(project, to: package)
        var reopened = try ProjectStorage.load(from: package)
        XCTAssertEqual(reopened.overlays, project.overlays)
        try reopened.overlays[0].setArtBoundaryPose(pose, at: 1)
        try reopened.syncArtBoundaries(from: moving.id)
        XCTAssertEqual(reopened.overlays[1].artPose(at: 0), pose)
        let splitLeft = project.overlays[0]
        let boundary = splitLeft.artPose(at: 1)
        editor.reset(project, url: nil)
        editor.selectArtFrame(splitLeft, frame: try XCTUnwrap(splitLeft.editableArtFrames.first { $0.id == middle.id }))
        editor.editArtPose(ArtPose(x: 0.2, y: 0.2, width: 0.3, height: 0.3, rotation: 0))
        XCTAssertEqual(editor.project.overlays[0].artPose(at: 1), boundary)
        XCTAssertEqual(editor.project.overlays[0].linkedNextArtID, editor.project.overlays[1].id)
        editor.reset(project, url: nil)
        let updatedLeft = editor.project.overlays[0]
        editor.removeArtFrame(updatedLeft, frame: try XCTUnwrap(updatedLeft.editableArtFrames.first { $0.id == middle.id }))
        XCTAssertEqual(editor.project.overlays[0].artPose(at: 1), boundary)
        XCTAssertEqual(editor.project.overlays[0].linkedNextArtID, editor.project.overlays[1].id)
        XCTAssertNil(editor.error)
    }

    @MainActor
    func testTextAnimationIsClipLevelAndLegacyConversionIsUndoable() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let editor = EditorStore(recoveryDirectory: directory)
        defer { editor.reset(Project(), url: nil) }
        editor.addText()
        let title = try XCTUnwrap(editor.selectedText)
        XCTAssertEqual(editor.elementInspectorTab, .specific)
        editor.elementInspectorTab = .animation
        editor.selectTextFrame(title, key: try XCTUnwrap(title.editableFrames.first))
        XCTAssertEqual(editor.elementInspectorTab, .frame)
        XCTAssertEqual(title.clipAnimation, .noEffects)
        editor.addTextFrame(title.id, at: 1)
        let selected = try XCTUnwrap(editor.selectedTextKeyID)
        let frames = try XCTUnwrap(editor.selectedText?.keyframes)
        var animation = GIFAnimation.noEffects
        animation.entrance = .flyLeft
        animation.emphasis = .spin
        animation.exit = .fade
        editor.setTextClipAnimation(animation, label: "Text animation")
        XCTAssertEqual(editor.selectedText?.clipAnimation, animation)
        XCTAssertEqual(TimelineAnimationSummary(animation: animation).labels,
                       ["In: Fly Left", "Emphasis: Spin", "Out: Fade"])
        XCTAssertEqual(editor.selectedText?.keyframes, frames)
        XCTAssertEqual(editor.selectedTextKeyID, selected)
        editor.undo()
        XCTAssertEqual(editor.selectedText?.clipAnimation, .noEffects)
        editor.redo()
        XCTAssertEqual(editor.selectedText?.clipAnimation, animation)

        var legacy = TextClip(start: 0, duration: 3)
        legacy.resetAppearance()
        try legacy.editFrameEffects(id: legacy.keyframes[0].id, entering: true) { $0 = [TextEffect(.wipeRight)] }
        var project = Project()
        project.textClips = [legacy]
        editor.reset(project, url: nil)
        editor.selectText(legacy.id)
        editor.setTextClipAnimation(.noEffects, label: "Replace legacy text effects")
        XCTAssertEqual(editor.selectedText?.clipAnimation, .noEffects)
        editor.undo()
        XCTAssertEqual(editor.selectedText, legacy)
        XCTAssertNil(editor.error)
    }

    @MainActor
    func testArtDragMovesPausedPlayerPixelsBeforeMouseUp() async throws {
        try await checkArtDragAtFirstDot(entrance: .none)
    }

    @MainActor
    func testArtFirstDotRemainsEditableWithFlyOrFadeEntrance() async throws {
        try await checkArtDragAtFirstDot(entrance: .flyLeft)
        try await checkArtDragAtFirstDot(entrance: .fade)
        try await checkArtDragAtFirstDot(entrance: .none, fadeIn: 0.5)
    }

    @MainActor
    func testArtFirstDotOnFractionalDelayedOverlay() async throws {
        try await checkArtDragAtFirstDot(entrance: .none, start: 1.745673076923077)
    }

    @MainActor
    func testArtFirstDotInVideoTimeline() async throws {
        try await checkArtDragAtFirstDot(entrance: .none, start: 5.789963942307693, duration: 0.8728, withVideo: true)
    }

    @MainActor
    func testArtLastDotUsesVisibleFrameAtFractionalClipEnd() async throws {
        try await checkArtDragAtFirstDot(entrance: .none, start: 1.745673076923077, duration: 1.267, withVideo: true,
                                        checkEndPresentation: true)
        try await checkArtDragAtFirstDot(entrance: .none, start: 1.745673076923077, duration: 1.267,
                                        checkEndPresentation: true)
        try await checkArtDragAtFirstDot(entrance: .none, start: 6.1234, duration: 1.267, withVideo: true,
                                        checkEndPresentation: true)
    }

    @MainActor
    private func checkArtDragAtFirstDot(entrance: GIFEdgeAnimation, fadeIn: Double = 0, start: Double = 0,
                                      duration: Double = 4, withVideo: Bool = false,
                                      checkEndPresentation: Bool = false) async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("art.png")
        let context = try XCTUnwrap(CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8,
                                             bytesPerRow: 160, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let media = try StillImage.importMedia(from: url)
        var art = OverlayClip(mediaID: media.id, sourceOut: duration)
        art.start = start
        art.x = 0.1; art.y = 0.3; art.width = 0.2; art.height = 0.2
        var animation = GIFAnimation()
        animation.entrance = entrance; animation.exit = .none
        art.gifAnimation = animation
        art.clip.fadeIn = fadeIn
        art.setArtFrame(ArtKeyframe(time: 0.5, pose: art.artPose))
        var project = Project()
        project.media = [media]; project.overlays = [art]
        if withVideo {
            let videoURL = directory.appendingPathComponent("background.mov")
            try await DemoMedia.create(at: videoURL, seconds: 7, width: 64, height: 64, solidBlack: true)
            let video = MediaItem(name: "Background", path: videoURL.path, duration: 7, kind: .video)
            project.media.append(video)
            project.clips = [Clip(mediaID: video.id, sourceOut: 7)]
        }
        let editor = EditorStore(recoveryDirectory: directory)
        defer { editor.reset(Project(), url: nil) }
        editor.reset(project, url: nil)
        for _ in 0..<300 {
            if !editor.isBuilding { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertFalse(editor.isBuilding)
        XCTAssertNil(editor.error)
        editor.selectOverlay(art.id)
        let item = try XCTUnwrap(editor.player.currentItem)
        var output = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        item.add(output)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 360),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let surface = ArtPreviewOverlayView(frame: NSRect(x: 0, y: 0, width: 640, height: 360))
        window.contentView = surface
        editor.selectArtFrame(art, frame: try XCTUnwrap(art.editableArtFrames.first))
        surface.update(editor)

        func send(_ type: NSEvent.EventType, x: Double) throws {
            let point = surface.convert(CGPoint(x: x * surface.bounds.width, y: 0.4 * surface.bounds.height), to: nil)
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                                       timestamp: ProcessInfo.processInfo.systemUptime,
                                                       windowNumber: window.windowNumber, context: nil,
                                                       eventNumber: 1, clickCount: 1, pressure: 1))
            switch type {
            case .leftMouseDown: surface.mouseDown(with: event)
            case .leftMouseDragged: surface.mouseDragged(with: event)
            case .leftMouseUp: surface.mouseUp(with: event)
            default: XCTFail("Unexpected mouse event")
            }
        }
        func waitForPixels(moved: Bool?) async throws {
            let renderer = CIContext()
            for _ in 0..<120 {
                let time = editor.player.currentTime()
                if output.hasNewPixelBuffer(forItemTime: time),
                   let buffer = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) {
                    let image = CIImage(cvPixelBuffer: buffer)
                    let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.createCGImage(image, from: image.extent)))
                    let old = try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide / 5, y: bitmap.pixelsHigh * 2 / 5)?.usingColorSpace(.deviceRGB))
                    let new = try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide * 3 / 5, y: bitmap.pixelsHigh * 2 / 5)?.usingColorSpace(.deviceRGB))
                    let matches: Bool
                    switch moved {
                    case true: matches = old.redComponent < 0.1 && new.redComponent > 0.9
                    case false: matches = old.redComponent > 0.9 && new.redComponent < 0.1
                    case nil: matches = old.redComponent < 0.1 && new.redComponent < 0.1
                    }
                    if matches { return }
                }
                try await Task.sleep(for: .milliseconds(25))
            }
            XCTFail("Art pixels did not match \(String(describing: moved)) with \(entrance.rawValue) entrance and \(fadeIn)s fade-in at \(editor.playhead) (player \(editor.player.currentTime().seconds))")
        }

        for frame in art.editableArtFrames.reversed() {
            editor.selectArtFrame(art, frame: frame)
            surface.update(editor)
            if checkEndPresentation, frame.time == 1 {
                let end = min(project.duration, art.start + art.duration)
                XCTAssertEqual(editor.playhead, end, accuracy: 1e-9, "The end dot keeps its logical boundary time")
                XCTAssertLessThanOrEqual(editor.previewPresentationTime, end - 1.0 / 30 + 1e-9,
                                         "The preview must seek a visible video frame, not just one editing tick before the end")
                XCTAssertEqual(editor.artPreviewPose, frame.pose)
            }
            try await waitForPixels(moved: false)
        }
        try send(.leftMouseDown, x: 0.2)
        try await Task.sleep(for: .milliseconds(50))
        let pausedTime = editor.player.currentTime().seconds
        try send(.leftMouseDragged, x: 0.6)
        XCTAssertEqual(try XCTUnwrap(editor.artPoseDraft).x, 0.5, accuracy: 1e-9)
        XCTAssertEqual(editor.project, project, "Dragging must not mutate the project before release")
        XCTAssertTrue(editor.player.currentItem === item, "Dragging must not replace the player item")
        XCTAssertFalse(editor.isBuilding)
        try await waitForPixels(moved: true)
        XCTAssertEqual(editor.player.currentTime().seconds, pausedTime, accuracy: 1.0 / 600)
        surface.cancelOperation(nil)
        try await waitForPixels(moved: false)
        XCTAssertNil(editor.artPoseDraft)
        XCTAssertEqual(editor.project, project)

        try send(.leftMouseDown, x: 0.2)
        try send(.leftMouseDragged, x: 0.6)
        try await waitForPixels(moved: true)
        editor.selectedOverlayID = nil
        surface.update(editor)
        try await waitForPixels(moved: entrance == .none && fadeIn == 0 ? false : nil)
        XCTAssertNil(editor.artPoseDraft)
        editor.selectOverlay(art.id)
        surface.update(editor)

        try send(.leftMouseDown, x: 0.2)
        try send(.leftMouseDragged, x: 0.6)
        try await waitForPixels(moved: true)
        try send(.leftMouseUp, x: 0.6)
        XCTAssertEqual(try XCTUnwrap(editor.selectedOverlay).artPose(at: 0).x, 0.5, accuracy: 1e-9)
        XCTAssertNil(editor.artPoseDraft)
        func attachToRebuiltPreview() async throws {
            for _ in 0..<300 {
                if !editor.isBuilding { break }
                try await Task.sleep(for: .milliseconds(25))
            }
            XCTAssertFalse(editor.isBuilding)
            output = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            try XCTUnwrap(editor.player.currentItem).add(output)
            editor.refreshArtPosePreview()
        }
        try await attachToRebuiltPreview()
        try await waitForPixels(moved: true)
        editor.undo()
        XCTAssertEqual(editor.project, project, "The entire drag must undo in one step")
        try await attachToRebuiltPreview()
        try await waitForPixels(moved: false)
        editor.seek(art.start)
        XCTAssertFalse(editor.inspectingArtFrame)
        try await waitForPixels(moved: entrance == .none && fadeIn == 0 ? false : nil)
        editor.selectArtFrame(art, frame: try XCTUnwrap(art.editableArtFrames.first))
        editor.togglePlayback()
        XCTAssertFalse(editor.inspectingArtFrame, "Playback must restore art animations")
        editor.player.pause()
        XCTAssertNil(editor.error)
    }

    @MainActor
    func testTimelinePositionDotsStayVisibleWithoutSelectionOrStoredEndpoints() throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let editor = EditorStore(recoveryDirectory: directory)
        let picture = MediaItem(name: "Picture", path: "/fixture.png", duration: 4, kind: .image)
        let sound = MediaItem(name: "Sound", path: "/fixture.caf", duration: 4, kind: .audio)
        let canvas = Clip(mediaID: picture.id, sourceOut: 4)
        var text = TextClip(start: 0, duration: 4)
        _ = try text.setKeyframe(at: 2, pose: text.pose(at: 2))
        var art = OverlayClip(mediaID: picture.id, sourceOut: 4)
        art.gifAnimation = GIFAnimation()
        art.setArtFrame(ArtKeyframe(time: 0.5, pose: art.artPose))
        let audio = AudioClip(mediaID: sound.id, sourceOut: 4)
        editor.edit("Dot fixture") {
            $0.media = [picture, sound]; $0.clips = [canvas]
            $0.textClips = [text]; $0.overlays = [art]; $0.audio = [audio]
        }
        XCTAssertNil(editor.error)
        let original = editor.project

        func render<V: View>(_ view: V) throws -> NSBitmapImageRep {
            let renderer = ImageRenderer(content: view.background(Color.black).preferredColorScheme(.dark))
            renderer.scale = 1
            return NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
        }
        func hasDot(_ image: NSBitmapImageRep, x: Int, y: Int) -> Bool {
            let scale = Double(image.pixelsWide) / 300
            for row in max(0, Int(Double(y - 6) * scale))...min(image.pixelsHigh - 1, Int(Double(y + 6) * scale)) {
                for column in max(0, Int(Double(x - 6) * scale))...min(image.pixelsWide - 1, Int(Double(x + 6) * scale)) {
                    guard let color = image.colorAt(x: column, y: row)?.usingColorSpace(.deviceRGB) else { continue }
                    if color.greenComponent > 0.7, color.greenComponent > color.redComponent + 0.15,
                       color.blueComponent > 0.5 { return true }
                }
            }
            return false
        }
        let textView = TextTimelineTrack(editor: editor, rows: [[text]], pixelsPerSecond: 75, width: 300)
            .background(Color.black).preferredColorScheme(.dark)
        let titleRenderer = ImageRenderer(content: textView)
        XCTAssertEqual(try XCTUnwrap(titleRenderer.cgImage).height, 80, "Populated Text rows must match the Art and Audio row height.")
        // The text track's native context-menu surface requires a hosting view for pixel capture.
        let host = NSHostingView(rootView: textView)
        host.frame = NSRect(x: 0, y: 0, width: 300, height: 80)
        host.layoutSubtreeIfNeeded()
        let title = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: title)
        for x in [11, 150, 289] { XCTAssertTrue(hasDot(title, x: x, y: 52), "Missing Text dot at \(x)") }
        let artwork = try render(OverlayTimelineStrip(editor: editor, overlay: art, pixelsPerSecond: 75).frame(width: 300, height: 72))
        for x in [11, 150, 289] { XCTAssertTrue(hasDot(artwork, x: x, y: 56), "Missing Art dot at \(x)") }
        let music = try render(TimelineVolumeView(editor: editor, clip: audio, select: {}).frame(width: 300, height: 44))
        for x in [6, 294] { XCTAssertTrue(hasDot(music, x: x, y: 22), "Missing Audio endpoint at \(x)") }
        let camera = try render(FramingTimelineView(editor: editor, clip: canvas).frame(width: 300, height: 44))
        for x in [8, 292] { XCTAssertTrue(hasDot(camera, x: x, y: 22), "Missing Canvas endpoint at \(x)") }
        XCTAssertEqual(editor.project, original, "Displaying endpoint dots must not create saved keyframes or undo entries.")
        editor.reset(Project(), url: nil)
    }

    @MainActor
    func testArtFrameEditingRetimeAndUndo() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let editor = EditorStore(recoveryDirectory: directory)
        defer { editor.reset(Project(), url: nil) }
        let media = MediaItem(name: "Art", path: "/fixture.png", duration: 5, kind: .image)
        var art = OverlayClip(mediaID: media.id, sourceOut: 4)
        art.gifAnimation = GIFAnimation()
        editor.edit("Art fixture") { $0.media = [media]; $0.overlays = [art] }
        XCTAssertNil(editor.error)
        XCTAssertEqual(editor.project.overlays.count, 1)
        editor.selectOverlay(art.id)
        let initial = try XCTUnwrap(editor.selectedOverlay)
        let start = try XCTUnwrap(initial.editableArtFrames.first)
        editor.selectArtFrame(initial, frame: start)
        var pose = start.pose
        pose.x = 0.1
        editor.editArtPose(pose)
        let changed = try XCTUnwrap(editor.selectedOverlay)
        XCTAssertEqual(changed.artPose(at: 0).x, 0.1, accuracy: 1e-9)
        XCTAssertEqual(changed.artPose(at: 1).x, pose.x, accuracy: 1e-9)
        editor.addArtFrame(changed, at: 0.5)
        let withDot = try XCTUnwrap(editor.selectedOverlay)
        let dot = try XCTUnwrap(withDot.editableArtFrames.first { $0.time == 0.5 })
        editor.moveArtFrame(withDot, frame: dot, to: 0.75)
        XCTAssertEqual(editor.selectedOverlay?.editableArtFrames.first { $0.id == dot.id }?.time, 0.75)
        editor.undo()
        XCTAssertEqual(editor.selectedOverlay?.editableArtFrames.first { $0.id == dot.id }?.time, 0.5)
        editor.redo()
        let moved = try XCTUnwrap(editor.selectedOverlay)
        editor.removeArtFrame(moved, frame: try XCTUnwrap(moved.editableArtFrames.first { $0.id == dot.id }))
        XCTAssertFalse(try XCTUnwrap(editor.selectedOverlay).editableArtFrames.contains { $0.id == dot.id })
        let current = try XCTUnwrap(editor.selectedOverlay)
        let end = try XCTUnwrap(current.editableArtFrames.last)
        editor.selectArtFrame(current, frame: end)
        editor.setOverlayPreset(.left)
        let preset = try XCTUnwrap(editor.selectedOverlay)
        XCTAssertEqual(preset.split, .left)
        XCTAssertEqual(preset.artPose(at: 1).width, 0.5)
        XCTAssertEqual(preset.artPose(at: 0).x, 0.1, accuracy: 1e-9)
        XCTAssertNil(editor.error)
    }

    @MainActor
    func testSecondaryClipMovementAndResizingStayInsideVideo() throws {
        let editor = EditorStore()
        defer { editor.reset(Project(), url: nil) }
        let video = MediaItem(name: "Video", path: "/fixture.mov", duration: 20, kind: .video)
        let image = MediaItem(name: "Art", path: "/fixture.png", duration: 5, kind: .image)
        var art = OverlayClip(mediaID: image.id, sourceOut: 2)
        art.start = 1
        var audio = AudioClip(mediaID: video.id, sourceOut: 4)
        audio.sourceIn = 2
        audio.start = 1
        let text = TextClip(start: 1, duration: 2)
        editor.edit("Bounds fixture") {
            $0.media = [video, image]
            $0.clips = [Clip(mediaID: video.id, sourceOut: 5)]
            $0.overlays = [art]
            $0.audio = [audio]
            $0.textClips = [text]
        }
        for selection in [TimelineClipSelection.overlay(art.id), .audio(audio.id), .text(text.id)] {
            editor.beginVolumeGesture()
            XCTAssertTrue(editor.moveTimelineClip(selection, to: 100))
            XCTAssertEqual(editor.timelineClipRange(selection), 3...5)
            editor.beginVolumeGesture()
            XCTAssertTrue(editor.moveTimelineClip(selection, to: -100))
            XCTAssertEqual(editor.timelineClipRange(selection), 0...2)
            editor.beginVolumeGesture()
            XCTAssertTrue(editor.resizeTimelineClip(selection, leading: true, to: 1))
            XCTAssertEqual(editor.timelineClipRange(selection), 1...2)
            editor.beginVolumeGesture()
            XCTAssertTrue(editor.resizeTimelineClip(selection, leading: false, to: 100))
            XCTAssertEqual(editor.timelineClipRange(selection), 1...5)
            editor.beginVolumeGesture()
            XCTAssertTrue(editor.resizeTimelineClip(selection, leading: true, to: -100))
            XCTAssertEqual(editor.timelineClipRange(selection), 0...5)
            let before = editor.project
            editor.beginVolumeGesture()
            XCTAssertTrue(editor.resizeTimelineClip(selection, leading: false, to: -100))
            let shrunk = editor.project
            let range = try XCTUnwrap(editor.timelineClipRange(selection))
            XCTAssertEqual(range.lowerBound, 0)
            XCTAssertEqual(range.upperBound, 1.0 / 600, accuracy: 1e-9)
            editor.undo()
            XCTAssertEqual(editor.project, before)
            editor.redo()
            XCTAssertEqual(editor.project, shrunk)
        }
        XCTAssertEqual(editor.project.duration, 5)
        XCTAssertNil(editor.error)
        let before = editor.project
        XCTAssertFalse(editor.moveTimelineClip(.text(text.id), to: .nan))
        XCTAssertNotNil(editor.error)
        XCTAssertEqual(editor.project, before)
    }

    @MainActor
    func testResizeRespectsSourceMediaAndReversedOverlaySpeed() throws {
        let editor = EditorStore()
        defer { editor.reset(Project(), url: nil) }
        let video = MediaItem(name: "Video", path: "/fixture.mov", duration: 20, kind: .video)
        var overlay = OverlayClip(mediaID: video.id, sourceOut: 8)
        overlay.start = 1
        overlay.clip.sourceIn = 4
        overlay.clip.speed = 2
        overlay.clip.isReversed = true
        var audio = AudioClip(mediaID: video.id, sourceOut: 4)
        audio.start = 1
        audio.sourceIn = 2
        audio.volumePoints = [VolumePoint(time: 2, gain: 0.5), VolumePoint(time: 4, gain: 1)]
        editor.edit("Source bounds fixture") {
            $0.media = [video]
            $0.clips = [Clip(mediaID: video.id, sourceOut: 5)]
            $0.overlays = [overlay]
            $0.audio = [audio]
        }
        XCTAssertTrue(editor.resizeTimelineClip(.overlay(overlay.id), leading: true, to: 2))
        XCTAssertEqual(editor.project.overlays[0].clip.sourceOut, 6)
        XCTAssertEqual(editor.project.overlays[0].clip.sourceIn, 4)
        XCTAssertTrue(editor.resizeTimelineClip(.overlay(overlay.id), leading: false, to: 100))
        XCTAssertEqual(editor.timelineClipRange(.overlay(overlay.id)), 2...5)
        XCTAssertEqual(editor.project.overlays[0].clip.sourceIn, 0)
        XCTAssertTrue(editor.resizeTimelineClip(.audio(audio.id), leading: true, to: -100))
        XCTAssertEqual(editor.project.audio[0].sourceIn, 1)
        XCTAssertTrue(editor.resizeTimelineClip(.audio(audio.id), leading: false, to: 100))
        XCTAssertEqual(editor.timelineClipRange(.audio(audio.id)), 0...5)
        XCTAssertEqual(editor.project.audio[0].sourceOut, 6)
        XCTAssertEqual(editor.project.audio[0].volumePoints, audio.volumePoints)
        XCTAssertNil(editor.error)
    }

    @MainActor
    func testOverlongClipsFitWhenMovedAndNoVideoDoesNotLimitTitles() {
        let editor = EditorStore()
        defer { editor.reset(Project(), url: nil) }
        let video = MediaItem(name: "Video", path: "/fixture.mov", duration: 20, kind: .video)
        let image = MediaItem(name: "Art", path: "/fixture.png", duration: 5, kind: .image)
        var art = OverlayClip(mediaID: image.id, sourceOut: 10)
        art.start = 1
        var audio = AudioClip(mediaID: video.id, sourceOut: 10)
        audio.start = 1
        let text = TextClip(start: 1, duration: 10)
        editor.edit("Overlong fixture") {
            $0.media = [video, image]
            $0.clips = [Clip(mediaID: video.id, sourceOut: 5)]
            $0.overlays = [art]
            $0.audio = [audio]
            $0.textClips = [text]
        }
        for selection in [TimelineClipSelection.overlay(art.id), .audio(audio.id), .text(text.id)] {
            XCTAssertTrue(editor.moveTimelineClip(selection, to: 100))
            XCTAssertEqual(editor.timelineClipRange(selection), 0...5)
        }
        editor.edit("No video") { $0.clips = [] }
        XCTAssertTrue(editor.moveTimelineClip(.text(text.id), to: 100))
        XCTAssertEqual(editor.timelineClipRange(.text(text.id)), 100...105)
        XCTAssertTrue(editor.resizeTimelineClip(.text(text.id), leading: false, to: 200))
        XCTAssertEqual(editor.timelineClipRange(.text(text.id)), 100...200)
        XCTAssertNil(editor.error)
    }

    @MainActor
    func testGIFInsertionSelectionAnimationUndoAndInvalidImport() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("art.gif")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, 1, nil))
        let context = try XCTUnwrap(CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 64,
                                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let editor = EditorStore(recoveryDirectory: directory)
        await editor.importArtURL(url)
        XCTAssertNil(editor.error)
        XCTAssertEqual(editor.project.media.count, 1)
        let gif = try XCTUnwrap(editor.selectedOverlay)
        XCTAssertNotNil(gif.gifAnimation)
        XCTAssertEqual(gif.start, 0)
        XCTAssertEqual(editor.project.duration, 5)
        XCTAssertNil(editor.selectedClipID)
        XCTAssertEqual(editor.timelineNavigationRows.first?.first?.selection, .overlay(gif.id))
        editor.updateGIF(\.entrance, .pop, label: "GIF entrance")
        editor.updateGIF(\.emphasis, .spin, label: "GIF emphasis")
        editor.updateGIF(\.exit, .flyRight, label: "GIF exit")
        XCTAssertEqual(editor.selectedOverlay?.gifAnimation?.emphasis, .spin)
        editor.undo()
        XCTAssertEqual(editor.selectedOverlay?.gifAnimation?.exit, .fade)
        editor.redo()
        XCTAssertEqual(editor.selectedOverlay?.gifAnimation?.exit, .flyRight)
        editor.duplicate()
        XCTAssertEqual(editor.project.overlays.count, 2)
        XCTAssertEqual(editor.selectedOverlay?.gifAnimation, editor.project.overlays[0].gifAnimation)
        editor.deleteSelection()
        XCTAssertEqual(editor.project.overlays.count, 1)
        editor.selectOverlay(gif.id)
        editor.seek(2)
        await editor.importArtURL(url)
        XCTAssertEqual(editor.project.media.count, 1, "Reusing a GIF should not duplicate its source")
        XCTAssertEqual(editor.selectedOverlay?.start, 2)
        let snapshot = editor.project
        let invalid = directory.appendingPathComponent("invalid.gif")
        try Data("invalid".utf8).write(to: invalid)
        await editor.importArtURL(invalid)
        XCTAssertNotNil(editor.error)
        XCTAssertEqual(editor.project, snapshot, "Failed imports must preserve the timeline")
        editor.reset(Project(), url: nil)
    }

    @MainActor
    func testArtDropsFromFinderAndMediaAcceptPicturesAndGIFs() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let context = try XCTUnwrap(CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 64,
                                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        let png = directory.appendingPathComponent("picture.png"), gif = directory.appendingPathComponent("animation.gif")
        for (url, type) in [(png, UTType.png), (gif, UTType.gif)] {
            let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
            XCTAssertTrue(CGImageDestinationFinalize(destination))
        }
        let editor = EditorStore(recoveryDirectory: directory)
        let picture = try StillImage.importMedia(from: png), animation = try GIFAnimation.importMedia(from: gif)
        editor.edit("Import fixtures") { $0.media = [picture, animation] }
        let timeline = TimelineView(editor: editor)
        func waitForDrop(_ count: Int) async throws {
            for _ in 0..<100 {
                if editor.project.overlays.count == count && !editor.isBuilding { return }
                if let error = editor.error { throw ProjectError.invalid(error) }
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTFail("Art drop did not finish")
        }
        editor.preview(picture)
        XCTAssertNotNil(editor.sourceName)
        XCTAssertTrue(timeline.acceptArtDrop([.token("media:\(picture.id)")], at: 1.25))
        try await waitForDrop(1)
        XCTAssertNil(editor.error)
        XCTAssertNil(editor.sourceName, "Dragging Media art should return to the timeline")
        XCTAssertEqual(editor.selectedOverlay?.start, 1.25)
        XCTAssertEqual(editor.selectedOverlay?.clip.mediaID, picture.id)
        XCTAssertNotNil(editor.selectedOverlay?.gifAnimation, "Pictures should have the same art animations")
        editor.preview(animation)
        XCTAssertTrue(timeline.acceptArtDrop([.token("media:\(animation.id)")], at: 2.5))
        try await waitForDrop(2)
        XCTAssertEqual(editor.selectedOverlay?.clip.mediaID, animation.id)
        XCTAssertEqual(editor.selectedOverlay?.start, 2.5)
        XCTAssertTrue(timeline.acceptArtDrop([.file(png)], at: 3.75))
        try await waitForDrop(3)
        XCTAssertEqual(editor.project.media.count, 2, "Finder drops should reuse existing media")
        XCTAssertEqual(editor.selectedOverlay?.start, 3.75)
        XCTAssertTrue(timeline.acceptArtDrop([.file(gif)], at: 4.5))
        try await waitForDrop(4)
        XCTAssertEqual(editor.selectedOverlay?.start, 4.5)
        XCTAssertEqual(editor.project.clips.count, 0, "Art drops must not insert into the primary video track")
        editor.undo()
        XCTAssertEqual(editor.project.overlays.count, 3)
        editor.redo()
        XCTAssertEqual(editor.project.overlays.count, 4)
        let before = editor.project
        XCTAssertFalse(timeline.acceptArtDrop([.file(directory.appendingPathComponent("movie.mov"))], at: 0))
        XCTAssertNotNil(editor.error)
        XCTAssertEqual(editor.project, before)
        editor.error = nil
        XCTAssertFalse(timeline.acceptArtDrop([.token("clip:\(UUID())")], at: 0))
        XCTAssertNotNil(editor.error)
        XCTAssertEqual(editor.project, before)
        editor.reset(Project(), url: nil)
    }

    @MainActor
    func testAllTimelineSelectionsUseTheSameBoldYellowOutline() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let editor = EditorStore(recoveryDirectory: directory)
        let media = MediaItem(name: "Media", path: "/fixture.mov", duration: 5, kind: .video)
        let video = Clip(mediaID: media.id, sourceOut: 5)
        let art = OverlayClip(mediaID: media.id, sourceOut: 5)
        let text = TextClip(start: 0, duration: 5)
        let audio = AudioClip(mediaID: media.id, sourceOut: 5)
        editor.edit("Outline fixture") {
            $0.media = [media]; $0.clips = [video]; $0.overlays = [art]; $0.textClips = [text]; $0.audio = [audio]
        }
        let selections: [TimelineClipSelection] = [.video(video.id), .overlay(art.id), .text(text.id), .audio(audio.id)]
        func outline(_ selection: TimelineClipSelection) throws -> NSBitmapImageRep {
            let renderer = ImageRenderer(content: Color.black.frame(width: 300, height: 72)
                .timelineClipSelection(editor: editor, selection: selection, tint: .blue))
            return NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
        }
        var counts: [Int] = []
        for selection in selections {
            editor.setTimelineSelection(selection)
            let bitmap = try outline(selection)
            func yellow(_ x: Int, _ y: Int) -> Bool {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return false }
                return color.redComponent > 0.8 && color.greenComponent > 0.8 && color.blueComponent < 0.3
            }
            let count = (0..<bitmap.pixelsHigh).reduce(0) { total, y in
                total + (0..<bitmap.pixelsWide).filter { yellow($0, y) }.count
            }
            XCTAssertGreaterThan(count, 1000, "The outline must be bold, not the old one-pixel border")
            XCTAssertTrue(yellow(150, 0))
            XCTAssertTrue(yellow(150, 1))
            XCTAssertFalse(yellow(150, 2), "All selection borders should be two pixels at 1x")
            counts.append(count)
            let other = try XCTUnwrap(selections.first { $0 != selection })
            let inactive = try outline(other)
            let color = try XCTUnwrap(inactive.colorAt(x: 150, y: 0)?.usingColorSpace(.deviceRGB))
            XCTAssertGreaterThan(color.blueComponent, 0.8, "Only the selected clip should get the yellow outline")
        }
        XCTAssertEqual(Set(counts).count, 1, "Canvas, Art, Text and Audio must render the same outline")
        editor.reset(Project(), url: nil)
    }

    @MainActor
    func testDropHighlightCoversOnlyTargetRowAndClears() throws {
        _ = NSApplication.shared
        var normal: [NSColor] = []
        for target in [nil, 0, 1, 2, nil] as [Int?] {
            let renderer = ImageRenderer(content: VStack(spacing: 0) {
                ForEach(Array(["Art", "Text", "Audio"].enumerated()), id: \.offset) { index, title in
                    TimelineTrackHint(title: title, width: 300, action: {})
                        .timelineDropHighlight(target == index)
                }
            }.background(Color.black).preferredColorScheme(.dark))
            let image = try XCTUnwrap(renderer.cgImage)
            let bitmap = NSBitmapImageRep(cgImage: image)
            let scale = Double(image.width) / 300
            let colors = try (0..<3).map { index in
                try XCTUnwrap(bitmap.colorAt(x: Int(280 * scale), y: Int(Double(index * 32 + 16) * scale))?.usingColorSpace(.deviceRGB))
            }
            if normal.isEmpty { normal = colors }
            for index in colors.indices {
                if target == index {
                    XCTAssertGreaterThan(colors[index].greenComponent, normal[index].greenComponent + 0.04,
                                         "The target highlight must cover the lane's blank drop area")
                    XCTAssertGreaterThan(colors[index].blueComponent, normal[index].blueComponent + 0.03)
                } else {
                    XCTAssertEqual(colors[index].redComponent, normal[index].redComponent, accuracy: 0.01)
                    XCTAssertEqual(colors[index].greenComponent, normal[index].greenComponent, accuracy: 0.01)
                    XCTAssertEqual(colors[index].blueComponent, normal[index].blueComponent, accuracy: 0.01,
                                   "Unhovered rows and completed drags should keep the normal background")
                }
            }
        }
    }

    @MainActor
    func testEmptyTimelineTracksHaveDistinctSubtleBackgrounds() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let editor = EditorStore(recoveryDirectory: directory)
        let host = NSHostingView(rootView: TimelineView(editor: editor)
            .frame(width: 800, height: 350)
            .background(Color(nsColor: .windowBackgroundColor))
            .tint(studioAccent).preferredColorScheme(.dark))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 350), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let scale = Double(bitmap.pixelsWide) / 800
        let backgroundPixels = (0..<bitmap.pixelsHigh).filter { y in
            guard let color = bitmap.colorAt(x: Int(500 * scale), y: y)?.usingColorSpace(.deviceRGB) else { return false }
            return color.redComponent - color.greenComponent > 0.02 && color.blueComponent - color.greenComponent > 0.03
        }
        XCTAssertEqual(Double(backgroundPixels.count) / scale, 32, accuracy: 1,
                       "The empty Canvas lane keeps its original 32-point background")
        let first = try XCTUnwrap(backgroundPixels.first)
        let colors = try (0..<4).map { index in
            try XCTUnwrap(bitmap.colorAt(x: Int(500 * scale), y: first + Int(Double(index * 32 + 16) * scale))?.usingColorSpace(.deviceRGB))
        }
        XCTAssertGreaterThan(colors[1].blueComponent, colors[1].redComponent, "Art uses a muted blue-green tint")
        XCTAssertGreaterThan(colors[2].blueComponent, colors[2].greenComponent, "Text uses a muted lavender tint")
        XCTAssertGreaterThan(colors[3].greenComponent, colors[3].redComponent, "Audio uses a muted green tint")
        XCTAssertGreaterThan(abs(colors[1].redComponent - colors[2].redComponent), 0.005)
        XCTAssertGreaterThan(abs(colors[2].greenComponent - colors[3].greenComponent), 0.005)
        XCTAssertGreaterThan(colors[0].redComponent + colors[0].greenComponent + colors[0].blueComponent, 0.3,
                             "The empty Canvas lane should not have the old black background")
    }

    @MainActor
    func testInspectorUsesSelectedTrackTintButLeavesCanvasNeutral() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let editor = EditorStore(recoveryDirectory: directory)
        defer { editor.reset(Project(), url: nil) }
        let imageURL = directory.appendingPathComponent("art.png")
        try CIContext().writePNGRepresentation(of: CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 16, height: 16)),
                                               to: imageURL, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        let image = try StillImage.importMedia(from: imageURL)
        let audioURL = directory.appendingPathComponent("audio.caf")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 220_500))
        buffer.frameLength = buffer.frameCapacity
        do {
            let file = try AVAudioFile(forWriting: audioURL, settings: format.settings)
            try file.write(from: buffer)
        }
        let sound = MediaItem(name: "Audio", path: audioURL.path, duration: 5, kind: .audio)
        let canvas = Clip(mediaID: image.id, sourceOut: 5)
        var art = OverlayClip(mediaID: image.id, sourceOut: 3)
        art.gifAnimation = .noEffects
        let text = TextClip(start: 0, duration: 3)
        let audio = AudioClip(mediaID: sound.id, sourceOut: 3)
        var project = Project()
        project.media = [image, sound]
        project.clips = [canvas]
        project.overlays = [art]
        project.textClips = [text]
        project.audio = [audio]
        editor.reset(project, url: nil)

        let host = NSHostingView(rootView: InspectorView(editor: editor).frame(width: 310, height: 400)
            .background(Color(nsColor: .windowBackgroundColor)).preferredColorScheme(.dark))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 310, height: 400),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        defer { window.close() }
        func color() throws -> NSColor {
            host.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            return try XCTUnwrap(bitmap.colorAt(x: 3, y: 20)?.usingColorSpace(.deviceRGB))
        }
        for _ in 0..<100 where editor.isBuilding { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertNil(editor.error)
        try await Task.sleep(for: .milliseconds(100))
        let neutral = try color()
        editor.setTimelineSelection(.overlay(art.id))
        try await Task.sleep(for: .milliseconds(100))
        let artColor = try color()
        editor.setTimelineSelection(.text(text.id))
        try await Task.sleep(for: .milliseconds(100))
        let textColor = try color()
        editor.setTimelineSelection(.audio(audio.id))
        try await Task.sleep(for: .milliseconds(100))
        let audioColor = try color()
        editor.setTimelineSelection(.video(canvas.id))
        try await Task.sleep(for: .milliseconds(100))
        let canvasColor = try color()
        XCTAssertGreaterThan(artColor.blueComponent - neutral.blueComponent, artColor.redComponent - neutral.redComponent)
        XCTAssertGreaterThan(textColor.blueComponent - neutral.blueComponent, textColor.greenComponent - neutral.greenComponent)
        XCTAssertGreaterThan(audioColor.greenComponent - neutral.greenComponent, audioColor.redComponent - neutral.redComponent)
        XCTAssertEqual(canvasColor.redComponent, neutral.redComponent, accuracy: 0.01)
        XCTAssertEqual(canvasColor.greenComponent, neutral.greenComponent, accuracy: 0.01)
        XCTAssertEqual(canvasColor.blueComponent, neutral.blueComponent, accuracy: 0.01)
    }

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

            editor.seekTimeline(10)
            selectSource()
            editor.add(media)
            XCTAssertNil(editor.selectedMediaID)
            XCTAssertNil(editor.sourceName)
            XCTAssertEqual(editor.selectedClipID, editor.project.clips.last?.id)
            XCTAssertEqual(editor.playhead, 10, accuracy: 0.01)
        }
    }

    func testPlayheadInsertionChoicesAndCancellation() async {
        await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let editor = EditorStore(recoveryDirectory: directory)
            let existing = MediaItem(name: "Existing", path: "/existing.mov", duration: 4, kind: .video)
            let added = MediaItem(name: "Added", path: "/added.mov", duration: 1, kind: .video)
            let first = Clip(mediaID: existing.id, sourceOut: 4)
            let last = Clip(mediaID: existing.id, sourceOut: 4)
            var project = Project()
            project.media = [existing, added]
            project.clips = [first, last]

            for (choice, expectedIndex, expectedCount, expectedStart) in [
                (VideoInsertionPlacement.before, 0, 3, 0.0),
                (.split, 1, 4, 2.0),
                (.after, 1, 3, 4.0)
            ] {
                editor.reset(project, url: nil)
                editor.seek(2)
                editor.chooseVideoInsertionPlacement = { _ in choice }
                XCTAssertTrue(editor.add(added))
                let result = editor.project
                XCTAssertEqual(result.clips.count, expectedCount)
                XCTAssertEqual(result.clips[expectedIndex].mediaID, added.id)
                XCTAssertEqual(editor.selectedClipID, result.clips[expectedIndex].id)
                XCTAssertEqual(editor.playhead, expectedStart, accuracy: 0.001)
                editor.undo()
                XCTAssertEqual(editor.project, project)
                editor.redo()
                XCTAssertEqual(editor.project, result)
            }

            editor.reset(project, url: nil)
            editor.seek(4)
            editor.chooseVideoInsertionPlacement = { _ in XCTFail("A cut must not prompt"); return nil }
            XCTAssertTrue(editor.add(added))
            XCTAssertEqual(editor.project.clips.map(\.mediaID), [existing.id, added.id, existing.id])

            editor.reset(project, url: nil)
            editor.seek(2)
            editor.preview(added)
            editor.chooseVideoInsertionPlacement = { _ in nil }
            XCTAssertFalse(editor.add(added))
            XCTAssertEqual(editor.project, project)
            XCTAssertEqual(editor.selectedMediaID, added.id)
            XCTAssertFalse(editor.canUndo)
            editor.chooseVideoInsertionPlacement = { _ in .after }
            XCTAssertTrue(editor.add(added))
            XCTAssertEqual(editor.playhead, 4, accuracy: 0.001, "Source preview uses the last timeline position")
            XCTAssertNil(editor.selectedMediaID)

            editor.reset(project, url: nil)
            editor.chooseVideoInsertionPlacement = { _ in .before }
            XCTAssertTrue(editor.insertVideoRange(added, sourceIn: 0.25, sourceOut: 0.75, at: 2))
            XCTAssertEqual(editor.project.clips.first?.sourceIn, 0.25)
            XCTAssertEqual(editor.project.clips.first?.sourceOut, 0.75)
            editor.undo()
            XCTAssertEqual(editor.project, project)

            var withTransition = project
            withTransition.transitions = [ClipTransition(from: first.id, to: last.id, durationFrames: 15)]
            editor.reset(withTransition, url: nil)
            editor.seek(3.75)
            editor.chooseVideoInsertionPlacement = { _ in XCTFail("An overlap must not prompt"); return nil }
            XCTAssertFalse(editor.add(added))
            XCTAssertNotNil(editor.error)
            XCTAssertEqual(editor.project, withTransition)
        }
    }

    func testMediaPanelDropsUsePlacementChoicesAtDropLocation() async {
        await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let editor = EditorStore(recoveryDirectory: directory)
            let existing = MediaItem(name: "Existing", path: "/existing.mov", duration: 4, kind: .video)
            let video = MediaItem(name: "Video", path: "/added.mov", duration: 1, kind: .video)
            let picture = MediaItem(name: "Picture", path: "/added.png", duration: 5, kind: .image)
            var original = Project()
            original.media = [existing, video, picture]
            original.clips = [Clip(mediaID: existing.id, sourceOut: 4), Clip(mediaID: existing.id, sourceOut: 4)]
            let timeline = TimelineView(editor: editor)

            for media in [video, picture] {
                let token = TimelineDropItem.token("media:\(media.id.uuidString)")
                for (choice, count, start) in [
                    (VideoInsertionPlacement.before, 3, 0.0),
                    (.split, 4, 2.0),
                    (.after, 3, 4.0)
                ] {
                    editor.reset(original, url: nil)
                    editor.seek(7)
                    editor.preview(media)
                    var prompts = 0
                    editor.chooseVideoInsertionPlacement = { _ in prompts += 1; return choice }
                    XCTAssertTrue(timeline.acceptLaneDrop([token], at: 2, audio: false))
                    XCTAssertEqual(prompts, 1)
                    let result = editor.project
                    XCTAssertEqual(result.clips.count, count)
                    XCTAssertEqual(result.media, original.media, "Library drops do not reimport media")
                    XCTAssertEqual(editor.selectedClip?.mediaID, media.id)
                    XCTAssertEqual(editor.playhead, start, accuracy: 0.001)
                    XCTAssertNil(editor.selectedMediaID)
                    editor.undo()
                    XCTAssertEqual(editor.project, original)
                    editor.redo()
                    XCTAssertEqual(editor.project, result)
                }

                editor.reset(original, url: nil)
                editor.preview(media)
                editor.chooseVideoInsertionPlacement = { _ in nil }
                XCTAssertFalse(timeline.acceptLaneDrop([token], at: 2, audio: false))
                XCTAssertEqual(editor.project, original)
                XCTAssertEqual(editor.selectedMediaID, media.id)
                XCTAssertEqual(editor.playhead, 0)
                XCTAssertFalse(editor.canUndo)

                editor.reset(original, url: nil)
                editor.seek(7)
                editor.chooseVideoInsertionPlacement = { _ in XCTFail("A drop at a cut must not prompt"); return nil }
                XCTAssertTrue(timeline.acceptLaneDrop([token], at: 4, audio: false))
                XCTAssertEqual(editor.project.clips[1].mediaID, media.id)
                XCTAssertEqual(editor.playhead, 4, accuracy: 0.001)
            }

            editor.reset(original, url: nil)
            editor.seek(7)
            editor.chooseVideoInsertionPlacement = { _ in nil }
            let selectedID = editor.selectedClipID
            XCTAssertFalse(timeline.acceptLaneDrop([.token("media:\(video.id.uuidString)")], at: 2, audio: false))
            XCTAssertEqual(editor.selectedClipID, selectedID)
            XCTAssertEqual(editor.playhead, 7)

            var withTransition = original
            withTransition.transitions = [ClipTransition(from: original.clips[0].id, to: original.clips[1].id, durationFrames: 15)]
            editor.reset(withTransition, url: nil)
            editor.chooseVideoInsertionPlacement = { _ in XCTFail("An overlap must not prompt"); return nil }
            XCTAssertFalse(timeline.acceptLaneDrop([.token("media:\(video.id.uuidString)")], at: 3.75, audio: false))
            XCTAssertEqual(editor.project, withTransition)
            XCTAssertNotNil(editor.error)

            editor.reset(original, url: nil)
            XCTAssertTrue(timeline.acceptLaneDrop([.token("clip:\(original.clips[0].id.uuidString)")], at: 9, audio: false))
            XCTAssertEqual(editor.project.clips.map(\.id), original.clips.reversed().map(\.id), "Timeline drags still reorder, not insert")
        }
    }

    func testDirectImportAndFinderDropsUsePlacementChoicesAtomically() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("new.mov")
        try await DemoMedia.create(at: url, seconds: 1, width: 64, height: 64)
        let editor = await MainActor.run {
            let editor = EditorStore(recoveryDirectory: directory)
            let media = MediaItem(name: "Existing", path: url.path + ".other", duration: 4, kind: .video)
            var project = Project()
            project.media = [media]
            project.clips = [Clip(mediaID: media.id, sourceOut: 4)]
            editor.reset(project, url: nil)
            editor.seek(2)
            editor.chooseVideoInsertionPlacement = { _ in nil }
            return editor
        }
        let original = await MainActor.run { editor.project }
        await editor.importAndInsertURL(url)
        await MainActor.run {
            XCTAssertEqual(editor.project, original)
            XCTAssertFalse(editor.canUndo)
            XCTAssertNil(editor.busy)
            editor.chooseVideoInsertionPlacement = { _ in .after }
        }
        await editor.importAndInsertURL(url)
        await MainActor.run {
            XCTAssertEqual(editor.project.clips.count, 2)
            XCTAssertEqual(editor.project.start(of: editor.selectedClipID!), 4, accuracy: 0.001)
            XCTAssertEqual(editor.project.media.count, 2)
            editor.undo()
            XCTAssertEqual(editor.project, original)
            var prompts = 0
            editor.chooseVideoInsertionPlacement = { _ in
                prompts += 1
                XCTAssertEqual(prompts, 1, "Cancellation must stop the remaining Finder files")
                return nil
            }
        }
        await editor.importAndInsertURLs([url, url], at: 2)
        await MainActor.run {
            XCTAssertEqual(editor.project, original)
            XCTAssertFalse(editor.canUndo)
            XCTAssertNil(editor.busy)
        }

        for (choice, count, start) in [
            (VideoInsertionPlacement.before, 2, 0.0),
            (.split, 3, 2.0),
            (.after, 2, 4.0)
        ] {
            await MainActor.run {
                editor.reset(original, url: nil)
                editor.seek(1)
                editor.chooseVideoInsertionPlacement = { _ in choice }
            }
            let inserted = await editor.importAndInsertURL(url, at: 2)
            XCTAssertTrue(inserted)
            await MainActor.run {
                let result = editor.project
                XCTAssertEqual(result.clips.count, count)
                XCTAssertEqual(result.media.count, 2)
                XCTAssertEqual(editor.playhead, start, accuracy: 0.001)
                XCTAssertEqual(editor.selectedClip?.mediaID, result.media.last?.id)
                editor.undo()
                XCTAssertEqual(editor.project, original)
                editor.redo()
                XCTAssertEqual(editor.project, result)
            }
        }

        await MainActor.run {
            editor.reset(original, url: nil)
            var prompts = 0
            editor.chooseVideoInsertionPlacement = { _ in
                prompts += 1
                XCTAssertEqual(prompts, 1, "Subsequent files insert at the new cut")
                return .split
            }
        }
        await editor.importAndInsertURLs([url, url], at: 2)
        await MainActor.run {
            XCTAssertEqual(editor.project.clips.count, 4)
            XCTAssertEqual(editor.project.media.count, 2)
            XCTAssertEqual(editor.playhead, 3, accuracy: 0.001)
            editor.undo()
            editor.undo()
            XCTAssertEqual(editor.project, original)
            editor.chooseVideoInsertionPlacement = { _ in XCTFail("A Finder drop at a cut must not prompt"); return nil }
        }
        let atCut = await editor.importAndInsertURL(url, at: 0)
        XCTAssertTrue(atCut)
        await MainActor.run {
            XCTAssertEqual(editor.project.clips.count, 2)
            XCTAssertEqual(editor.playhead, 0)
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
