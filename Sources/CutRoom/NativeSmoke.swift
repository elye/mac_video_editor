import AppKit
import AVFoundation
import CoreImage
import CutRoomCore

@MainActor
enum NativeSmoke {
    static var started = false
    static var volumeViews: [UUID: NSView] = [:]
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
            try await timelineMouseChecks(editor, window: window)
            try await overlayChecks(editor, window: window)
            try await lyricChecks(editor, window: window)
            try await exportChecks(editor, window: window)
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