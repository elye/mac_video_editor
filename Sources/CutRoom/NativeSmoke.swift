import AppKit
import AVFoundation
import CoreImage
import CutRoomCore

@MainActor
enum NativeSmoke {
    static var started = false
    static var directory: URL {
        if let path = ProcessInfo.processInfo.environment["CUTROOM_SMOKE_DIRECTORY"] {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".build/NativeSmoke")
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
            if let error = editor.error { throw ProjectError.invalid(error) }
            print("NATIVE SMOKE PASS: import, split, source volume/mute, opening/closing fades, music points add/move/delete/history/persistence, transitions, overlap playback, nonblank preview, 1440x900 and 1000x700 snapshots")
            print("Evidence: \(directory.path)")
            fflush(stdout)
            exit(0)
        } catch {
            print("NATIVE SMOKE FAIL: \(error.localizedDescription)")
            fflush(stdout)
            exit(1)
        }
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