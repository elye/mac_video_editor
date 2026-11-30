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
        var clip = TextClip(start: start, duration: project.clips.isEmpty ? 3 : min(3, project.duration - start))
        clip.resetAppearance()
        if atomicEdit("Add text", { $0.textClips.append(clip) }) { selectText(clip.id, at: start) }
    }

    func selectText(_ id: UUID, at time: Double? = nil) {
        guard let clip = project.textClips.first(where: { $0.id == id }) else { return }
        selectedClipID = nil
        selectedOverlayID = nil
        selectedAudioID = nil
        selectedBoundaryFrom = nil
        selectedTextID = id
        let visibleEnd = min(project.duration, clip.start + clip.duration)
        let position = time ?? min(project.duration, (clip.start + visibleEnd) / 2)
        if !clip.editableFrames.contains(where: { $0.id == selectedTextKeyID }) {
            selectedTextKeyID = clip.editableFrames.min { abs($0.time - (position - clip.start)) < abs($1.time - (position - clip.start)) }?.id
        }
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
        copy.linkedNextTextID = nil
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
            project.textClips[index].linkedNextTextID = right.id
            project.textClips.insert(right, at: index + 1)
        }), let rightID { selectText(rightID, at: time) }
    }

    func selectTextFrame(_ clip: TextClip, key: TextKeyframe) {
        player.pause()
        isPlaying = false
        let visibleTime = min(key.time, max(0, clip.duration - 1.0 / 600))
        selectText(clip.id, at: clip.start + visibleTime)
        selectedTextKeyID = key.id
        inspectingTextFrame = true
    }

    func addTextFrame(_ id: UUID, at time: Double) {
        guard let clip = project.textClips.first(where: { $0.id == id }) else { return }
        if let existing = clip.editableFrames.first(where: { abs($0.time - time) < 1.0 / 1200 }) {
            selectTextFrame(clip, key: existing)
            return
        }
        var newID: UUID?
        if atomicEdit("Add text frame", { project in
            guard let i = project.textClips.firstIndex(where: { $0.id == id }) else { throw ProjectError.invalid("Text clip no longer exists.") }
            newID = try project.textClips[i].setKeyframe(at: time, pose: clip.pose(at: time))
        }), let updated = project.textClips.first(where: { $0.id == id }), let key = updated.keyframes.first(where: { $0.id == newID }) {
            selectTextFrame(updated, key: key)
        }
    }

    private func editSelectedTextFrame(_ label: String, _ apply: (inout TextKeyframe) -> Void) {
        guard let id = selectedTextID, let frame = selectedTextKeyID else { return }
        atomicEdit(label) { project in
            guard let i = project.textClips.firstIndex(where: { $0.id == id }) else { throw ProjectError.invalid("Text clip no longer exists.") }
            try project.textClips[i].materializeFrame(id: frame)
            guard let k = project.textClips[i].keyframes.firstIndex(where: { $0.id == frame }) else { throw ProjectError.invalid("Text frame no longer exists.") }
            apply(&project.textClips[i].keyframes[k])
            try project.syncTextBoundaries(from: id)
        }
    }

    func editTextPose(_ pose: TextPose) {
        guard let clip = selectedText, let key = clip.editableFrames.first(where: { $0.id == selectedTextKeyID }) else { return }
        guard key.time == 0 || key.time == clip.duration else {
            editSelectedTextFrame("Edit text frame") { $0.pose = pose }
            return
        }
        atomicEdit("Edit text frame") { project in
            guard let i = project.textClips.firstIndex(where: { $0.id == clip.id }) else { throw ProjectError.invalid("Text clip no longer exists.") }
            try project.textClips[i].setBoundaryPose(pose, at: key.time)
            try project.syncTextBoundaries(from: clip.id)
        }
    }

    func editTextEffects(enter: Bool, label: String, _ change: (inout [TextEffect]) -> Void) {
        guard let frame = selectedTextKeyID else { return }
        editTitleAnimation(label) { clip in
            try clip.editFrameEffects(id: frame, entering: enter, change: change)
        }
    }

    func shareTextEffectTiming(enter: Bool, from layer: TextEffect) {
        editTextEffects(enter: enter, label: "Share text effect timing") { stack in
            for i in stack.indices { stack[i].duration = layer.duration; stack[i].curve = layer.curve }
        }
    }

    private func editTitleAnimation(_ label: String, _ edit: (inout TextClip) throws -> Void) {
        guard let id = selectedTextID else { return }
        atomicEdit(label) { project in
            guard let i = project.textClips.firstIndex(where: { $0.id == id }) else { throw ProjectError.invalid("Text clip no longer exists.") }
            try edit(&project.textClips[i])
        }
    }

    func applyTextPreset(_ preset: TextTitlePreset, seconds: Double, curve: FramingEasing, entering: Bool? = nil) {
        editTitleAnimation("Set title animation") { try $0.applyTitlePreset(preset, seconds: seconds, curve: curve, entering: entering) }
    }

    func setTitlePairing(_ paired: Bool, keepEnter: Bool = true) {
        editTitleAnimation(paired ? "Pair title animations" : "Unpair title animations") {
            $0.setTitlePairing(paired, keepEnter: keepEnter)
        }
    }

    func changeTextEasing(arrive: Bool, curve: FramingEasing) {
        editSelectedTextFrame("Text motion curve") { if arrive { $0.arrive = curve } else { $0.depart = curve } }
    }

    func moveTextFrame(_ clip: TextClip, key: TextKeyframe, to time: Double) {
        guard key.time > 0, key.time < clip.duration, time > 0, time < clip.duration else { return }
        selectTextFrame(clip, key: key)
        editSelectedTextFrame("Move text frame") { $0.time = time }
        if let updated = selectedText, let frame = updated.editableFrames.first(where: { $0.id == key.id }) { selectTextFrame(updated, key: frame) }
    }

    func resetTextAppearance(_ id: UUID) {
        if atomicEdit("Reset text appearance", { project in
            guard let i = project.textClips.firstIndex(where: { $0.id == id }) else { throw ProjectError.invalid("Text clip no longer exists.") }
            project.textClips[i].resetAppearance()
            project.textClips[i].linkedNextTextID = nil
            for j in project.textClips.indices where project.textClips[j].linkedNextTextID == id { project.textClips[j].linkedNextTextID = nil }
        }), let clip = selectedText, let key = clip.keyframes.first { selectTextFrame(clip, key: key) }
    }

    func removeTextFrame(_ id: UUID, key: TextKeyframe) {
        guard let clip = selectedText, clip.id == id, key.time > 0, key.time < clip.duration else { return }
        atomicEdit("Remove text frame") { project in
            guard let i = project.textClips.firstIndex(where: { $0.id == id }) else { throw ProjectError.invalid("Text clip no longer exists.") }
            try project.textClips[i].removeKeyframe(id: key.id)
        }
    }
}
