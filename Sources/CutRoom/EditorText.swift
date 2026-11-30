import Foundation
import CutRoomCore

extension EditorStore {
    func addText() { addText(at: playhead) }

    func addText(at time: Double) {
        guard !locked else { return }
        guard sourceName == nil else {
            error = "Return to the timeline and place the playhead where the text should start."
            return
        }
        let start = max(0, time)
        if !project.clips.isEmpty && start >= project.duration {
            error = "Choose a time before the end of the video to add text."
            return
        }
        let clip = TextClip(start: start, duration: project.clips.isEmpty ? 3 : min(3, project.duration - start))
        if atomicEdit("Add text", { $0.textClips.append(clip) }) { selectText(clip.id, at: start) }
    }

    func selectText(_ id: UUID, at time: Double? = nil) {
        guard let clip = project.textClips.first(where: { $0.id == id }) else { return }
        selectedClipID = nil
        selectedOverlayID = nil
        selectedAudioID = nil
        selectedBoundaryFrom = nil
        selectedTextKeyID = nil
        selectedTextID = id
        let visibleEnd = min(project.duration, clip.start + clip.duration)
        let position = time ?? min(project.duration, (clip.start + visibleEnd) / 2)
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

    func resizeText(_ id: UUID, duration: Double) {
        atomicEdit("Text duration") { project in
            guard let i = project.textClips.firstIndex(where: { $0.id == id }) else { throw ProjectError.invalid("Text clip no longer exists.") }
            try project.textClips[i].resize(to: duration)
        }
    }

    func duplicateText(_ id: UUID) {
        guard var copy = project.textClips.first(where: { $0.id == id }) else { return }
        copy.id = UUID()
        if atomicEdit("Duplicate text", { $0.textClips.append(copy) }) { selectText(copy.id) }
    }

    func deleteText(_ id: UUID) {
        atomicEdit("Delete text") { $0.textClips.removeAll { $0.id == id } }
    }

    func canSplitText(_ clip: TextClip, at time: Double) -> Bool {
        let local = time - clip.start
        return local >= 1.0 / 600 && clip.duration - local >= 1.0 / 600
    }

    var canSplitTextSelection: Bool { selectedText.map { canSplitText($0, at: playhead) } ?? true }

    func splitText(_ id: UUID, at time: Double) {
        var rightID: UUID?
        if atomicEdit("Split text", { project in
            guard let index = project.textClips.firstIndex(where: { $0.id == id }) else { throw ProjectError.invalid("Text clip no longer exists.") }
            let local = time - project.textClips[index].start
            let right = try project.textClips[index].split(at: local)
            rightID = right.id
            project.textClips.insert(right, at: index + 1)
        }), let rightID { selectText(rightID, at: time) }
    }

    func textEditTime(_ clip: TextClip) -> Double {
        if let key = clip.keyframes.first(where: { $0.id == selectedTextKeyID }) { return key.time }
        return min(clip.duration, max(0, playhead - clip.start))
    }

    func selectTextFrame(_ clip: TextClip, key: TextKeyframe) {
        player.pause()
        isPlaying = false
        let visibleTime = min(key.time, max(0, clip.duration - 1.0 / 600))
        selectText(clip.id, at: clip.start + visibleTime)
        selectedTextKeyID = key.id
    }

    func addTextFrame(_ id: UUID, at time: Double) {
        guard let clip = project.textClips.first(where: { $0.id == id }) else { return }
        editTextPose(id, at: time, pose: clip.pose(at: time))
        if let clip = project.textClips.first(where: { $0.id == id }),
           let key = clip.keyframes.first(where: { $0.id == selectedTextKeyID }) { selectTextFrame(clip, key: key) }
    }

    func editTextPose(_ id: UUID, at time: Double, pose: TextPose) {
        var keyID: UUID?
        if atomicEdit("Edit text frame", { project in
            guard let i = project.textClips.firstIndex(where: { $0.id == id }) else { throw ProjectError.invalid("Text clip no longer exists.") }
            keyID = try project.textClips[i].setKeyframe(at: time, pose: pose)
        }) {
            if selectedTextID != id { selectText(id, at: (project.textClips.first { $0.id == id }?.start ?? 0) + time) }
            selectedTextKeyID = keyID
        }
    }

    func changeTextAnimation(_ id: UUID, at time: Double, enter: Bool, preset: TextAnimation) {
        var keyID: UUID?
        if atomicEdit("Text frame animation", { project in
            guard let i = project.textClips.firstIndex(where: { $0.id == id }) else { throw ProjectError.invalid("Text clip no longer exists.") }
            var clip = project.textClips[i]
            let frame = try clip.setKeyframe(at: time, pose: clip.pose(at: time))
            guard let index = clip.keyframes.firstIndex(where: { $0.id == frame }) else { throw ProjectError.invalid("Text frame no longer exists.") }
            if enter { clip.keyframes[index].enter = preset } else { clip.keyframes[index].exit = preset }
            keyID = frame
            project.textClips[i] = clip
        }) { selectedTextKeyID = keyID }
    }

    func removeTextFrame(_ id: UUID, key: TextKeyframe) {
        atomicEdit("Remove text frame") { project in
            guard let i = project.textClips.firstIndex(where: { $0.id == id }) else { throw ProjectError.invalid("Text clip no longer exists.") }
            try project.textClips[i].removeKeyframe(id: key.id)
        }
    }
}
