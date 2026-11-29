import AppKit
import AVFoundation
import CoreImage
import CutRoomCore

@MainActor
enum NativeSmoke {
    static var started = false
    static var volumeViews: [UUID: NSView] = [:]
    static var inspectorEnvelopeViews: [UUID: NSView] = [:]
    static var directory: URL {
        if let path = ProcessInfo.processInfo.environment["CUTROOM_SMOKE_DIRECTORY"] {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".build/NativeSmoke")
    }

    private static func insertionChecks(_ editor: EditorStore, media: MediaItem) async throws {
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

    private static func videoAsAudioChecks(_ editor: EditorStore, video: MediaItem, music: MediaItem) async throws {
        let original = editor.project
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
            try await insertionChecks(editor, media: media)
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
            try await overlayChecks(editor, window: window)
            try await lyricChecks(editor, window: window)
            try await exportChecks(editor, window: window)
            try await previewLifecycleChecks(editor)
            try await fractionalTimingChecks(editor)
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
        editor.edit("Restore music inspector fixture") { $0 = original }
        editor.selectAudio(original.audio[0].id)
        try await ready(editor)
        print("MUSIC INSPECTOR RANGE PASS: mouse insertion uses visible range with delayed/trimmed music; source and offscreen points preserved; undo/redo")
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
        guard let frame = CIContext().createCGImage(image, from: image.extent) else { throw ProjectError.invalid("Cannot inspect lyric preview") }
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