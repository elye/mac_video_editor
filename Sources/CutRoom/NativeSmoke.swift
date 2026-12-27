import AppKit
import AVFoundation
import CoreImage
import CoreTransferable
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import CutRoomCore

@MainActor
enum NativeSmoke {
    static var started = false
    static var volumeViews: [UUID: NSView] = [:]
    static var inspectorEnvelopeViews: [UUID: NSView] = [:]
    static weak var cameraFrameView: NSView?
    static weak var framingRailView: NSView?
    static weak var framingPlayButton: NSView?
    static var framingPlaybackTime = 0.0
    static var framingPlaybackPlaying = false
    static var framingSourceImage: CGImage?
    static var textStrips: [UUID: NSView] = [:]
    static weak var textMenuView: NSView?
    static var textFrameRails: [UUID: NSView] = [:]
    static weak var elementInspectorTabs: NSView?
    static weak var artContentFramingButton: NSView?
    static weak var textContentFramingButton: NSView?
    static var framingSliderViews: [String: NSView] = [:]
    static var framingPreviewImage: CGImage?
    static var framingPreviewPose: FramingTransform?
    static var directory: URL {
        if let path = ProcessInfo.processInfo.environment["CUTROOM_SMOKE_DIRECTORY"] {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".build/NativeSmoke")
    }

    private static func mediaRemovalChecks(_ editor: EditorStore, media: MediaItem) async throws {
        let original = editor.project
        editor.removeMedia(media.id)
        try require(editor.project == original && editor.error != nil, "Timeline usage blocks media removal")
        editor.error = nil
        editor.deleteSelection()
        let package = directory.appendingPathComponent("Removal-\(UUID().uuidString).cutroom")
        try require(await editor.save(to: package), "Save media-removal fixture")
        let packageMedia = try ProjectStorage.load(from: package).media[0].path
        editor.removeMedia(media.id)
        try require(editor.project.media.isEmpty, "Remove unused media")
        editor.undo()
        try require(editor.project.media.count == 1, "Undo restores media")
        editor.redo()
        try require(editor.project.media.isEmpty, "Redo removes media")
        try require(await editor.save(to: package), "Save after removing media")
        try require(try ProjectStorage.load(from: package).media.isEmpty, "Reopened project has no removed media")
        try require(!FileManager.default.fileExists(atPath: packageMedia), "Saved package no longer contains removed media")
        try require(FileManager.default.fileExists(atPath: media.path), "Original source remains untouched")
        try require(!editor.canUndo && !editor.canRedo, "Saving removed package media clears invalid history")
        print("MEDIA REMOVAL PASS: blocked timeline use, undo/redo, saved package, original preserved")
    }

    private static func insertionChecks(_ editor: EditorStore, media: MediaItem) async throws {
        let previousChoice = editor.chooseVideoInsertionPlacement
        editor.chooseVideoInsertionPlacement = { _ in .split }
        defer { editor.chooseVideoInsertionPlacement = previousChoice }
        let original = editor.project
        var fixture = original
        fixture.clips[0].sourceIn = 1
        fixture.clips[0].sourceOut = 5
        fixture.clips[0].speed = 2
        fixture.clips[0].volumePoints = [VolumePoint(time: 1, gain: 0.2), VolumePoint(time: 5, gain: 1)]
        let tail = Clip(mediaID: media.id, sourceOut: 2)
        fixture.clips.append(tail)
        fixture.transitions = [ClipTransition(from: fixture.clips[0].id, to: tail.id, durationFrames: 15)]
        fixture.lyrics = [LyricTrack(clipID: fixture.clips[0].id, cues: [LyricCue(start: 2, end: 4, text: "INSERTION CHECK")])]
        editor.edit("Insertion fixture") { $0 = fixture }
        try await ready(editor)
        editor.seek(0.75)
        try require(editor.insertVideoRange(media, sourceIn: 4, sourceOut: 4.5, at: editor.playhead), "Insert a selected source range")
        let inserted = editor.project
        try require(inserted.clips.count == 4 && inserted.duration == 4, "Range insertion splits and extends the timeline")
        try require(editor.selectedClipID == inserted.clips[1].id, "Inserted range is selected")
        editor.undo()
        try require(editor.project == fixture, "One undo restores split, transition and lyric state together")
        editor.redo()
        try require(editor.project == inserted, "Redo restores the exact inserted clip identities")
        try require(editor.insertVideoRange(media, sourceIn: 0, sourceOut: 0.5, at: inserted.duration), "A second insertion succeeds")
        editor.undo()
        try require(editor.project == inserted, "Consecutive insertions have separate undo entries")
        try require(!editor.insertVideoRange(media, sourceIn: 0, sourceOut: 1, at: 2.25), "Inserting in an overlap fails")
        try require(editor.error != nil && editor.project == inserted, "Failed insertion reports an error without mutation")
        editor.error = nil
        editor.undo()
        try require(editor.project == fixture, "Failed insertion does not add undo history")
        editor.redo()
        try require(editor.project == inserted, "Redo after rejected insertion preserves the successful edit")
        try await ready(editor)
        editor.edit("Restore smoke fixture") { $0 = original }
        editor.selectClip(original.clips[0].id)
        try await ready(editor)
        print("RANGE INSERTION PASS: source trim/speed, atomic undo/redo, separate history entries, overlap rejection, preview rebuild")
    }

