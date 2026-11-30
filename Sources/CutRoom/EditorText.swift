import Foundation
import CutRoomCore

extension EditorStore {
    func addText() {
        guard !locked else { return }
        let start = sourceName == nil ? min(playhead, project.duration) : 0
        if !project.clips.isEmpty && start >= project.duration {
            error = "Move the playhead before the end of the video to add text."
            return
        }
        let clip = TextClip(start: start, duration: project.clips.isEmpty ? 3 : min(3, project.duration - start))
        if atomicEdit("Add text", { $0.textClips.append(clip) }) { selectText(clip.id) }
    }

    func selectText(_ id: UUID) {
        guard let clip = project.textClips.first(where: { $0.id == id }) else { return }
        selectedClipID = nil
        selectedOverlayID = nil
        selectedAudioID = nil
        selectedBoundaryFrom = nil
        selectedTextID = id
        let visibleEnd = min(project.duration, clip.start + clip.duration)
        let position = min(project.duration, (clip.start + visibleEnd) / 2)
        if sourceName != nil { playhead = position; rebuild() }
        else { seek(position) }
    }

    func updateText<Value>(_ id: UUID, _ key: WritableKeyPath<TextClip, Value>, _ value: Value, label: String) {
        edit(label) { project in
            guard let index = project.textClips.firstIndex(where: { $0.id == id }) else { return }
            project.textClips[index][keyPath: key] = value
        }
    }

    func moveText(_ id: UUID, to start: Double) {
        if atomicEdit("Move text", { project in
            guard let index = project.textClips.firstIndex(where: { $0.id == id }) else { throw ProjectError.invalid("Text clip no longer exists.") }
            project.textClips[index].start = start
        }) { selectText(id) }
    }
}