    private static func directImportChecks(_ editor: EditorStore, video: MediaItem) async throws {
        let previousChoice = editor.chooseVideoInsertionPlacement
        editor.chooseVideoInsertionPlacement = { _ in .split }
        defer { editor.chooseVideoInsertionPlacement = previousChoice }
        let original = editor.project
        let provider = NSItemProvider(object: "media:\(video.id.uuidString)" as NSString)
        let token = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<TimelineDropItem, Error>) in
            _ = provider.loadTransferable(type: TimelineDropItem.self) { continuation.resume(with: $0) }
        }
        let timeline = TimelineView(editor: editor)
        try require(timeline.acceptLaneDrop([token], at: 0, audio: false), "Media panel token is accepted by the file-enabled video lane")
        try require(editor.project.media == original.media && editor.project.clips.count == original.clips.count + 1 &&
                    editor.selectedClip?.mediaID == video.id, "Media panel video adds without reimporting its source")
        editor.undo()
        try require(editor.project == original, "Media panel insertion still undoes normally")
        let first = original.clips[0].id
        try require(timeline.acceptLaneDrop([.token("clip:\(first.uuidString)")], at: original.duration + 1, audio: false),
                    "Timeline reorder token remains accepted")
        try require(editor.project.clips.last?.id == first, "Timeline drag can still move a clip to the end")
        if editor.project != original { editor.undo() }
        let directVideoURL = directory.appendingPathComponent("Direct-video-\(UUID().uuidString).mov")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: video.path), to: directVideoURL)
        editor.seek(1)
        await editor.importAndInsertURLs([directVideoURL], at: 1)
        guard let importedVideo = editor.project.media.first(where: { $0.path == directVideoURL.path }),
              let insertedVideo = editor.selectedClip else {
            throw ProjectError.invalid("Direct video insertion did not import and select its clip")
        }
        let videoResult = editor.project
        try require(insertedVideo.mediaID == importedVideo.id && videoResult.clips.count == original.clips.count + 2 &&
                    abs(videoResult.start(of: insertedVideo.id) - 1) < 0.01,
                    "Direct video import adds it to the project and inserts it at the playhead")
        editor.undo()
        try require(editor.project == original, "Undo removes the direct video and its new project media together")
        editor.redo()
        try require(editor.project == videoResult, "Redo restores direct video insertion")
        editor.seek(editor.project.duration)
        await editor.importAndInsertURL(directVideoURL)
        try require(editor.project.media.count == videoResult.media.count && editor.project.clips.count == videoResult.clips.count + 1,
                    "Inserting existing project media does not create a duplicate library item")
        editor.undo()
        try require(editor.project == videoResult, "Undo removes a second insertion without removing existing media")
        editor.undo()
        try require(editor.project == original, "Direct video insertion history restores the original project")

        try await ready(editor)
        print("DIRECT VIDEO INSERTION PASS: auto-import, playhead placement, existing-media deduplication, atomic undo/redo")
    }

    private static func videoAsAudioChecks(_ editor: EditorStore, video: MediaItem, music: MediaItem) async throws {
        let original = editor.project
        let timeline = TimelineView(editor: editor)
        try require(timeline.acceptLaneDrop([.token("media:\(music.id.uuidString)")], at: 0.5, audio: true),
                    "Media panel music is accepted by the file-enabled audio lane")
        for _ in 0..<100 where editor.project.audio.count == original.audio.count {
            try await Task.sleep(for: .milliseconds(20))
        }
        try require(editor.project.media == original.media && editor.selectedAudio?.mediaID == music.id &&
                    editor.selectedAudio?.start == 0.5, "Media panel music keeps audio routing and drop position")
        editor.undo()
        try require(editor.project == original, "Media panel music insertion still undoes normally")
        let directMusicURL = directory.appendingPathComponent("Direct-music-\(UUID().uuidString).\(URL(fileURLWithPath: music.path).pathExtension)")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: music.path), to: directMusicURL)
        editor.seek(1.5)
        await editor.importAndInsertURL(directMusicURL, at: 0.5)
        guard let importedMusic = editor.project.media.first(where: { $0.path == directMusicURL.path }),
              let directAudio = editor.selectedAudio else {
            throw ProjectError.invalid("Direct music insertion did not import and select its audio")
        }
        try require(directAudio.mediaID == importedMusic.id && directAudio.start == 0.5,
                    "Direct music import adds it to the project and places it at the playhead")
        editor.undo()
        try require(editor.project == original, "Undo removes direct music and its new project media together")
        let combined = AVMutableComposition()
        let videoAsset = AVURLAsset(url: URL(fileURLWithPath: video.path))
        let audioAsset = AVURLAsset(url: URL(fileURLWithPath: music.path))
        let videoTrack = try await videoAsset.loadTracks(withMediaType: .video)[0]
        let audioTrack = try await audioAsset.loadTracks(withMediaType: .audio)[0]
        let duration = min(video.duration, music.duration)
        let range = CMTimeRange(start: .zero, duration: CMTime(seconds: duration, preferredTimescale: 600))
        try combined.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!.insertTimeRange(range, of: videoTrack, at: .zero)
        try combined.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!.insertTimeRange(range, of: audioTrack, at: .zero)
        let source = directory.appendingPathComponent("Video-with-audio-\(UUID().uuidString).mov")
        let exporter = AVAssetExportSession(asset: combined, presetName: AVAssetExportPresetPassthrough)!
        exporter.outputURL = source
        exporter.outputFileType = .mov
        await exporter.export()
        try require(exporter.status == .completed, exporter.error?.localizedDescription ?? "Audio/video fixture export failed")
        await editor.importURLs([source])
        let media = editor.project.media.last!
        let baseline = editor.project
        try require(await editor.addAsAudio(media, at: 1.25)?.value == true, "Video can be added as independent audio")
        let inserted = editor.project
        let id = inserted.audio.last!.id
        try require(inserted.clips == baseline.clips && inserted.overlays == baseline.overlays, "Audio insertion leaves all video and overlays untouched")
        try require(inserted.duration == baseline.duration && inserted.audio.last?.start == 1.25, "Drop placement preserves main duration")
        try require(editor.selectedAudioID == id && editor.selectedClipID == nil && editor.selectedOverlayID == nil, "New audio is selected")
        editor.undo()
        try require(editor.project == baseline, "One undo removes audio insertion atomically")
        editor.redo()
        try require(editor.project == inserted, "Redo restores exact audio identity and position")
        try require(await editor.addAsAudio(music, at: 0.5)?.value == true, "Ordinary audio uses the same drop placement")
        try require(editor.selectedAudio?.start == 0.5, "Audio drop uses horizontal time")
        editor.undo()
        try require(editor.project == inserted, "Consecutive audio additions have separate undo entries")
        try require(await editor.addAsAudio(video, at: 1)?.value == false, "Silent video is rejected")
        try require(editor.error?.contains("No audio track") == true && editor.project == inserted, "Silent rejection reports error without video fallback")
        editor.error = nil
        editor.undo()
        try require(editor.project == baseline, "Rejected insertion does not alter undo history")
        editor.redo()
        try require(editor.project == inserted, "Redo survives rejected insertion")
        editor.selectAudio(id)
        try await ready(editor)
        let item = editor.player.currentItem
        editor.setSelectedVolume(0)
        try require(editor.selectedAudio?.volume == 0 && editor.player.currentItem === item, "Independent audio mute uses live preview mix")
        editor.setSelectedVolume(0.4)
        try require(editor.selectedAudio?.volume == 0.4 && editor.project.clips == baseline.clips, "Audio volume does not modify original video")
        let savedAudio = editor.project.audio
        let package = directory.appendingPathComponent("Audio from video.cutroom")
        try require(await editor.save(to: package), "Audio-from-video portable save")
        try await editor.loadProject(from: package)
        try require(editor.project.audio == savedAudio && editor.project.clips == baseline.clips, "Audio-from-video reopens without video append")
        let reopenedMedia = editor.media(media.id)!
        let reopened = editor.project
        editor.busy = "Smoke lock"
        try require(editor.addAsAudio(reopenedMedia) == nil, "Locked editor rejects audio insertion")
        editor.busy = nil
        let pendingLock = editor.addAsAudio(reopenedMedia)
        editor.busy = "Smoke lock during validation"
        try require(await pendingLock?.value == false, "Audio validation rechecks editing locks")
        editor.busy = nil
        let pending = editor.addAsAudio(reopenedMedia)
        try await editor.loadProject(from: package)
        try require(await pending?.value == false && editor.project == reopened, "Reopening even the same project invalidates pending audio insertion")
        let pendingFailure = editor.addAsAudio(editor.media(video.id)!)
        try await editor.loadProject(from: package)
        try require(await pendingFailure?.value == false && editor.error == nil, "Stale audio validation errors do not leak into reopened projects")
        try await ready(editor)
        editor.seek(0.75)
        try require(await editor.addAsAudio(reopenedMedia)?.value == true, "Context-menu action adds audio at playhead")
        try require(editor.selectedAudio?.start == 0.75, "Playhead is captured before validation")
        editor.preview(reopenedMedia)
        try await ready(editor)
        try require(await editor.addAsAudio(reopenedMedia)?.value == true, "Source preview supports Add as Audio")
        try require(editor.selectedAudio?.start == 0 && editor.sourceName == nil, "Source-preview insertion starts at zero and returns to timeline")
        try require(await editor.addAsAudio(reopenedMedia, at: 999)?.value == true, "Audio placement clamps to existing duration")
        try require(editor.selectedAudio?.start == reopened.duration && editor.project.duration == reopened.duration, "Audio tail never extends main video")
        editor.edit("Empty audio canvas fixture") { $0.clips = []; $0.audio = []; $0.overlays = []; $0.lyrics = [] }
        try require(await editor.addAsAudio(reopenedMedia, at: 5)?.value == true, "Video audio can create a music canvas")
        try require(editor.project.clips.isEmpty && editor.selectedAudio?.start == 0 && editor.project.duration == duration, "Empty canvas starts audio at zero without video")
        try await ready(editor)
        editor.edit("Restore audio smoke fixture") { $0 = original }
        try await ready(editor)
        print("VIDEO AS AUDIO PASS: placement, no video append, selection, atomic undo/redo, ordinary audio, silent rejection, live mute/volume, portable reopen, project/lock guards, playhead/source preview, music canvas")
    }

    private static func previewLifecycleChecks(_ editor: EditorStore) async throws {
        let original = editor.project
        let video = original.media.first { $0.kind == .video }!
        let music = original.media.first { $0.kind == .audio }!
        var fixture = Project()
        fixture.media = original.media
        fixture.clips = [Clip(mediaID: video.id, sourceOut: 4)]
        fixture.audio = [AudioClip(mediaID: music.id, sourceOut: 4)]
        fixture.overlays = [OverlayClip(mediaID: video.id, sourceOut: 4)]
        editor.edit("Preview lifecycle fixture") { $0 = fixture }
        editor.selectClip(fixture.clips[0].id)
        try await ready(editor)
        editor.seek(0.6)
        try await Task.sleep(for: .milliseconds(150))
        let item = editor.player.currentItem!
        let position = editor.player.currentTime().seconds
        editor.updateClip(\.volume, 0, label: "Preview mute")
        editor.setVolumePoint(time: 1, gain: 0.3)
        editor.edit("Preview layered mix") { project in
            project.audio[0].volume = 0.4
            project.audio[0].fadeIn = 0.5
            project.audio[0].volumePoints = [VolumePoint(time: 1, gain: 0.2)]
            project.overlays[0].clip.volume = 0.5
            project.overlays[0].clip.volumePoints = [VolumePoint(time: 1, gain: 0.6)]
        }
        editor.undo()
        editor.redo()
        try require(!editor.isBuilding && editor.player.currentItem === item, "Audio edits and history retain AVPlayerItem identity")
        try require(abs(editor.player.currentTime().seconds - position) < 0.04, "Paused audio edits preserve preview time")
        editor.togglePlayback()
        try await Task.sleep(for: .milliseconds(120))
        let playingPosition = editor.player.currentTime().seconds
        editor.updateClip(\.volume, 0.7, label: "Preview live gain")
        try require(editor.player.currentItem === item && editor.player.rate > 0, "Live gain does not pause or replace video")
        try await Task.sleep(for: .milliseconds(150))
        try require(editor.player.currentTime().seconds > playingPosition, "Playback continues through gain changes")
        editor.togglePlayback()

        editor.updateClip(\.speed, 0.25, label: "Preview slow")
        try require(editor.isBuilding && editor.player.currentItem === item, "Rebuild retains the previous picture during debounce")
        try await Task.sleep(for: .milliseconds(170))
        editor.updateClip(\.speed, 4, label: "Preview fast")
        editor.updateClip(\.speed, 1.37, label: "Preview custom")
        editor.edit("Preview mix during rebuild") { project in
            project.audio[0].volume = 0.27
            project.audio[0].fadeIn = 0
            project.audio[0].volumePoints = nil
        }
        editor.seek(0.65)
        try await ready(editor)
        let parameters = editor.player.currentItem!.audioMix!.inputParameters
        var gain: Float = -1
        try require(parameters.count == 1 && parameters[0].getVolumeRamp(for: CMTime(seconds: 0.65, preferredTimescale: 600), startVolume: &gain, endVolume: nil, timeRange: nil), "Rebuilt preview has the music mix")
        try require(abs(gain - 0.27) < 0.001, "Audio edits during rebuild reach the final item")
        try require(abs(editor.player.currentTime().seconds - 0.65) < 0.02, "Ready waits for the latest requested seek")
        try require(abs(editor.player.currentItem!.duration.seconds - editor.project.duration) < 0.02, "Only the latest speed build is installed")
        try await movingFrames(editor)
        editor.selectedOverlayID = fixture.overlays[0].id
        editor.updateOverlay(\.clip.speed, 4, label: "Preview overlay fast")
        try await Task.sleep(for: .milliseconds(170))
        editor.updateOverlay(\.clip.speed, 0.73, label: "Preview overlay custom")
        try await ready(editor)
        try await movingFrames(editor)

        editor.updateClip(\.speed, 0.5, label: "Preview cancelled timing")
        editor.preview(video)
        try await ready(editor)
        try await Task.sleep(for: .milliseconds(250))
        try require(editor.sourceName == video.name && editor.player.currentItem?.asset is AVURLAsset, "Source preview wins over stale timeline work")
        let sourceItem = editor.player.currentItem
        var missing = video
        missing.path = directory.appendingPathComponent("missing-source-\(UUID().uuidString).mov").path
        editor.preview(missing)
        for _ in 0..<400 where editor.isBuilding { try await Task.sleep(for: .milliseconds(50)) }
        try require(!editor.isBuilding && editor.error != nil && editor.player.currentItem === sourceItem, "Failed source item readiness reports an error and restores the previous item")
        editor.rebuild()
        try await readyAfterRecovery(editor)
        let usable = editor.player.currentItem
        editor.edit("Preview missing source") { project in
            project.media[0].path = directory.appendingPathComponent("missing-\(UUID().uuidString).mov").path
        }
        for _ in 0..<400 where editor.isBuilding { try await Task.sleep(for: .milliseconds(50)) }
        try require(!editor.isBuilding && editor.error != nil && editor.player.currentItem === usable, "Failed rebuild reports error and retains usable preview")
        editor.undo()
        try await readyAfterRecovery(editor)
        editor.error = "Unrelated error must survive preview recovery"
        editor.rebuild(reload: true)
        for _ in 0..<400 where editor.isBuilding { try await Task.sleep(for: .milliseconds(50)) }
        try require(!editor.isBuilding && editor.error == "Unrelated error must survive preview recovery", "Successful preview must not erase unrelated errors")
        editor.error = nil
        editor.updateClip(\.speed, 2, label: "Preview cancelled empty")
        editor.edit("Preview empty") { $0.clips = []; $0.audio = []; $0.overlays = [] }
        try await Task.sleep(for: .milliseconds(250))
        try require(!editor.isBuilding && editor.player.currentItem == nil, "Empty project cancels stale preview installation")
        editor.edit("Restore preview smoke fixture") { $0 = original }
        if let clip = original.clips.first { editor.selectClip(clip.id) }
        else if let audio = original.audio.first { editor.selectAudio(audio.id) }
        try await ready(editor)
        print("PREVIEW LIFECYCLE PASS: audio item/time/playback identity, undo/redo, rapid main/overlay custom speeds, moving decoded frames, seek readiness, source/empty cancellation, failure recovery")
    }

    private static func fractionalTimingChecks(_ editor: EditorStore) async throws {
        let original = editor.project
        let media = original.media.first { $0.kind == .video }!
        var fixture = Project()
        fixture.media = original.media
        fixture.clips = [Clip(mediaID: media.id, sourceOut: 5.725977604166669),
                         Clip(mediaID: media.id, sourceOut: 1.6336)]
        fixture.transitions = [ClipTransition(from: fixture.clips[0].id, to: fixture.clips[1].id,
                                             style: .blurDissolve, durationFrames: 13)]
        editor.edit("Fractional timing fixture") { $0 = fixture }
        editor.selectClip(fixture.clips[1].id)
        editor.updateClip(\.speed, 0.5, label: "Fractional timing speed")
        editor.selectBoundary(after: fixture.clips[0].id)
        editor.updateTransition(\.durationFrames, 12, label: "Fractional timing transition")
        try await ready(editor)
        let edited = editor.project
        for position in [0.5, 5.25, 6.2] {
            editor.seek(position)
            try await Task.sleep(for: .milliseconds(150))
            try await movingFrames(editor)
        }
        editor.rebuild(reload: true)
        try await ready(editor)
        editor.seek(0.5)
        try await Task.sleep(for: .milliseconds(150))
        try await movingFrames(editor)
        try require(editor.project == edited, "Reload repairs fractional timing without changing edits")
        editor.edit("Restore fractional timing fixture") { $0 = original }
        if let clip = original.clips.first { editor.selectClip(clip.id) }
        else if let audio = original.audio.first { editor.selectAudio(audio.id) }
        try await ready(editor)
        print("FRACTIONAL TIMING PASS: speed and transition-frame edits, moving frames before/during/after overlap, reload without lost settings")
    }

    private static func framingChecks(_ editor: EditorStore) async throws {
        let original = editor.project
        let imageURL = directory.appendingPathComponent("Original-picture.png")
        let gradient = CIFilter(name: "CILinearGradient", parameters: [
            "inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: 640, y: 360),
            "inputColor0": CIColor(red: 0.9, green: 0.15, blue: 0.1),
            "inputColor1": CIColor(red: 0.1, green: 0.6, blue: 1)
        ])!.outputImage!.cropped(to: CGRect(x: 0, y: 0, width: 640, height: 360))
        let cgImage = CIContext().createCGImage(gradient, from: gradient.extent)!
        try NSBitmapImageRep(cgImage: cgImage).representation(using: .png, properties: [:])!.write(to: imageURL)
        editor.edit("Picture smoke fixture") { $0 = Project() }
        let emptyProject = editor.project
        await editor.importAndInsertURLs([imageURL], at: 0)
        guard let directPicture = editor.project.media.first(where: { $0.path == imageURL.path }),
              let directClip = editor.selectedClip else {
            throw ProjectError.invalid("Direct picture insertion did not import and select its clip")
        }
        try require(directClip.mediaID == directPicture.id && directClip.duration == 5,
                    "Direct picture import adds it to the project and inserts a five-second clip")
        editor.undo()
        try require(editor.project == emptyProject, "Undo removes direct picture and its new project media together")
        await editor.importURLs([imageURL])
        guard let picture = editor.project.media.last else { throw ProjectError.invalid("Picture import failed") }
        try require(picture.kind == .image && editor.thumbnails[picture.id] != nil, "Pictures import with oriented thumbnails")
        editor.preview(picture)
        try await ready(editor)
        try require(editor.sourceName == picture.name, "Picture source preview loads")
        editor.add(picture)
        let id = editor.selectedClipID!
        try require(editor.selectedClip?.duration == 5, "New pictures default to five seconds")
        editor.setPictureDuration(id, duration: 8)
        try require(editor.selectedClip?.duration == 8, "Picture duration is independent of source duration")
        editor.undo()
        try require(editor.selectedClip?.duration == 5, "Picture duration undoes in one step")
        editor.redo()
        editor.seek(4)
        editor.split()
        try require(editor.project.clips.count == 2 && editor.project.clips[0].framingKeyframes?.last?.linkID != nil, "Splitting before enabling animation creates linked framing")
        editor.undo()
        try require(editor.project.clips.count == 1 && editor.project.clips[0].framingKeyframes == nil, "Undo restores the original unkeyed picture")
        editor.selectClip(id)
        editor.openFramingEditor()
        try require(editor.selectedClip?.framingKeyframes?.count == 2, "Opening framing seeds start and end")
        let middle = editor.setFramingKeyframe(id, time: 4, transform: FramingTransform(centerX: 0.5, centerY: 0.5, zoom: 2, rotation: 0))!
        editor.selectedFramingID = middle
        for _ in 0..<80 where cameraFrameView?.window == nil { try await Task.sleep(for: .milliseconds(50)) }
        try await Task.sleep(for: .milliseconds(700))
        guard let probe = cameraFrameView, let window = probe.window else { throw ProjectError.invalid("Camera editor did not present its drag surface") }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        for _ in 0..<200 where !NSApp.isActive || !window.isKeyWindow { try await Task.sleep(for: .milliseconds(100)) }
        if !NSApp.isActive { NSRunningApplication.current.activate(options: [.activateAllWindows, .activateIgnoringOtherApps]) }
        try await Task.sleep(for: .milliseconds(500))
        window.makeKeyAndOrderFront(nil)
        try require(NSApp.isActive && window.isKeyWindow, "Framing gesture window must be active (app=\(NSApp.isActive), key=\(window.isKeyWindow))")
        window.makeFirstResponder(nil)
        try await Task.sleep(for: .milliseconds(500))
        let beforeDrag = editor.project
        try capture(window, to: directory.appendingPathComponent("framing-before-drag.png"))
        let center = probe.convert(CGPoint(x: probe.bounds.midX, y: probe.bounds.midY), to: nil)
        try await mouse(window, type: .leftMouseDown, at: center)
        try await mouse(window, type: .leftMouseDragged, at: CGPoint(x: center.x + 20, y: center.y))
        try await mouse(window, type: .leftMouseUp, at: CGPoint(x: center.x + 20, y: center.y))
        try require(editor.visualClip(id)?.framingKeyframes?.first(where: { $0.id == middle })?.transform.centerX ?? 0 > 0.5, "Dragging camera frame changes pan")
        editor.undo()
        try require(editor.project == beforeDrag, "One undo restores the entire camera drag")
        editor.redo()
        try await Task.sleep(for: .milliseconds(300))
        let beforeResize = editor.project
        let pose = editor.visualClip(id)!.framingKeyframes!.first { $0.id == middle }!.transform
        let imageScale = min((probe.bounds.width - 64) / 640, (probe.bounds.height - 64) / 360)
        let corner = CGPoint(x: center.x + 640 * imageScale * (pose.centerX - 0.5) + 320 * imageScale / pose.zoom,
                             y: center.y - 360 * imageScale * (pose.centerY - 0.5) - 180 * imageScale / pose.zoom)
        try await mouse(window, type: .leftMouseDown, at: corner)
        try await mouse(window, type: .leftMouseDragged, at: CGPoint(x: corner.x - 20, y: corner.y + 10))
        try await mouse(window, type: .leftMouseUp, at: CGPoint(x: corner.x - 20, y: corner.y + 10))
        try require(editor.visualClip(id)!.framingKeyframes!.first { $0.id == middle }!.transform.zoom > pose.zoom, "Resizing camera corner changes zoom")
        editor.undo()
        try require(editor.project == beforeResize, "Camera resize is one undo step")
        editor.redo()
        try await liveFramingChecks(editor, clipID: id, keyframeID: middle)
        try await scrubFramingChecks(editor, clipID: id)
        editor.selectedFramingID = middle
        try await Task.sleep(for: .milliseconds(200))
        try capture(window, to: directory.appendingPathComponent("framing-editor.png"))
        guard let rail = framingRailView else { throw ProjectError.invalid("Framing slider did not expose its dots") }
        let beforeMove = editor.project
        let dot = rail.convert(CGPoint(x: rail.bounds.midX, y: rail.bounds.midY), to: nil)
        try await mouse(window, type: .leftMouseDown, at: dot)
        try await mouse(window, type: .leftMouseDragged, at: CGPoint(x: dot.x + 28, y: dot.y))
        try await mouse(window, type: .leftMouseUp, at: CGPoint(x: dot.x + 28, y: dot.y))
        try require(editor.visualClip(id)!.framingKeyframes!.first(where: { $0.id == middle })!.time > 4, "Framing slider dot drag changes frame time")
        editor.undo()
        try require(editor.project == beforeMove, "Framing dot move is one undo step")
        editor.showFramingEditor = false
        try await Task.sleep(for: .milliseconds(250))
        let end = editor.selectedClip!.framingKeyframes!.last!
        editor.setFramingKeyframe(id, id: end.id, time: 8, transform: FramingTransform(centerX: 0.7, centerY: 0.4, zoom: 3, rotation: 35))
        try await framingMotionChecks(editor, clipID: id)
        try await ready(editor)
        editor.seek(1)
        try await movingFrames(editor)
        let animated = editor.project
        editor.seek(3)
        editor.split()
        try require(editor.project.clips.count == 2, "Animated picture splits")
        let leftID = editor.project.clips[0].id, rightID = editor.project.clips[1].id
        let left = editor.project.clips[0].framingKeyframes!.first { abs($0.time - 3) < 0.00001 }!
        let right = editor.project.clips[1].framingKeyframes!.first { abs($0.time - 3) < 0.00001 }!
        try require(left.linkID != nil && left.linkID == right.linkID, "Split endpoints share a link")
        let changed = FramingTransform(centerX: 0.6, centerY: 0.6, zoom: 2.5, rotation: 20)
        editor.setFramingKeyframe(rightID, id: right.id, time: right.time, transform: changed)
        try require(editor.visualClip(leftID)?.framingKeyframes?.first(where: { $0.id == left.id })?.transform == changed, "Editing the right boundary updates the left")
        editor.undo()
        try require(editor.visualClip(leftID)?.framingKeyframes?.first(where: { $0.id == left.id })?.transform == left.transform, "Linked edit is one undo step")
        editor.redo()
        let package = directory.appendingPathComponent("Framed pictures.cutroom")
        try require(await editor.save(to: package), "Framed pictures save")
        try await editor.loadProject(from: package)
        let reopened = editor.project
        editor.selectClip(rightID)
        editor.deleteSelection()
        try require(editor.visualClip(leftID)?.framingKeyframes?.first(where: { $0.id == left.id })?.linkID == nil, "Deleting a linked peer clears its orphan link")
        editor.undo()
        try require(editor.project == reopened, "Undo deletion restores both linked pieces")
        editor.setFramingKeyframe(leftID, id: left.id, time: left.time, transform: FramingTransform(zoom: 1.7))
        try require(editor.visualClip(rightID)?.framingKeyframes?.first(where: { $0.id == right.id })?.transform.zoom == 1.7, "Reopened link updates in reverse direction")
        editor.unlinkFramingKeyframe(rightID, id: right.id)
        editor.setFramingKeyframe(rightID, id: right.id, time: right.time, transform: changed)
        try require(editor.visualClip(leftID)?.framingKeyframes?.first(where: { $0.id == left.id })?.transform.zoom == 1.7, "Unlink stops cross-clip updates")
        editor.edit("Export framed split fixture") { $0 = reopened }
        try await ready(editor)
        editor.seek(3.2)
        try await movingFrames(editor)
        let output = directory.appendingPathComponent("Framed-pictures.mp4")
        let settings = ExportPreset.whatsapp.settings
        editor.startExport(to: output, settings: settings, reveal: false)
        try await exportFinished(editor)
        let asset = AVURLAsset(url: output)
        try require(abs(try await asset.load(.duration).seconds - 8) < 0.1, "Picture export preserves edited duration")
        let exported = try await AVAssetImageGenerator(asset: asset).image(at: CMTime(seconds: 3.2, preferredTimescale: 600)).image
        try require(Set(exported.dataProvider!.data! as Data).count > 25, "Picture export contains decoded color pixels")
        editor.edit("Picture split undo fixture") { $0 = animated }
        editor.selectClip(id)
        editor.seek(3)
        editor.split()
        editor.undo()
        try require(editor.project == animated, "One undo restores unsplit framing")
        guard let video = original.media.first(where: { $0.kind == .video }) else { throw ProjectError.invalid("Video fixture is missing") }
        let videoClip = Clip(mediaID: video.id, sourceOut: min(4, video.duration))
        editor.edit("Video framing fixture") { project in
            project = Project()
            project.media = [video, picture]
            project.clips = [videoClip]
        }
        editor.selectClip(videoClip.id)
        editor.openFramingEditor()
        try require(editor.framingClip?.framingKeyframes?.count == 2, "Video uses the same framing editor")
        editor.setFramingKeyframe(videoClip.id, time: videoClip.sourceOut, transform: changed)
        try await Task.sleep(for: .milliseconds(700))
        try await scrubFramingChecks(editor, clipID: videoClip.id)
        editor.showFramingEditor = false
        editor.add(picture, at: editor.project.duration)
        let neighbor = editor.selectedClip!
        let beforeLink = editor.project
        editor.linkFramingBoundary(videoClip.id, direction: .next, useOther: false)
        try require(editor.visualClip(neighbor.id)!.framingKeyframes!.first!.transform == changed, "Next link joins video end to picture start")
        editor.undo()
        try require(editor.project == beforeLink, "Linking an unkeyed neighbor and seeding endpoints is atomic")
        editor.redo()
        let neighborStart = editor.visualClip(neighbor.id)!.framingKeyframes!.first!
        editor.setFramingKeyframe(neighbor.id, id: neighborStart.id, time: neighborStart.time, transform: FramingTransform(zoom: 1.4))
        try require(editor.visualClip(videoClip.id)!.framingKeyframes!.last!.transform.zoom == 1.4, "Previous link propagates in reverse")
        editor.add(picture, at: editor.project.duration)
        let tail = editor.selectedClip!
        editor.linkFramingBoundary(neighbor.id, direction: .next, useOther: false)
        try require(editor.project.linkedFramingNeighbor(clipID: neighbor.id, direction: .previous)?.id == videoClip.id && editor.project.linkedFramingNeighbor(clipID: neighbor.id, direction: .next)?.id == tail.id, "Previous and next links have independent directional state")
        let bothLinked = editor.project
        editor.unlinkFramingBoundary(neighbor.id, direction: .previous)
        try require(editor.project.linkedFramingNeighbor(clipID: neighbor.id, direction: .previous) == nil && editor.project.linkedFramingNeighbor(clipID: neighbor.id, direction: .next)?.id == tail.id, "Unlink Previous preserves Next")
        editor.undo()
        try require(editor.project == bothLinked, "Directional unlink undoes atomically")
        editor.unlinkFramingBoundary(neighbor.id, direction: .next)
        try require(editor.project.linkedFramingNeighbor(clipID: neighbor.id, direction: .previous)?.id == videoClip.id && editor.project.linkedFramingNeighbor(clipID: neighbor.id, direction: .next) == nil, "Unlink Next preserves Previous")
        editor.seek(0)
        editor.addOverlay(picture)
        let overlayID = editor.selectedOverlay!.id
        editor.setPictureDuration(overlayID, duration: 4)
        editor.openFramingEditor()
        try require(editor.framingClip?.id == overlayID, "Picture overlay opens its own framing editor")
        editor.showFramingEditor = false
        editor.setFramingKeyframe(overlayID, time: 4, transform: changed)
        editor.seek(2)
        editor.split()
        try require(editor.project.overlays.count == 2 && editor.project.overlays[0].clip.framingKeyframes!.first(where: { abs($0.time - 2) < 0.000001 })?.linkID != nil, "Overlay split links framing endpoints")
        editor.duplicate()
        try require(editor.selectedOverlay!.clip.framingKeyframes!.allSatisfy { $0.linkID == nil }, "Duplicated overlay framing is independent")
        try await ready(editor)
        editor.seek(0.3)
        try await movingFrames(editor)
        editor.edit("Restore framing smoke fixture") { $0 = original }
        try await ready(editor)
        print("FRAMING PASS: picture import/source preview, duration and undo, native camera pan/resize with atomic undo, intermediate frames, moving preview, linked split, unlink, save/reopen, decoded export, animated video and picture overlays, independent duplication")
    }

    private static func framingPreviewPixels() throws -> Data {
        guard let image = framingPreviewImage, let pixels = image.dataProvider?.data else {
            throw ProjectError.invalid("Live framing preview did not render")
        }
        return pixels as Data
    }

    private static func liveFramingChecks(_ editor: EditorStore, clipID: UUID, keyframeID: UUID) async throws {
        let controls: [(String, WritableKeyPath<FramingTransform, Double>, ClosedRange<Double>)] = [
            ("Horizontal (%)", \.centerX, 0...1), ("Vertical (%)", \.centerY, 0...1),
            ("Zoom (×)", \.zoom, 1...8), ("Rotation (°)", \.rotation, -180...180)
        ]
        for (title, keyPath, range) in controls {
            guard let slider = framingSliderViews[title], let window = slider.window else { throw ProjectError.invalid("Missing \(title) slider") }
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(nil)
            try await Task.sleep(for: .milliseconds(200))
            try require(NSApp.isActive && window.isKeyWindow, "Slider window must remain active")
            let before = editor.project
            let pose = editor.visualClip(clipID)!.framingKeyframes!.first { $0.id == keyframeID }!.transform
            let pixels = try framingPreviewPixels()
            let fraction = (pose[keyPath: keyPath] - range.lowerBound) / (range.upperBound - range.lowerBound)
            let start = slider.convert(CGPoint(x: 8 + fraction * (slider.bounds.width - 16), y: slider.bounds.midY), to: nil)
            let end = CGPoint(x: start.x + 18, y: start.y)
            try await mouse(window, type: .leftMouseDown, at: start)
            try await mouse(window, type: .leftMouseDragged, at: end)
            try await Task.sleep(for: .milliseconds(300))
            try require(editor.project == before, "\(title) draft must not commit while dragging")
            try require(abs((framingPreviewPose?[keyPath: keyPath] ?? pose[keyPath: keyPath]) - pose[keyPath: keyPath]) > 0.001, "\(title) updates the camera before release")
            try require(try framingPreviewPixels() != pixels, "\(title) updates picture pixels before release")
            let preview = framingPreviewPose
            try await mouse(window, type: .leftMouseUp, at: end)
            try require(editor.visualClip(clipID)!.framingKeyframes!.first { $0.id == keyframeID }!.transform == preview, "\(title) commits the shown preview")
            let committed = editor.project
            editor.undo()
            try require(editor.project == before, "\(title) is one undo step")
            editor.redo()
            try require(editor.project == committed, "\(title) redo restores the previewed pose")
            editor.undo()
            try await Task.sleep(for: .milliseconds(200))
        }
        guard let canvas = cameraFrameView, let window = canvas.window else { throw ProjectError.invalid("Camera rotation canvas is missing") }
        let before = editor.project
        let pose = editor.visualClip(clipID)!.framingKeyframes!.first { $0.id == keyframeID }!.transform
        let scale = min((canvas.bounds.width - 64) / 640, (canvas.bounds.height - 64) / 360)
        let center = canvas.convert(CGPoint(x: canvas.bounds.midX + 640 * scale * (pose.centerX - 0.5), y: canvas.bounds.midY + 360 * scale * (pose.centerY - 0.5)), to: nil)
        let radius = 180 * scale / pose.zoom + 18
        let start = CGPoint(x: center.x, y: center.y + radius)
        let end = CGPoint(x: center.x + radius, y: center.y)
        let pixels = try framingPreviewPixels()
        try await mouse(window, type: .leftMouseDown, at: start)
        try await mouse(window, type: .leftMouseDragged, at: end)
        try require(editor.project == before, "Rotation handle drafts without committing")
        try require(abs((framingPreviewPose?.rotation ?? 0) - 90) < 2, "Rotation handle follows a quarter turn")
        try require(try framingPreviewPixels() != pixels, "Rotation handle updates picture pixels before release")
        try await mouse(window, type: .leftMouseUp, at: end)
        try require(abs(editor.visualClip(clipID)!.framingKeyframes!.first { $0.id == keyframeID }!.transform.rotation - 90) < 2, "Rotation handle commits its angle")
        try capture(window, to: directory.appendingPathComponent("framing-live-rotation.png"))
        let quarterTurn = editor.project
        try await Task.sleep(for: .milliseconds(200))
        let rotatedStart = end
        let diagonal = CGPoint(x: center.x + radius / sqrt(2), y: center.y + radius / sqrt(2))
        try await mouse(window, type: .leftMouseDown, at: rotatedStart)
        try await mouse(window, type: .leftMouseDragged, at: diagonal)
        try require(editor.project == quarterTurn, "A second rotation remains a draft")
        try require(abs((framingPreviewPose?.rotation ?? 0) - 45) < 2, "Already-rotated handle follows the cursor without jumping")
        try await mouse(window, type: .leftMouseUp, at: diagonal)
        let rotatedPose = editor.visualClip(clipID)!.framingKeyframes!.first { $0.id == keyframeID }!.transform
        try require(abs(rotatedPose.rotation - 45) < 2 && rotatedPose.centerX == pose.centerX && rotatedPose.centerY == pose.centerY && rotatedPose.zoom == pose.zoom, "Repeated rotation preserves pan and zoom")
        editor.undo()
        try require(editor.project == quarterTurn, "Second rotation undoes independently")
        editor.undo()
        try require(editor.project == before, "Rotation handle is one undo step")
        try await Task.sleep(for: .milliseconds(200))
        print("LIVE FRAMING PASS: pan/zoom/rotation sliders update rendered pixels before release; rotation handle quarter-turn; atomic undo/redo")
    }

    private static func framingPlaybackChecks(_ editor: EditorStore, checkEnd: Bool = false, checkSource: Bool = false) async throws {
        for _ in 0..<80 where framingPlayButton?.window == nil || framingPreviewPose == nil {
            try await Task.sleep(for: .milliseconds(50))
        }
        guard let button = framingPlayButton, let window = button.window, let beforePose = framingPreviewPose else {
            throw ProjectError.invalid("Framing playback controls are missing")
        }
        let project = editor.project
        let source = framingSourceImage?.dataProvider?.data as Data?
        let location = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
        func clickPlay() async throws {
            try await mouse(window, type: .leftMouseDown, at: location)
            try await mouse(window, type: .leftMouseUp, at: location)
        }
        try await clickPlay()
        try await Task.sleep(for: .milliseconds(500))
        try require(framingPlaybackPlaying && framingPlaybackTime > 0.2 && framingPreviewPose != beforePose,
                    "Framing playback advances the cursor and preview")
        if checkSource {
            try require(source != nil && framingSourceImage?.dataProvider?.data as Data? != source,
                        "Framing playback advances the source image")
        }
        try require(editor.project == project && !editor.isPlaying, "Framing playback does not edit the project or play the movie")
        try await clickPlay()
        try await Task.sleep(for: .milliseconds(100))
        let paused = framingPlaybackTime, pausedPose = framingPreviewPose
        try await Task.sleep(for: .milliseconds(200))
        try require(!framingPlaybackPlaying && abs(framingPlaybackTime - paused) < 0.001 && framingPreviewPose == pausedPose,
                    "Framing playback pauses at the current position")
        if checkEnd {
            try await clickPlay()
            for _ in 0..<100 where framingPlaybackPlaying { try await Task.sleep(for: .milliseconds(50)) }
            guard let clip = editor.framingClip else { throw ProjectError.invalid("Framing clip missing") }
            try require(!framingPlaybackPlaying && abs(framingPlaybackTime - clip.duration) < 0.001,
                        "Framing playback stops at the clip end")
            try await clickPlay()
            try await Task.sleep(for: .milliseconds(200))
            try require(framingPlaybackPlaying && framingPlaybackTime < clip.duration / 2,
                        "Framing playback restarts after the end")
            try await clickPlay()
        }
    }

    private static func scrubFramingChecks(_ editor: EditorStore, clipID: UUID) async throws {
        guard let rail = framingRailView, let window = rail.window else { throw ProjectError.invalid("Framing scrub rail is missing") }
        window.makeKeyAndOrderFront(nil)
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        let before = editor.project
        let clip = editor.visualClip(clipID)!
        var previous: Data?
        for fraction in [0.15, 0.45] {
            let location = rail.convert(CGPoint(x: 8 + fraction * (rail.bounds.width - 16), y: rail.bounds.midY), to: nil)
            try await mouse(window, type: .leftMouseDown, at: location)
            try await mouse(window, type: .leftMouseDragged, at: location)
            try await Task.sleep(for: .milliseconds(500))
            let expected = clip.framingTransform(at: clip.sourceIn + fraction * (clip.sourceOut - clip.sourceIn))
            try require(editor.selectedFramingID == nil && abs((framingPreviewPose?.zoom ?? 0) - expected.zoom) < 0.001,
                        "Scrubbing shows the interpolated camera immediately (expected \(expected.zoom), actual \(framingPreviewPose?.zoom.description ?? "missing"), selection \(String(describing: editor.selectedFramingID)))")
            let pixels = try framingPreviewPixels()
            if let previous { try require(pixels != previous, "Scrubbing changes rendered picture/video pixels") }
            previous = pixels
            try await mouse(window, type: .leftMouseUp, at: location)
        }
        try require(editor.project == before, "Scrubbing never edits keyframes")
        print("FRAMING SCRUB PASS: \(editor.media(clip.mediaID)!.kind), interpolated pose and changing preview pixels, no project mutation")
    }

    private static func framingMotionChecks(_ editor: EditorStore, clipID: UUID) async throws {
        let first = editor.visualClip(clipID)!.framingKeyframes!.first!
        try require(first.outgoingEasing == .ease, "New framing defaults to eased motion")
        let before = editor.project
        editor.setFramingEasing(clipID, point: first, incoming: .ease, outgoing: .exponential)
        try require(editor.visualClip(clipID)!.framingKeyframes!.first!.outgoingEasing == .exponential, "Outgoing preset remains editable")
        editor.undo()
        try require(editor.project == before, "Preset changes undo atomically")
        editor.redo()
        var fixture = editor.visualClip(clipID)!
        let lastIndex = fixture.framingKeyframes!.count - 1
        fixture.framingKeyframes![lastIndex].time = fixture.sourceOut + 0.0000001
        let endID = fixture.framingKeyframes![lastIndex].id
        let window = NSWindow(contentRect: NSRect(x: 150, y: 150, width: 240, height: 80), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        for width in [180.0, 24.0] {
            var selected: UUID?
            var probe: NSView?
            window.contentView = NSHostingView(rootView:
                FramingTimeRail(editor: editor, clip: fixture, select: { selected = $0.id })
                    .frame(width: width, height: 28).clipped()
                    .background(FramingControlProbe { probe = $0 }))
            window.makeKeyAndOrderFront(nil)
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            try await Task.sleep(for: .milliseconds(500))
            guard let rail = probe else { throw ProjectError.invalid("Endpoint rail not visible") }
            let end = rail.convert(CGPoint(x: rail.bounds.width - 8, y: rail.bounds.midY), to: nil)
            try await mouse(window, type: .leftMouseDown, at: end)
            try await mouse(window, type: .leftMouseUp, at: end)
            try require(selected == endID, "Final dot remains visible and selectable with boundary roundoff at width \(width)")
        }
        print("FRAMING SIMPLIFICATION PASS: preset history, final-dot selection with boundary roundoff and narrow clipped rails")
    }

    private static func readyAfterRecovery(_ editor: EditorStore) async throws {
        for _ in 0..<400 where editor.isBuilding { try await Task.sleep(for: .milliseconds(50)) }
        try await ready(editor)
    }

    private static func movingFrames(_ editor: EditorStore) async throws {
        let item = editor.player.currentItem!
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        item.add(output)
        defer { editor.player.pause(); editor.isPlaying = false; item.remove(output) }
        let initial = editor.player.currentTime().seconds
        editor.togglePlayback()
        let context = CIContext()
        var previous: Data?
        for _ in 0..<30 {
            try await Task.sleep(for: .milliseconds(80))
            guard let buffer = output.copyPixelBuffer(forItemTime: editor.player.currentTime(), itemTimeForDisplay: nil) else { continue }
            let image = CIImage(cvPixelBuffer: buffer)
            guard let frame = context.createCGImage(image, from: image.extent), let data = frame.dataProvider?.data else { continue }
            let pixels = data as Data
            try require(Set(pixels).count > 25, "Retimed preview must produce nonblack decoded pixels")
            if let previous, previous != pixels, editor.player.currentTime().seconds > initial + 0.1 { return }
            previous = pixels
        }
        throw ProjectError.invalid("Retimed preview did not produce advancing visible frames")
    }

    private static func timedTextChecks(_ editor: EditorStore) async throws {
        let before = editor.project
        editor.seek(0.5)
        editor.addText()
        guard let title = editor.selectedText else { throw ProjectError.invalid("Adding text did not select a title") }
        try require(title.keyframes.map(\.time) == [0, title.duration] && editor.selectedTextKeyID == title.keyframes[0].id,
                    "New title starts with a selected Start and a pinned End")
        try require(abs(title.start - 0.5) < 0.001 && editor.selectedClip == nil, "Text is independent of the selected video")
        try await ready(editor)
        try require(abs(editor.playhead - title.start) < 0.001, "Adding text leaves its leading edge at the playhead")
        for _ in 0..<50 where elementInspectorTabs?.window == nil { try await Task.sleep(for: .milliseconds(50)) }
        guard let tabs = elementInspectorTabs, let inspectorWindow = tabs.window else {
            throw ProjectError.invalid("Element inspector tabs are missing")
        }
        try require(editor.elementInspectorTab == .specific, "A new title opens on Specific")
        for (index, tab) in [(2, ElementInspectorTab.animation), (1, .frame), (0, .specific)] {
            let point = tabs.convert(CGPoint(x: tabs.bounds.width * (Double(index) + 0.5) / 3, y: tabs.bounds.midY), to: nil)
            try await mouse(inspectorWindow, type: .leftMouseDown, at: point)
            try await mouse(inspectorWindow, type: .leftMouseUp, at: point)
            try require(editor.elementInspectorTab == tab, "Clicking \(tab.rawValue) opens its inspector tab")
            if tab == .frame {
                for _ in 0..<20 where textFrameRails[title.id]?.window == nil { try await Task.sleep(for: .milliseconds(50)) }
                try require(textFrameRails[title.id]?.window != nil, "Frame tab displays the text frame rail")
            }
        }
        try capture(inspectorWindow, to: directory.appendingPathComponent("text-inspector-tabs.png"))
        editor.updateText(title.id, \.text, "CUTROOM TEXT", label: "Edit text")
        var animation = GIFAnimation.noEffects
        animation.entrance = .flyUp
        editor.setTextClipAnimation(animation, label: "Text animation")
        editor.duplicate()
        guard let copy = editor.selectedText, copy.id != title.id else { throw ProjectError.invalid("Duplicate text is not independently selected") }
        try require(TextTimelineTrack.rows(for: editor.project.textClips).count == 2, "Overlapping titles remain separately selectable")
        try await ready(editor)
        for _ in 0..<50 where textStrips[copy.id]?.window == nil { try await Task.sleep(for: .milliseconds(50)) }
        guard let strip = textStrips[copy.id], let window = strip.window else { throw ProjectError.invalid("Text track is missing") }
        strip.scrollToVisible(strip.bounds)
        window.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .milliseconds(300))
        let origin = strip.convert(CGPoint(x: strip.bounds.midX, y: strip.bounds.midY), to: nil)
        let target = CGPoint(x: origin.x + 32.5, y: origin.y)
        let beforeMove = editor.project
        try await mouse(window, type: .leftMouseDown, at: origin)
        try await mouse(window, type: .leftMouseDragged, at: target)
        try await mouse(window, type: .leftMouseUp, at: target)
        try require(abs((editor.selectedText?.start ?? 0) - 1) < 0.03, "Dragging the text strip moves it on the movie timeline")
        editor.undo()
        try require(editor.project == beforeMove, "Dragging text undoes in one step")
        editor.redo()
        editor.deleteSelection()
        try require(editor.project.textClips.count == 1 && editor.project.clips == before.clips, "Deleting text leaves video intact")
        editor.undo()
        try require(editor.project.textClips.count == 2, "Deleted text can be restored")
        editor.selectText(copy.id)
        editor.deleteSelection()
        editor.seek(title.start + title.duration)
        let nextStart = editor.playhead
        editor.addText()
        try await ready(editor)
        try require(editor.selectedText?.start == nextStart && abs(editor.playhead - nextStart) < 0.001 &&
                    TextTimelineTrack.rows(for: editor.project.textClips).count == 1, "Back-to-back titles start at the playhead on the same row")
        try await Task.sleep(for: .milliseconds(150))
        try await textMenuChecks(editor)
        editor.edit("Restore text fixture") { $0 = before }
        editor.selectClip(before.clips[0].id)
        try await ready(editor)
        print("TEXT TRACK PASS: add, edit, overlap, duplicate, native drag, undo/redo and independent deletion")
    }

    private static func textMenuChecks(_ editor: EditorStore) async throws {
        guard let surface = textMenuView, let window = surface.window, let first = editor.project.textClips.first,
              let baseItem = editor.player.currentItem else { throw ProjectError.invalid("Text menu fixture is missing") }
        func menu(at time: Double) throws -> NSMenu {
            let location = surface.convert(CGPoint(x: time * 65, y: 16), to: nil)
            guard let event = NSEvent.mouseEvent(with: .rightMouseDown, location: location, modifierFlags: [],
                                                 timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                 context: nil, eventNumber: 1, clickCount: 1, pressure: 1),
                  let menu = surface.menu(for: event) else { throw ProjectError.invalid("Missing right-click menu") }
            return menu
        }
        func perform(_ name: String, at time: Double) throws {
            let menu = try menu(at: time)
            guard let item = menu.item(withTitle: name), item.isEnabled, let action = item.action,
                  NSApp.sendAction(action, to: item.target, from: item) else { throw ProjectError.invalid("Cannot perform \(name) at \(time)") }
        }
        editor.seek(1.25)
        try perform("Add Text Here", at: 0.125)
        try require(editor.selectedText?.start == 0.125, "Empty-track menu uses the click, not the old playhead")
        editor.undo()
        try await Task.sleep(for: .milliseconds(100))
        try perform("Split Text Here", at: first.start + 1)
        try require(editor.project.textClips.first(where: { $0.id == first.id })?.duration == 1, "Split targets the right-clicked title and time")
        guard let leftTitle = editor.project.textClips.first(where: { $0.id == first.id }), let rightTitle = editor.selectedText,
              leftTitle.linkedNextTextID == rightTitle.id, let start = rightTitle.editableFrames.first else { throw ProjectError.invalid("Split text boundary not linked") }
        editor.selectTextFrame(rightTitle, key: start)
        var moved = start.pose
        moved.x = 0.25
        editor.editTextPose(moved)
        try require(editor.project.textClips.first(where: { $0.id == leftTitle.id })?.pose(at: leftTitle.duration) == moved, "Right start edits move the linked left end")
        editor.undo()
        try await Task.sleep(for: .milliseconds(100))
        try perform("Delete Text", at: first.start + 0.5)
        try require(!editor.project.textClips.contains(where: { $0.id == first.id }), "Delete targets clicked title, not the selected half")
        editor.undo()
        editor.undo()
        try require(editor.player.currentItem === baseItem && !editor.isBuilding, "Text menu edits and history preserve the ready video item")
        editor.addTextFrame(first.id, at: 1)
        var pose = first.pose(at: 1)
        pose.x = 0.72
        pose.zoom = 1.4
        pose.rotation = 18
        editor.editTextPose(pose)
        let frameCount = editor.selectedText!.keyframes.count
        editor.seek(first.start + 0.3)
        var animation = GIFAnimation.noEffects
        animation.entrance = .fade
        animation.exit = .pop
        editor.setTextClipAnimation(animation, label: "Text animation")
        try require(editor.selectedText!.keyframes.count == frameCount, "Scrubbing and changing effects never add a dot")
        editor.seek(first.start + 1)
        let frame = editor.selectedText?.keyframes.first(where: { abs($0.time - 1) < 0.00001 })
        try require(frame?.pose == pose && editor.selectedText?.clipAnimation == animation,
                    "Transform remains on the selected frame and effects belong to the title")
        try await Task.sleep(for: .milliseconds(150))
        guard let overlay = textPreviewOverlay, let move = overlay.movePoint, let previewWindow = overlay.window else {
            throw ProjectError.invalid("Selected title has no preview editing frame")
        }
        let dragStart = overlay.convert(move, to: nil)
        let dragEnd = CGPoint(x: dragStart.x - 20, y: dragStart.y + 8)
        let beforeDrag = editor.project
        try await mouse(previewWindow, type: .leftMouseDown, at: dragStart)
        try await mouse(previewWindow, type: .leftMouseDragged, at: dragEnd)
        try require((editor.textPoseDraft?.x ?? 1) < pose.x, "Inspector receives live viewer drag before release")
        try require(editor.project == beforeDrag, "Viewer previews without mutating history during drag")
        try await mouse(previewWindow, type: .leftMouseUp, at: dragEnd)
        try require((editor.selectedText?.pose(at: 1).x ?? 1) < pose.x, "Dragging the title in the viewer moves its key")
        editor.undo()
        try require(editor.project == beforeDrag, "One undo restores the entire viewer gesture")
        for rotate in [false, true] {
            try await Task.sleep(for: .milliseconds(100))
            guard let center = overlay.movePoint, let handle = rotate ? overlay.rotationPoint : overlay.zoomPoint else {
                throw ProjectError.invalid("Missing viewer transform handle")
            }
            let dx = handle.x - center.x, dy = handle.y - center.y
            let end = rotate ? CGPoint(x: center.x + 0.9 * dx - 0.4 * dy, y: center.y + 0.4 * dx + 0.9 * dy)
                             : CGPoint(x: center.x + dx * 0.8, y: center.y + dy * 0.8)
            try await mouse(previewWindow, type: .leftMouseDown, at: overlay.convert(handle, to: nil))
            try await mouse(previewWindow, type: .leftMouseDragged, at: overlay.convert(end, to: nil))
            try await mouse(previewWindow, type: .leftMouseUp, at: overlay.convert(end, to: nil))
            guard let edited = editor.selectedText?.pose(at: 1) else { throw ProjectError.invalid("Missing edited title") }
            try require(rotate ? abs(edited.rotation - pose.rotation) > 5 : edited.zoom < pose.zoom, "Viewer handle edits the frame transform")
            editor.undo()
            try require(editor.project == beforeDrag, "Viewer handle edit is one undo step")
        }
        previewWindow.setContentSize(NSSize(width: 1440, height: 900))
        try await Task.sleep(for: .milliseconds(200))
        guard let rail = textFrameRails[first.id], let slider = framingSliderViews["Horizontal (%)"], rail.window != nil, slider.window != nil, let selected = editor.selectedTextKeyID else {
            try capture(previewWindow, to: directory.appendingPathComponent("text-inspector.png"))
            throw ProjectError.invalid("Inspector frame rail, transform slider or selection missing")
        }
        rail.scrollToVisible(rail.bounds)
        try await Task.sleep(for: .milliseconds(150))
        let x = 8 + (rail.bounds.width - 16) / first.duration
        let dot = rail.convert(CGPoint(x: x, y: rail.bounds.midY), to: nil)
        let earlier = CGPoint(x: dot.x - (rail.bounds.width - 16) / first.duration * 0.3, y: dot.y)
        try await mouse(previewWindow, type: .leftMouseDown, at: dot)
        try await mouse(previewWindow, type: .leftMouseDragged, at: earlier)
        try await mouse(previewWindow, type: .leftMouseUp, at: earlier)
        try require(editor.selectedTextKeyID == selected && abs((editor.selectedText?.keyframes.first { $0.id == selected }?.time ?? 0) - 0.7) < 0.04, "Dragging the selected dot retimes it")
        slider.scrollToVisible(slider.bounds)
        try await Task.sleep(for: .milliseconds(150))
        let left = slider.convert(CGPoint(x: slider.bounds.width * 0.72, y: slider.bounds.midY), to: nil)
        let right = slider.convert(CGPoint(x: slider.bounds.width * 0.87, y: slider.bounds.midY), to: nil)
        try await mouse(previewWindow, type: .leftMouseDown, at: left)
        try await mouse(previewWindow, type: .leftMouseDragged, at: right)
        try require((editor.textPoseDraft?.x ?? 0) > 0.8, "Appearance slider updates preview draft before release")
        try await mouse(previewWindow, type: .leftMouseUp, at: right)
        try require((editor.selectedText?.keyframes.first { $0.id == selected }?.pose.x ?? 0) > 0.8 && editor.textPoseDraft == nil,
                    "Appearance slider commits to the selected dot")
        guard let title = editor.selectedText, let startKey = title.keyframes.first, let endKey = title.keyframes.last else {
            throw ProjectError.invalid("Missing text endpoints")
        }
        let beforePreset = editor.project
        animation.emphasis = .pulse
        editor.setTextClipAnimation(animation, label: "Text emphasis")
        try require(editor.selectedText?.clipAnimation?.emphasis == .pulse && editor.selectedTextKeyID == selected,
                    "Clip animation does not move the selected dot")
        editor.changeTextEasing(arrive: false, curve: .linear)
        editor.changeTextEasing(arrive: true, curve: .exponential)
        let edited = editor.selectedText?.keyframes.first(where: { $0.id == selected })
        try require(edited?.arrive == .exponential && edited?.depart == .linear, "Editing Arrive leaves Depart independent")
        editor.undo()
        editor.undo()
        editor.undo()
        try require(editor.project == beforePreset, "Undo restores clip animation and motion curves")
        editor.selectTextFrame(title, key: startKey)
        for (frame, inset) in [(endKey, rail.bounds.width - 8), (startKey, 8.0)] {
            rail.scrollToVisible(rail.bounds)
            try await Task.sleep(for: .milliseconds(150))
            let point = rail.convert(CGPoint(x: inset, y: rail.bounds.midY), to: nil)
            try await mouse(previewWindow, type: .leftMouseDown, at: point)
            try await mouse(previewWindow, type: .leftMouseUp, at: point)
            try require(editor.selectedTextKeyID == frame.id && editor.inspectingTextFrame && overlay.displayedImage != nil &&
                        abs(editor.playhead - (title.start + frame.time)) < 0.002, "One click selects and displays the paused endpoint")
        }
        editor.togglePlayback()
        try await Task.sleep(for: .milliseconds(100))
        let playingFrom = editor.player.currentTime().seconds
        editor.updateText(first.id, \.text, "Live text", label: "Edit during playback")
        try await Task.sleep(for: .milliseconds(200))
        try require(editor.player.currentItem === baseItem && editor.player.rate > 0 && editor.player.currentTime().seconds > playingFrom,
                    "Editing a title does not interrupt the playing movie")
        editor.togglePlayback()
        editor.resetTextAppearance(first.id)
        guard let reset = editor.selectedText, let center = reset.keyframes.first else { throw ProjectError.invalid("Reset lost the title") }
        try require(reset.keyframes.map(\.time) == [0, reset.duration] && reset.keyframes.allSatisfy { $0.pose == TextPose() } &&
                    editor.selectedTextKeyID == center.id && center.enter == .none && center.exit == .none && reset.text == "Live text",
                    "Reset preserves wording and selects Start with two identical endpoints")
    }

    static func run(_ editor: EditorStore) async {
        guard !started else { return }
        started = true
        let directory = Self.directory
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let source = directory.appendingPathComponent("Original-\(UUID().uuidString).mov")
            try await DemoMedia.create(at: source)
            await editor.importURLs([source])
            guard let media = editor.project.media.last else { throw ProjectError.invalid("Import did not add media") }
            editor.add(media)
            if ProcessInfo.processInfo.environment["CUTROOM_SMOKE_INSPECTOR_VOLUME_ONLY"] == "1" {
                let audioURL = directory.appendingPathComponent("Inspector-audio-\(UUID().uuidString).wav")
                guard let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1),
                      let samples = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 264600) else {
                    throw ProjectError.invalid("Cannot create inspector audio fixture")
                }
                samples.frameLength = samples.frameCapacity
                do {
                    let file = try AVAudioFile(forWriting: audioURL, settings: format.settings)
                    try file.write(from: samples)
                }
                await editor.importURLs([audioURL])
                guard let audio = editor.project.media.last, audio.kind == .audio else {
                    throw ProjectError.invalid("Inspector audio import failed")
                }
                editor.edit("Inspector audio fixture") { $0.audio = [AudioClip(mediaID: audio.id, sourceOut: audio.duration)] }
                try await ready(editor)
                guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }) else {
                    throw ProjectError.invalid("Inspector volume smoke window missing")
                }
                window.setContentSize(NSSize(width: 1440, height: 900))
                try await musicInspectorRangeChecks(editor, window: window)
                print("NATIVE SMOKE PASS: inspector volume endpoint and line dragging")
                fflush(stdout)
                exit(0)
            }
            if ProcessInfo.processInfo.environment["CUTROOM_SMOKE_FRAMING_PLAYBACK_ONLY"] == "1" {
                try await ready(editor)
                guard let clip = editor.selectedClip else { throw ProjectError.invalid("Video playback fixture missing") }
                editor.openFramingEditor()
                try require(editor.setFramingKeyframe(clip.id, time: clip.sourceOut, transform: FramingTransform(zoom: 2)) != nil,
                            "Video framing playback fixture has an animated end")
                try await Task.sleep(for: .milliseconds(700))
                try await framingPlaybackChecks(editor, checkSource: true)
                editor.showFramingEditor = false
                print("NATIVE SMOKE PASS: video framing playback")
                fflush(stdout)
                exit(0)
            }
            if ProcessInfo.processInfo.environment["CUTROOM_SMOKE_MOVEMENT_ONLY"] == "1" {
                try await ready(editor)
                try await timelineMovementChecks(editor)
                print("NATIVE SMOKE PASS: Art and Audio body movement, volume gestures, undo/redo")
                fflush(stdout)
                exit(0)
            }
            if ProcessInfo.processInfo.environment["CUTROOM_SMOKE_MEDIA_ONLY"] == "1" {
                try await mediaRemovalChecks(editor, media: media)
                fflush(stdout)
                exit(0)
            }
            if ProcessInfo.processInfo.environment["CUTROOM_SMOKE_FRAMING_ONLY"] != "1" {
                try await ready(editor)
                try await timedTextChecks(editor)
                if ProcessInfo.processInfo.environment["CUTROOM_SMOKE_TEXT_ONLY"] == "1" {
                    print("NATIVE SMOKE PASS: focused text track checks")
                    fflush(stdout)
                    exit(0)
                }
            }
            if ProcessInfo.processInfo.environment["CUTROOM_SMOKE_FRAMING_ONLY"] == "1" {
                try await ready(editor)
                try await framingChecks(editor)
                print("NATIVE SMOKE PASS: focused framing checks")
                fflush(stdout)
                exit(0)
            }
            try await insertionChecks(editor, media: media)
            try await directImportChecks(editor, video: media)
            editor.updateClip(\.title, "FIRST LIGHT", label: "Smoke title")
            editor.edit("Smoke name") { $0.name = "First light" }
            try await ready(editor)
            let duration = editor.project.duration
            editor.seek(2)
            editor.split()
            try require(editor.project.clips.count == 2, "Split creates two clips")
            try require(abs(editor.project.duration - duration) < 0.01, "Split preserves duration")
            editor.undo()
            try require(editor.project.clips.count == 1, "Undo restores original clip")
            editor.redo()
            try require(editor.project.clips.count == 2, "Redo restores split")
            let firstClip = editor.project.clips[0]
            let secondClip = editor.project.clips[1]
            editor.selectClip(firstClip.id)
            let beforeFirst = editor.selectAdjacentClip(.previous)
            try require(!beforeFirst && editor.selectedClipID == firstClip.id, "Previous clip stops at the beginning")
            let movedNext = editor.selectAdjacentClip(.next)
            try require(movedNext && editor.selectedClipID == secondClip.id &&
                        abs(editor.playhead - editor.project.start(of: secondClip.id)) < 0.001,
                        "Next clip selects its neighbor and moves the playhead")
            let afterLast = editor.selectAdjacentClip(.next)
            try require(!afterLast && editor.selectedClipID == secondClip.id, "Next clip stops at the end")
            let movedPrevious = editor.selectAdjacentClip(.previous)
            try require(movedPrevious && editor.selectedClipID == firstClip.id, "Previous clip selects its neighbor")
            editor.selectClip(editor.project.clips[1].id)
            editor.updateClip(\.look, .cool, label: "Smoke look")
            editor.updateClip(\.title, "THE LONG WAY HOME", label: "Smoke second title")
            editor.duplicate()
            try require(editor.project.clips.count == 3, "Duplicate adds a clip")
            editor.moveSelection(-1)
            editor.deleteSelection()
            try require(editor.project.clips.count == 2, "Delete removes selected clip")
            editor.undo()
            try require(editor.project.clips.count == 3, "Undo restores deleted clip")
            let beforeTransitions = editor.project.duration
            let firstID = editor.project.clips[0].id
            editor.selectBoundary(after: firstID)
            editor.setTransition(.dissolve)
            try require(abs(editor.project.duration - (beforeTransitions - 0.5)) < 0.001, "Adding a transition shortens the timeline")
            editor.undo()
            try require(editor.project.transitions.isEmpty, "Undo removes transition")
            editor.redo()
            editor.updateTransition(\.durationFrames, 18, label: "Transition duration")
            editor.setTransition(.dipWhite)
            try require(editor.selectedTransition?.style == .dipWhite, "Replace transition style")
            editor.undo()
            try require(editor.selectedTransition?.style == .dissolve, "Undo restores previous style")
            editor.setTransition(nil)
            try require(editor.project.transitions.isEmpty, "Remove transition")
            editor.undo()
            editor.selectBoundary(after: editor.project.clips[1].id)
            editor.setTransition(.dipBlack)
            try require(editor.project.transitions.count == 2, "Consecutive transitions")
            editor.selectClip(firstID)
            editor.updateClip(\.volume, 2, label: "Boost source")
            try require(editor.selectedClip?.volume == 2, "Source boost")
            editor.updateClip(\.volume, 0, label: "Mute source")
            try require(editor.selectedClip?.volume == 0, "Source mute")
            editor.updateClip(\.volume, 0.5, label: "Soften source")
            editor.setVolumePoint(time: 0.5, gain: 0.3)
            try require(editor.selectedClip?.volumePoints?.count == 3, "Video volume automation")
            editor.updateClip(\.fadeIn, 0.4, label: "Opening fade")
            editor.selectClip(editor.project.clips.last!.id)
            editor.updateClip(\.fadeOut, 0.4, label: "Closing fade")
            let toneURL = directory.appendingPathComponent("Music-\(UUID().uuidString).wav")
            let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
            let samples = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 264600)!
            samples.frameLength = 264600
            for index in 0..<264600 { samples.floatChannelData![0][index] = Float(sin(Double(index) * 220 * 2 * .pi / 44100) * 0.05) }
            do { let file = try AVAudioFile(forWriting: toneURL, settings: format.settings); try file.write(from: samples) }
            await editor.importURLs([toneURL])
            try await videoAsAudioChecks(editor, video: media, music: editor.project.media.last!)
            editor.seek(0)
            editor.add(editor.project.media.last!)
            guard let pointID = editor.setVolumePoint(time: 2, gain: 0.2) else { throw ProjectError.invalid("Point insertion failed") }
            editor.setVolumePoint(time: 4, gain: 1.5)
            try require(editor.selectedAudio?.volumePoints?.count == 4, "Point insertion seeds endpoints")
            editor.setVolumePoint(pointID, time: 3, gain: 0.1)
            try require(editor.selectedAudio?.volumePoints?.first(where: { $0.id == pointID })?.time == 3, "Move volume point")
            editor.removeVolumePoint(pointID)
            try require(editor.selectedAudio?.volumePoints?.count == 3, "Delete volume point")
            editor.undo()
            try require(editor.selectedAudio?.volumePoints?.count == 4, "Undo restores point")
            editor.redo()
            editor.undo()
            editor.seek(2.5)
            editor.split()
            try require(editor.project.audio.count == 2, "Split selected music")
            editor.undo()
            try require(editor.project.audio.count == 1, "Undo music split")
            let package = directory.appendingPathComponent("First light.cutroom")
            guard await editor.save(to: package) else { throw ProjectError.invalid(editor.error ?? "Save failed") }
            try await editor.loadProject(from: package)
            try require(editor.project.clips.count == 3 && !editor.dirty, "Saved project reopens")
            try require(editor.project.transitions.count == 2, "Transitions survive save/reopen")
            try require(editor.project.audio.first?.volumePoints?.count == 4, "Volume points survive save/reopen")
            try require(editor.project.clips.first?.fadeIn == 0.4 && editor.project.clips.last?.fadeOut == 0.4, "Opening and closing fades persist")
            editor.selectBoundary(after: editor.project.clips[0].id)
            try await ready(editor)
            guard let item = editor.player.currentItem else { throw ProjectError.invalid("Missing player item") }
            let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            item.add(output)
            editor.seek(1.35)
            editor.togglePlayback()
            try await Task.sleep(for: .milliseconds(350))
            try require(editor.player.rate > 0 && editor.playhead > 1.35, "Native playback advances through overlap")
            guard let buffer = output.copyPixelBuffer(forItemTime: editor.player.currentTime(), itemTimeForDisplay: nil) else {
                throw ProjectError.invalid("Preview did not produce a video frame")
            }
            let context = CIContext()
            let image = CIImage(cvPixelBuffer: buffer)
            guard let frame = context.createCGImage(image, from: image.extent) else { throw ProjectError.invalid("Cannot inspect preview frame") }
            try require(Set(frame.dataProvider!.data! as Data).count > 25, "Native preview has visible frame content")
            let preview = NSBitmapImageRep(cgImage: frame)
            try preview.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent("preview.png"))
            editor.togglePlayback()
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.width > 800 }) else {
                throw ProjectError.invalid("Editor window was not created")
            }
            window.setContentSize(NSSize(width: 1440, height: 900))
            try await Task.sleep(for: .milliseconds(250))
            try capture(window, to: directory.appendingPathComponent("desktop.png"))
            window.setContentSize(NSSize(width: 1000, height: 700))
            try await Task.sleep(for: .milliseconds(250))
            try capture(window, to: directory.appendingPathComponent("compact.png"))
            editor.selectAudio(editor.project.audio[0].id)
            window.setContentSize(NSSize(width: 1440, height: 900))
            try await Task.sleep(for: .milliseconds(250))
            try capture(window, to: directory.appendingPathComponent("music-desktop.png"))
            window.setContentSize(NSSize(width: 1000, height: 700))
            try await Task.sleep(for: .milliseconds(250))
            try capture(window, to: directory.appendingPathComponent("music-compact.png"))
            try await musicInspectorRangeChecks(editor, window: window)
            try await timelineMouseChecks(editor, window: window)
            try await timelineMovementChecks(editor)
            try await overlayChecks(editor, window: window)
            try await lyricChecks(editor, window: window)
            try await exportChecks(editor, window: window)
            try await previewLifecycleChecks(editor)
            try await fractionalTimingChecks(editor)
            try await framingChecks(editor)
            if let error = editor.error { throw ProjectError.invalid(error) }
            print("NATIVE SMOKE PASS: timeline mouse editing, transitions/overlays, music-only lyrics/edit/history/save/reopen/playback, fail-closed offline recognition, desktop/compact layouts, export dialog, compact export, cancellation and destination preservation. Automatic transcription accuracy requires separate permission-enabled testing.")
            print("Evidence: \(directory.path)")
            fflush(stdout)
            exit(0)
        } catch {
            print("NATIVE SMOKE FAIL: \(error.localizedDescription)")
            fflush(stdout)
            exit(1)
        }
    }

    private static func musicInspectorRangeChecks(_ editor: EditorStore, window: NSWindow) async throws {
        let original = editor.project
        var fixture = original
        fixture.clips = [Clip(mediaID: original.clips[0].mediaID, sourceOut: 3)]
        fixture.transitions = []
        fixture.audio[0].sourceIn = 1
        fixture.audio[0].sourceOut = 6
        fixture.audio[0].start = 1
        fixture.audio[0].volumePoints = [VolumePoint(time: 1, gain: 1), VolumePoint(time: 6, gain: 1)]
        editor.edit("Music inspector range fixture") { $0 = fixture }
        let music = fixture.audio[0]
        editor.selectAudio(music.id)
        try await ready(editor)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(window.contentView)
        window.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(250))
        guard let graph = inspectorEnvelopeViews[music.id], graph.window === window else {
            throw ProjectError.invalid("Music inspector graph probe missing")
        }
        graph.scrollToVisible(graph.bounds)
        try await Task.sleep(for: .milliseconds(250))
        try capture(window, to: directory.appendingPathComponent("music-inspector-before-click.png"))
        let frame = graph.convert(graph.bounds, to: nil)
        let position = CGPoint(x: frame.midX, y: frame.minY + 7 + (frame.height - 14) * 0.75)
        try await mouse(window, type: .leftMouseDown, at: position)
        try await mouse(window, type: .leftMouseUp, at: position)
        let added = editor.project.audio[0].volumePoints!.filter { point in
            !(music.volumePoints ?? []).contains(where: { $0.id == point.id })
        }
        try require(added.count == 1, "Inspector click adds one music point")
        try require(abs(added[0].time - 2) < 0.02, "Inspector midpoint maps to the visible music range, not the full source")
        try require(editor.project.audio[0].sourceOut == 6 && editor.project.audio[0].volumePoints?.last == music.volumePoints?.last,
                    "Inspector range does not trim the source or discard offscreen points")
        let edited = editor.project
        editor.undo()
        try require(editor.project == fixture, "Inspector point insertion has atomic undo")
        editor.redo()
        try require(editor.project == edited, "Inspector point insertion has exact redo")
        try capture(window, to: directory.appendingPathComponent("music-inspector-range.png"))
        editor.edit("Restore envelope before dragging") { $0 = fixture }
        try await ready(editor)
        try await Task.sleep(for: .milliseconds(250))
        let line = CGPoint(x: frame.midX, y: frame.minY + frame.height / 2)
        let raised = CGPoint(x: line.x, y: line.y + (frame.height - 14) / 4)
        try await mouse(window, type: .leftMouseDown, at: line)
        try await mouse(window, type: .leftMouseDragged, at: raised)
        try require(editor.project == fixture, "Inspector line previews until release")
        try await mouse(window, type: .leftMouseUp, at: raised)
        try require(editor.project.audio[0].volumePoints?.count == 2 &&
                    editor.project.audio[0].volumePoints!.allSatisfy { abs($0.gain - 1.5) < 0.02 },
                    "Inspector line drag shifts existing point levels without insertion")
        let shifted = editor.project
        editor.undo()
        try require(editor.project == fixture, "Inspector line drag has one undo")
        editor.redo()
        try require(editor.project == shifted, "Inspector line drag has exact redo")
        try await Task.sleep(for: .milliseconds(250))
        try await mouse(window, type: .leftMouseDown, at: raised)
        try await mouse(window, type: .leftMouseDragged, at: line)
        try await mouse(window, type: .leftMouseUp, at: line)
        try require(editor.project.audio[0].volumePoints?.count == 2 &&
                    editor.project.audio[0].volumePoints!.allSatisfy { abs($0.gain - 1) < 0.02 },
                    "Dragging the inspector line down lowers all point levels")
        editor.undo()
        try require(editor.project == shifted, "Consecutive line drags have separate undo entries")
        try await Task.sleep(for: .milliseconds(250))
        let endpoint = CGPoint(x: frame.maxX - 7, y: raised.y)
        try await mouse(window, type: .leftMouseDown, at: endpoint)
        try await mouse(window, type: .leftMouseUp, at: endpoint)
        try require(editor.project.audio[0].volumePoints?.count == 3 &&
                    editor.project.audio[0].volumePoints!.contains { abs($0.time - 3) < 0.01 },
                    "Clicking the visible end dot materializes its volume point")
        try require(editor.project.audio[0].sourceOut == 6 &&
                    editor.project.audio[0].volumePoints?.last == shifted.audio[0].volumePoints?.last,
                    "Visible end editing preserves the full source and offscreen endpoint")
        editor.undo()
        try require(editor.project == shifted, "End dot insertion has one undo")
        editor.edit("Restore music inspector fixture") { $0 = original }
        editor.selectAudio(original.audio[0].id)
        try await ready(editor)
        print("MUSIC INSPECTOR RANGE PASS: visible end dot, line dragging, mouse insertion with delayed/trimmed music; source and offscreen points preserved; undo/redo")
    }

    private static func timelineMovementChecks(_ editor: EditorStore) async throws {
        let original = editor.project
        let playbackOnly = ProcessInfo.processInfo.environment["CUTROOM_SMOKE_ELEMENT_PLAYBACK_ONLY"] == "1"
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32,
                                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                            isPlanar: false, colorSpaceName: .deviceRGB,
                                            bytesPerRow: 128, bitsPerPixel: 32) else {
            throw ProjectError.invalid("Cannot create Art movement fixture")
        }
        let picture = directory.appendingPathComponent("Movement-\(UUID().uuidString).\(playbackOnly ? "gif" : "png")")
        if playbackOnly {
            guard let destination = CGImageDestinationCreateWithURL(picture as CFURL, UTType.gif.identifier as CFString, 2, nil) else {
                throw ProjectError.invalid("Cannot create Art movement fixture")
            }
            for (color, delay) in [(NSColor(deviceRed: 1, green: 0, blue: 1, alpha: 1), 0.25),
                                   (NSColor(deviceRed: 0, green: 1, blue: 0, alpha: 1), 1.0)] {
                for y in 0..<32 {
                    for x in 0..<32 { bitmap.setColor(color, atX: x, y: y) }
                }
                guard let frame = bitmap.cgImage else { throw ProjectError.invalid("Cannot render Art movement fixture") }
                CGImageDestinationAddImage(destination, frame, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]] as CFDictionary)
            }
            guard CGImageDestinationFinalize(destination) else { throw ProjectError.invalid("Cannot encode Art movement fixture") }
        } else {
            for y in 0..<32 {
                for x in 0..<32 { bitmap.setColor(NSColor(deviceRed: 1, green: 0, blue: 1, alpha: 1), atX: x, y: y) }
            }
            guard let png = bitmap.representation(using: .png, properties: [:]) else {
                throw ProjectError.invalid("Cannot encode Art movement fixture")
            }
            try png.write(to: picture)
        }
        await editor.importArtURLs([picture], at: 1)
        guard var art = editor.selectedOverlay else { throw ProjectError.invalid("Art movement fixture missing") }
        art.clip.sourceOut = art.clip.sourceIn + 2
        let audioURL = directory.appendingPathComponent("Movement-\(UUID().uuidString).caf")
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 132_300),
              let samples = buffer.floatChannelData?[0] else {
            throw ProjectError.invalid("Cannot create Audio movement fixture")
        }
        buffer.frameLength = buffer.frameCapacity
        samples.update(repeating: 0, count: Int(buffer.frameLength))
        do {
            let file = try AVAudioFile(forWriting: audioURL, settings: format.settings)
            try file.write(from: buffer)
        }
        let music = MediaItem(name: "Movement audio", path: audioURL.path, duration: 3, kind: .audio)
        var audio = AudioClip(mediaID: music.id, sourceOut: 2)
        audio.start = 1
        audio.volume = 1
        audio.volumePoints = [VolumePoint(time: 0, gain: 1), VolumePoint(time: audio.sourceOut, gain: 1)]
        let text = TextClip(start: 1, duration: 2)
        editor.edit("Movement fixture") {
            $0.media.append(music)
            $0.overlays = [art]
            $0.audio = [audio]
            $0.textClips = [text]
            $0.lyrics = []
        }
        try await ready(editor)
        editor.selectOverlay(art.id)
        editor.elementInspectorTab = .specific
        try await Task.sleep(for: .milliseconds(150))
        try require(artContentFramingButton?.window == nil, "Content framing is not in the Specific tab")
        editor.elementInspectorTab = .animation
        for _ in 0..<50 where artContentFramingButton?.window == nil { try await Task.sleep(for: .milliseconds(50)) }
        guard let framingButton = artContentFramingButton, let inspectorWindow = framingButton.window else {
            throw ProjectError.invalid("Advanced content framing is missing from Animation")
        }
        framingButton.scrollToVisible(framingButton.bounds)
        try await Task.sleep(for: .milliseconds(150))
        let beforeFraming = editor.project
        let framingPoint = framingButton.convert(CGPoint(x: framingButton.bounds.midX, y: framingButton.bounds.midY), to: nil)
        try await mouse(inspectorWindow, type: .leftMouseDown, at: framingPoint)
        try await mouse(inspectorWindow, type: .leftMouseUp, at: framingPoint)
        try require(editor.showFramingEditor && editor.framingClip?.id == art.id,
                    "Advanced content framing opens the selected Art editor")
        if playbackOnly {
            guard let artEnd = editor.framingClip?.framingKeyframes?.last else { throw ProjectError.invalid("Art framing endpoints missing") }
            editor.setFramingKeyframe(art.id, id: artEnd.id, time: artEnd.time, transform: FramingTransform(zoom: 2))
            try await framingPlaybackChecks(editor, checkSource: true)
            editor.undo()
        }
        editor.showFramingEditor = false
        editor.undo()
        try require(editor.project == beforeFraming, "Opening content framing remains undoable")
        try await ready(editor)
        editor.selectText(text.id)
        editor.elementInspectorTab = .animation
        for _ in 0..<50 where textContentFramingButton?.window == nil { try await Task.sleep(for: .milliseconds(50)) }
        guard let textFramingButton = textContentFramingButton, let textWindow = textFramingButton.window else {
            throw ProjectError.invalid("Text content framing is missing from Animation")
        }
        textFramingButton.scrollToVisible(textFramingButton.bounds)
        try await Task.sleep(for: .milliseconds(150))
        let textPoint = textFramingButton.convert(CGPoint(x: textFramingButton.bounds.midX, y: textFramingButton.bounds.midY), to: nil)
        try await mouse(textWindow, type: .leftMouseDown, at: textPoint)
        try await mouse(textWindow, type: .leftMouseUp, at: textPoint)
        try require(editor.showFramingEditor && editor.framingClip?.id == text.id, "Text content framing opens its editor")
        guard let textEnd = editor.framingClip?.framingKeyframes?.last else { throw ProjectError.invalid("Text framing endpoints missing") }
        let edited = editor.setFramingKeyframe(text.id, id: textEnd.id, time: textEnd.time, transform: FramingTransform(zoom: 2))
        try require(edited != nil && editor.framingClip?.hasVisibleFramingChanges == true, "Text framing edit activates the indicator")
        if playbackOnly { try await framingPlaybackChecks(editor, checkEnd: true) }
        editor.undo()
        try require(editor.framingClip?.hasVisibleFramingChanges == false, "Undo clears the text framing indicator")
        editor.showFramingEditor = false
        editor.undo()
        try require(editor.project == beforeFraming, "Undo restores text framing")
        if playbackOnly {
            print("NATIVE SMOKE PASS: Art and Text framing playback")
            fflush(stdout)
            exit(0)
        }
        try await ready(editor)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 500),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.acceptsMouseMovedEvents = true
        let host = NSHostingView(rootView: TimelineView(editor: editor))
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer {
            window.close()
            editor.edit("Restore movement fixture") { $0 = original }
        }
        try await Task.sleep(for: .milliseconds(300))
        func findSurface(_ view: NSView) -> TimelineView.TimelineKeyboardShortcuts.Surface? {
            if let surface = view as? TimelineView.TimelineKeyboardShortcuts.Surface { return surface }
            for child in view.subviews {
                if let surface = findSurface(child) { return surface }
            }
            return nil
        }
        guard let surface = findSurface(host) else { throw ProjectError.invalid("Movement timeline surface missing") }
        func dragBody(_ selection: TimelineClipSelection, by delta: Double) async throws {
            try await Task.sleep(for: .milliseconds(150))
            guard let frame = surface.clipFrames[.clip(selection)] else {
                throw ProjectError.invalid("Movement clip rectangle missing")
            }
            let point = CGPoint(x: frame.midX, y: frame.minY + frame.height * 0.82)
            let local = CGPoint(x: point.x, y: surface.isFlipped ? point.y : surface.bounds.height - point.y)
            let start = surface.convert(local, to: nil)
            let end = CGPoint(x: start.x + delta, y: start.y)
            try await mouse(window, type: .leftMouseDown, at: start)
            try await mouse(window, type: .leftMouseDragged, at: end)
            try await mouse(window, type: .leftMouseUp, at: end)
        }
        func dragEdge(_ selection: TimelineClipSelection, leading: Bool, by delta: Double) async throws {
            editor.setTimelineSelection(selection)
            try await Task.sleep(for: .milliseconds(150))
            guard let frame = surface.clipFrames[.clip(selection)] else {
                throw ProjectError.invalid("Resize clip rectangle missing")
            }
            let point = CGPoint(x: leading ? frame.minX + 3 : frame.maxX - 3, y: frame.midY)
            let local = CGPoint(x: point.x, y: surface.isFlipped ? point.y : surface.bounds.height - point.y)
            let start = surface.convert(local, to: nil)
            let end = CGPoint(x: start.x + delta, y: start.y)
            window.resetCursorRects()
            try await mouse(window, type: .mouseMoved, at: start)
            try await mouse(window, type: .leftMouseDown, at: start)
            try await mouse(window, type: .leftMouseDragged, at: end)
            try await mouse(window, type: .leftMouseUp, at: end)
        }
        for selection in [TimelineClipSelection.overlay(art.id), .audio(audio.id), .text(text.id)] {
            let before = editor.project
            let playhead = editor.playhead
            try await dragBody(selection, by: 32)
            let after = editor.project
            guard let moved = editor.timelineClipRange(selection) else { throw ProjectError.invalid("Moved clip missing") }
            let movedStart = moved.lowerBound
            let oldStart = 1.0
            try require(abs(movedStart - oldStart - 32 / surface.pixelsPerSecond) < 0.001,
                        "Dragging \(selection) body right moves the clip")
            var expected = before
            if selection == .overlay(art.id) { expected.overlays[0].start = movedStart }
            else if selection == .audio(audio.id) { expected.audio[0].start = movedStart }
            else { expected.textClips[0].start = movedStart }
            try require(after == expected, "Body movement preserves other clips, source trims and settings")
            try require(editor.navigableTimelineSelection == selection &&
                        (selection == .text(text.id) || editor.playhead == playhead),
                        "Body movement selects the clip without seeking")
            editor.undo()
            try require(editor.project == before, "One undo restores body movement")
            editor.redo()
            try require(editor.project == after, "Redo restores body movement")
            try await dragBody(selection, by: -24)
            let leftStart = editor.timelineClipRange(selection)!.lowerBound
            try require(abs(leftStart - movedStart + 24 / surface.pixelsPerSecond) < 0.001,
                        "Dragging the body left moves the clip")
            try await dragBody(selection, by: -(leftStart + 0.25) * surface.pixelsPerSecond)
            let zeroStart = editor.timelineClipRange(selection)!.lowerBound
            try require(zeroStart == 0, "Body movement clamps at zero")
            let pastEnd = editor.project.duration + 0.5
            try await dragBody(selection, by: pastEnd * surface.pixelsPerSecond)
            let bounded = editor.timelineClipRange(selection)!
            try require(abs(bounded.upperBound - editor.project.duration) < 0.001,
                        "Body movement keeps the entire clip inside the movie")
            try await dragEdge(selection, leading: false, by: 100)
            try require(editor.timelineClipRange(selection)!.upperBound <= editor.project.duration + 1e-9,
                        "Edge expansion stops at the movie's end")
            editor.undo()
            let beforeResize = editor.project
            let originalRange = editor.timelineClipRange(selection)!
            try await dragEdge(selection, leading: false, by: -16)
            let resized = editor.timelineClipRange(selection)!
            try require(abs(resized.upperBound - originalRange.upperBound + 16 / surface.pixelsPerSecond) < 0.001 &&
                        resized.lowerBound == originalRange.lowerBound, "Right-edge drag shrinks without moving the clip")
            editor.undo()
            try require(editor.project == beforeResize, "Edge resizing is one undo step")
            try await dragEdge(selection, leading: false, by: 1000)
            let maximumEnd = selection == .audio(audio.id) ? min(3, editor.project.duration) : editor.project.duration
            try require(abs(editor.timelineClipRange(selection)!.upperBound - maximumEnd) < 0.001,
                        "Right-edge expansion respects video and source limits")
            editor.undo()
            try await dragEdge(selection, leading: true, by: 16)
            let leftTrimmed = editor.timelineClipRange(selection)!
            try require(abs(leftTrimmed.lowerBound - originalRange.lowerBound - 16 / surface.pixelsPerSecond) < 0.001 &&
                        leftTrimmed.upperBound == originalRange.upperBound, "Left-edge drag preserves the right edge")
            try await dragEdge(selection, leading: true, by: -1000)
            try require(editor.timelineClipRange(selection)!.lowerBound == 0, "Left-edge expansion stops at zero")
        }
        try await Task.sleep(for: .milliseconds(150))
        guard let graph = volumeViews[audio.id], graph.window === window else {
            throw ProjectError.invalid("Movement audio envelope probe missing")
        }
        let frame = graph.convert(graph.bounds, to: nil)
        let line = CGPoint(x: frame.midX, y: frame.midY)
        let beforeLine = editor.project.audio[0]
        try await mouse(window, type: .leftMouseDown, at: line)
        try await mouse(window, type: .leftMouseDragged, at: CGPoint(x: line.x + 32, y: line.y))
        try await mouse(window, type: .leftMouseUp, at: CGPoint(x: line.x + 32, y: line.y))
        try require(abs(editor.project.audio[0].start - beforeLine.start - 32 / surface.pixelsPerSecond) < 0.001 &&
                    editor.project.audio[0].volume == beforeLine.volume &&
                    editor.project.audio[0].volumePoints == beforeLine.volumePoints,
                    "Horizontal audio-line drag moves only the clip")
        let movedFrame = graph.convert(graph.bounds, to: nil)
        let movedLine = CGPoint(x: movedFrame.midX, y: movedFrame.midY)
        let beforeVolume = editor.project.audio[0]
        try await mouse(window, type: .leftMouseDown, at: movedLine)
        try await mouse(window, type: .leftMouseDragged, at: CGPoint(x: movedLine.x + 2, y: movedLine.y + 8))
        try await mouse(window, type: .leftMouseUp, at: CGPoint(x: movedLine.x + 2, y: movedLine.y + 8))
        try require(editor.project.audio[0].volume > beforeVolume.volume &&
                    editor.project.audio[0].start == beforeVolume.start,
                    "Vertical audio-line drag changes volume without moving the clip")
        editor.undo()
        try await Task.sleep(for: .milliseconds(150))
        let pointFrame = graph.convert(graph.bounds, to: nil)
        let point = CGPoint(x: pointFrame.minX + 6, y: pointFrame.midY)
        let beforePoint = editor.project.audio[0]
        try await mouse(window, type: .leftMouseDown, at: point)
        try await mouse(window, type: .leftMouseDragged, at: CGPoint(x: point.x + 16, y: point.y + 6))
        try await mouse(window, type: .leftMouseUp, at: CGPoint(x: point.x + 16, y: point.y + 6))
        try require(editor.project.audio[0].start == beforePoint.start &&
                    editor.project.audio[0].volumePoints?.first?.time != beforePoint.volumePoints?.first?.time &&
                    editor.project.audio[0].volumePoints?.first?.gain != beforePoint.volumePoints?.first?.gain,
                    "Volume-point drag edits time and gain without moving the clip")
        try require(editor.error == nil, "Movement checks produce no editor errors")
        print("TIMELINE MOVEMENT PASS: Art/Text/Audio bodies and resize edges, zero/video/source limits, undo/redo, volume and point editing")
    }

    private static func timelineMouseChecks(_ editor: EditorStore, window: NSWindow) async throws {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(window.contentView)
        window.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        let id = editor.project.clips.last!.id
        guard let view = volumeViews[id] else {
            throw ProjectError.invalid("Timeline volume frame probe missing")
        }
        let frame = view.convert(view.bounds, to: nil)
        try require(frame.width > 100 && frame.height < 80, "Timeline graph hit region")
        let start = CGPoint(x: frame.midX, y: frame.minY + 22)
        try await mouse(window, type: .leftMouseDown, at: start)
        try await mouse(window, type: .leftMouseDragged, at: CGPoint(x: start.x, y: start.y + 8))
        try await mouse(window, type: .leftMouseUp, at: CGPoint(x: start.x, y: start.y + 8))
        try require((editor.project.clips.last?.volume ?? 0) > 1.2, "Dragging video volume line changes gain (actual: \(editor.project.clips.last?.volume ?? -1), key window: \(window.isKeyWindow))")
        let point = CGPoint(x: frame.minX + frame.width * 0.25, y: frame.minY + 16)
        try await mouse(window, type: .leftMouseDown, at: point)
        try await mouse(window, type: .leftMouseUp, at: point)
        try await mouse(window, type: .leftMouseDown, at: point, clicks: 2)
        try await mouse(window, type: .leftMouseUp, at: point, clicks: 2)
        try require(editor.project.clips.last?.volumePoints?.count == 3, "Double-click on timeline adds a point")
        let added = editor.project.clips.last!.volumePoints!.sorted { $0.time < $1.time }[1]
        try await mouse(window, type: .leftMouseDown, at: point)
        try await mouse(window, type: .leftMouseDragged, at: CGPoint(x: point.x, y: point.y + 6))
        try await mouse(window, type: .leftMouseUp, at: CGPoint(x: point.x, y: point.y + 6))
        try require((editor.project.clips.last?.volumePoints?.first(where: { $0.id == added.id })?.gain ?? 0) > added.gain + 0.1, "Dragging a video point adjusts its level")
        let music = editor.project.audio[0]
        guard let musicView = volumeViews[music.id], let musicPoint = music.volumePoints?.first(where: { $0.time == 3 }) else {
            throw ProjectError.invalid("Music point test fixture missing")
        }
        musicView.scrollToVisible(musicView.bounds)
        try await Task.sleep(for: .milliseconds(300))
        let musicFrame = musicView.convert(musicView.bounds, to: nil)
        let musicPosition = CGPoint(x: musicFrame.minX + 6 + (musicPoint.time - music.sourceIn) / music.duration * (musicFrame.width - 12),
                                    y: musicFrame.minY + 6 + music.volume * musicPoint.gain / 2 * (musicFrame.height - 12))
        try await mouse(window, type: .leftMouseDown, at: musicPosition)
        try await mouse(window, type: .leftMouseDragged, at: CGPoint(x: musicPosition.x, y: musicPosition.y + 8))
        try await mouse(window, type: .leftMouseUp, at: CGPoint(x: musicPosition.x, y: musicPosition.y + 8))
        try require((editor.project.audio[0].volumePoints?.first(where: { $0.id == musicPoint.id })?.gain ?? 0) > musicPoint.gain + 0.1, "Dragging a music point adjusts its level")
        try require(editor.project.audio[0].start == music.start, "Point dragging does not move the music clip")
        try capture(window, to: directory.appendingPathComponent("timeline-mouse.png"))
        let visibleWindows = Set(NSApp.windows.filter(\.isVisible).map(\.windowNumber))
        let header = CGPoint(x: musicFrame.midX, y: musicFrame.maxY + 13)
        try await mouse(window, type: .leftMouseDown, at: header)
        try await mouse(window, type: .leftMouseUp, at: header)
        try await mouse(window, type: .leftMouseDown, at: header, clicks: 2)
        try await mouse(window, type: .leftMouseUp, at: header, clicks: 2)
        guard let popover = NSApp.windows.first(where: { $0.isVisible && !visibleWindows.contains($0.windowNumber) && $0.frame.width > 250 }) else {
            throw ProjectError.invalid("Double-click on clip header did not open settings")
        }
        try capture(popover, to: directory.appendingPathComponent("clip-settings.png"))
    }

    private static func overlayChecks(_ editor: EditorStore, window: NSWindow) async throws {
        let outside = CGPoint(x: 350, y: window.contentView!.bounds.height - 100)
        try await mouse(window, type: .leftMouseDown, at: outside)
        try await mouse(window, type: .leftMouseUp, at: outside)
        editor.seek(0.75)
        editor.addOverlay(editor.project.media.first(where: { $0.kind == .video })!)
        guard let id = editor.selectedOverlayID else { throw ProjectError.invalid("Overlay not selected after insertion") }
        editor.updateOverlay(\.clip.sourceOut, 3, label: "Overlay trim")
        editor.updateOverlay(\.clip.speed, 1.5, label: "Overlay speed")
        editor.updateOverlay(\.clip.look, .warm, label: "Overlay look")
        editor.updateOverlay(\.opacity, 0.8, label: "Overlay opacity")
        editor.updateOverlay(\.clip.fadeIn, 0.3, label: "Overlay fade")
        editor.setOverlayPreset(.left)
        try require(editor.selectedOverlay?.split == .left, "Split-screen preset")
        editor.setOverlayPreset(.topRight)
        editor.duplicate()
        let duplicateID = editor.selectedOverlayID
        editor.moveOverlay(-1)
        try require(editor.project.overlays.first?.id == duplicateID, "Overlay layer order")
        editor.deleteSelection()
        editor.selectOverlay(id)
        editor.seek(1.5)
        editor.split()
        try require(editor.project.overlays.count == 2 && editor.project.overlays[1].start == 1.5, "Overlay split")
        try require(abs(editor.project.overlays[1].clip.sourceIn - 1.125) < 0.001, "Overlay split respects speed")
        editor.undo()
        try require(editor.project.overlays.count == 1, "Undo overlay split")
        try await ready(editor)
        window.setContentSize(NSSize(width: 1440, height: 900))
        try await Task.sleep(for: .milliseconds(250))
        guard let view = volumeViews[id] else { throw ProjectError.invalid("Overlay timeline probe missing") }
        let frame = view.convert(view.bounds, to: nil)
        let point = CGPoint(x: frame.midX, y: frame.minY + 18)
        try await mouse(window, type: .leftMouseDown, at: point)
        try await mouse(window, type: .leftMouseUp, at: point)
        try await mouse(window, type: .leftMouseDown, at: point, clicks: 2)
        try await mouse(window, type: .leftMouseUp, at: point, clicks: 2)
        try require(editor.selectedOverlay?.clip.volumePoints?.count == 3, "Overlay timeline point insertion")
        let header = CGPoint(x: frame.midX, y: frame.maxY + 13)
        try await mouse(window, type: .leftMouseDown, at: header)
        try await mouse(window, type: .leftMouseDragged, at: CGPoint(x: header.x + 20, y: header.y))
        try await mouse(window, type: .leftMouseUp, at: CGPoint(x: header.x + 20, y: header.y))
        try require((editor.selectedOverlay?.start ?? 0) > 1, "Drag moves overlay without changing its source trim")
        try require(editor.selectedOverlay?.clip.sourceIn == 0, "Overlay move preserves trim")
        let saved = editor.project.overlays
        let package = directory.appendingPathComponent("Layered film.cutroom")
        guard await editor.save(to: package) else { throw ProjectError.invalid(editor.error ?? "Overlay save failed") }
        try await editor.loadProject(from: package)
        try require(editor.project.overlays == saved, "Overlay settings and volume points survive portable save/reopen")
        editor.selectOverlay(id)
        try await ready(editor)
        guard let item = editor.player.currentItem else { throw ProjectError.invalid("Overlay preview missing") }
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        item.add(output)
        editor.seek(1.5)
        editor.togglePlayback()
        try await Task.sleep(for: .milliseconds(350))
        guard let buffer = output.copyPixelBuffer(forItemTime: editor.player.currentTime(), itemTimeForDisplay: nil) else {
            throw ProjectError.invalid("Overlay playback produced no frame")
        }
        let image = CIImage(cvPixelBuffer: buffer)
        guard let rendered = CIContext().createCGImage(image, from: image.extent) else { throw ProjectError.invalid("Overlay frame unavailable") }
        try require(Set(rendered.dataProvider!.data! as Data).count > 25, "Overlay playback has visible pixels")
        try NSBitmapImageRep(cgImage: rendered).representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent("overlay-preview.png"))
        editor.togglePlayback()
        try capture(window, to: directory.appendingPathComponent("overlay-desktop.png"))
        window.setContentSize(NSSize(width: 1000, height: 700))
        try await Task.sleep(for: .milliseconds(250))
        try capture(window, to: directory.appendingPathComponent("overlay-compact.png"))
    }

    private static func lyricChecks(_ editor: EditorStore, window: NSWindow) async throws {
        editor.edit("Music-only lyric fixture") { project in
            project.clips = []
            project.overlays = []
            project.audio[0].start = 0
        }
        let music = editor.project.audio[0]
        editor.selectAudio(music.id)
        let cues = try LyricText.parseLRC("[00:00.40]A new morning\n[00:02.00]An original test song\n[00:04.50]", duration: music.duration)
        editor.setLyrics(cues, for: music.id)
        try require(editor.project.duration == music.duration, "Music-only duration")
        var changed = cues[0]
        changed.text = "A quiet morning"
        editor.updateLyricCue(changed, for: music.id)
        try require(editor.project.lyrics[0].cues[0].text == changed.text, "Lyric text editing")
        editor.undo()
        try require(editor.project.lyrics[0].cues[0].text == cues[0].text, "Undo lyric text")
        editor.redo()
        try await ready(editor)
        guard let source = editor.project.lyricSources.first(where: { $0.clipID == music.id }) else { throw ProjectError.invalid("Lyric source missing") }
        if !OfflineLyricTranscriber.supports("zz-ZZ") {
            do {
                _ = try await OfflineLyricTranscriber().transcribe(url: URL(fileURLWithPath: editor.media(music.mediaID)!.path), source: source, language: "zz-ZZ") { _ in }
                throw ProjectError.invalid("Unsupported offline model should have been rejected")
            } catch let error as ProjectError {
                try require(error.localizedDescription.contains("No installed on-device"), "No server fallback for unsupported language")
            }
        }
        let package = directory.appendingPathComponent("Lyric film.cutroom")
        guard await editor.save(to: package) else { throw ProjectError.invalid(editor.error ?? "Lyric save failed") }
        try await editor.loadProject(from: package)
        try require(editor.project.lyrics.first?.cues.first?.text == changed.text, "Lyrics survive portable save/reopen")
        editor.selectAudio(music.id)
        try await ready(editor)
        guard let item = editor.player.currentItem else { throw ProjectError.invalid("Music-only player missing") }
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        item.add(output)
        editor.seek(0.8)
        editor.togglePlayback()
        try await Task.sleep(for: .milliseconds(350))
        try require(editor.player.rate > 0, "Music-only playback advances")
        guard let buffer = output.copyPixelBuffer(forItemTime: editor.player.currentTime(), itemTimeForDisplay: nil) else { throw ProjectError.invalid("Music-only playback produced no frame") }
        let image = CIImage(cvPixelBuffer: buffer)
        guard let overlay = textPreviewOverlay?.displayedImage else { throw ProjectError.invalid("No timed lyric overlay in the playing viewer") }
        let overlayImage = CIImage(cgImage: overlay)
        let scaled = overlayImage.transformed(by: CGAffineTransform(scaleX: image.extent.width / overlayImage.extent.width, y: image.extent.height / overlayImage.extent.height))
        guard let frame = CIContext().createCGImage(scaled.composited(over: image), from: image.extent) else { throw ProjectError.invalid("Cannot inspect lyric preview") }
        try require(Set(frame.dataProvider!.data! as Data).count > 25, "Music-only preview has visible lyric pixels")
        try NSBitmapImageRep(cgImage: frame).representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent("lyrics-preview.png"))
        editor.togglePlayback()
        editor.openLyrics(for: music.id)
        window.setContentSize(NSSize(width: 1440, height: 900))
        try await Task.sleep(for: .milliseconds(250))
        try require(!window.sheets.isEmpty, "Lyrics editor sheet opens")
        if let sheet = window.sheets.first { try capture(sheet, to: directory.appendingPathComponent("lyrics-editor.png")) }
        editor.lyricEditorID = nil
        try await Task.sleep(for: .milliseconds(250))
        try capture(window, to: directory.appendingPathComponent("lyrics-desktop.png"))
        window.setContentSize(NSSize(width: 1000, height: 700))
        try await Task.sleep(for: .milliseconds(250))
        try capture(window, to: directory.appendingPathComponent("lyrics-compact.png"))
    }

    private static func exportChecks(_ editor: EditorStore, window: NSWindow) async throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let original = try encoder.encode(editor.project)
        editor.exportMovie()
        try await Task.sleep(for: .milliseconds(300))
        try require(editor.showExportSettings && !window.sheets.isEmpty, "Export settings opens at minimum editor size")
        if let sheet = window.sheets.first { try capture(sheet, to: directory.appendingPathComponent("export-settings.png")) }
        editor.exportSettings = ExportPreset.whatsapp.settings
        editor.exportSettings.aspect = .portrait
        try await Task.sleep(for: .milliseconds(100))
        if let sheet = window.sheets.first { try capture(sheet, to: directory.appendingPathComponent("export-compact.png")) }
        editor.chooseExportDestination()
        try await Task.sleep(for: .milliseconds(400))
        guard let savePanel = NSApp.windows.compactMap({ $0 as? NSSavePanel }).first(where: \.isVisible) else {
            throw ProjectError.invalid("Export destination panel did not open")
        }
        try require(savePanel.allowedContentTypes == [.mpeg4Movie], "Save panel matches selected container")
        try require(savePanel.nameFieldStringValue.hasSuffix(".mp4"), "Save panel uses selected extension")
        savePanel.cancel(nil)
        try await Task.sleep(for: .milliseconds(200))
        let destination = directory.appendingPathComponent("compact-export.mp4")
        editor.startExport(to: destination, settings: editor.exportSettings, reveal: false)
        try require(editor.locked, "Export locks timeline editing")
        try await exportFinished(editor)
        let asset = AVURLAsset(url: destination)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard let track = tracks.first else { throw ProjectError.invalid("Exported video missing") }
        let size = try await track.load(.naturalSize)
        try require(size == CGSize(width: 480, height: 854), "Compact portrait export uses selected dimensions")
        let audio = try await asset.loadTracks(withMediaType: .audio)
        try require(audio.count == 1, "Music-only export includes audio")
        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let frame = try await generator.image(at: CMTime(seconds: 0.8, preferredTimescale: 600)).image
        try require(Set(frame.dataProvider!.data! as Data).count > 25, "Music-only export includes lyrics")
        try NSBitmapImageRep(cgImage: frame).representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent("export-preview.png"))
        let saved = try Data(contentsOf: destination)
        editor.startExport(to: destination, settings: ExportPreset.ultraHD.settings, reveal: false)
        for _ in 0..<200 {
            if (editor.exportProgress ?? 0) > 0 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        try require(editor.exportProgress != nil, "Long export remains active for cancellation check")
        editor.cancelExport()
        try await exportFinished(editor)
        try require(editor.notice == "Export cancelled", "Cancellation reports its outcome")
        try require(try Data(contentsOf: destination) == saved, "Cancellation preserves existing destination")
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.hasPrefix(".cutroom-export-") }
        try require(leftovers.isEmpty, "Temporary export files are removed")
        try require(try encoder.encode(editor.project) == original, "Export leaves saved project settings unchanged")
    }

    private static func exportFinished(_ editor: EditorStore) async throws {
        for _ in 0..<600 {
            if let error = editor.error { throw ProjectError.invalid(error) }
            if editor.exportProgress == nil { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        editor.cancelExport()
        throw ProjectError.invalid("Export timed out")
    }

    private static func mouse(_ window: NSWindow, type: NSEvent.EventType, at location: CGPoint, clicks: Int = 1) async throws {
        guard let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: clicks, pressure: 1) else {
            throw ProjectError.invalid("Cannot create mouse event")
        }
        NSApp.postEvent(event, atStart: false)
        try await Task.sleep(for: .milliseconds(100))
    }

    private static func require(_ condition: Bool, _ message: String) throws {
        if !condition { throw ProjectError.invalid(message) }
    }

    private static func ready(_ editor: EditorStore) async throws {
        for _ in 0..<200 {
            if let error = editor.error { throw ProjectError.invalid(error) }
            if !editor.isBuilding && editor.player.currentItem?.status == .readyToPlay { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw ProjectError.invalid("Timed out waiting for preview readiness")
    }

    private static func capture(_ window: NSWindow, to url: URL) throws {
        guard let view = window.contentView,
              let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            throw ProjectError.invalid("Cannot capture native window")
        }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            throw ProjectError.invalid("Cannot encode window capture")
        }
        try data.write(to: url)
    }
}