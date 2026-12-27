import Foundation
import CutRoomCore

extension EditorStore {
    func clearLegacyArtFades(_ id: UUID) {
        atomicEdit("Clear legacy art fades") { project in
            guard let index = project.overlays.firstIndex(where: { $0.id == id && $0.gifAnimation != nil }) else {
                throw ProjectError.invalid("Art clip no longer exists.")
            }
            project.overlays[index].clip.fadeIn = 0
            project.overlays[index].clip.fadeOut = 0
        }
    }

    var artPreviewPose: ArtPose? {
        guard !isPlaying, sourceName == nil else { return nil }
        let frame = inspectingArtFrame ? selectedOverlay?.editableArtFrames.first { $0.id == selectedArtKeyID } : nil
        return artPoseDraft ?? frame?.pose
    }

    func refreshArtPosePreview() {
        guard let id = selectedOverlayID else { return }
        setPreviewArtPose(artPreviewPose, for: id)
    }

    func stopInspectingArtFrame() {
        guard inspectingArtFrame || artPoseDraft != nil else { return }
        inspectingArtFrame = false
        artPoseDraft = nil
        refreshArtPosePreview()
    }

    func previewArtPose(_ pose: ArtPose?) {
        artPoseDraft = pose
        refreshArtPosePreview()
    }

    func commitArtPosePreview(_ pose: ArtPose) {
        if let id = selectedOverlayID { setPreviewArtPose(pose, for: id) }
        artPoseDraft = nil
        editArtPose(pose)
    }

    func selectArtFrame(_ overlay: OverlayClip, frame: ArtKeyframe) {
        initializeFrameEditing(.overlay(overlay.id))
        player.pause()
        isPlaying = false
        setTimelineSelection(.overlay(overlay.id), at: overlay.start + frame.time * overlay.duration)
        // Keep the logical endpoint so previewPresentationTime chooses a visible final frame.
        seek(overlay.start + frame.time * overlay.duration)
        selectedArtKeyID = frame.id
        inspectingArtFrame = true
        elementInspectorTab = .frame
        refreshArtPosePreview()
    }

    func addArtFrame(_ overlay: OverlayClip, at time: Double) {
        guard time.isFinite, (0...1).contains(time) else { return }
        if let frame = overlay.editableArtFrames.first(where: { abs($0.time - time) * overlay.duration < 1.0 / 1200 }) {
            selectArtFrame(overlay, frame: frame)
            return
        }
        let frame = ArtKeyframe(time: time, pose: overlay.artPose(at: time))
        if atomicEdit("Add art frame", { project in
            guard let index = project.overlays.firstIndex(where: { $0.id == overlay.id }) else {
                throw ProjectError.invalid("Art clip no longer exists.")
            }
            project.overlays[index].materializeArtBoundaryFrames()
            project.overlays[index].setArtFrame(frame)
            try project.syncArtBoundaries(from: overlay.id)
        }), let updated = selectedOverlay {
            applyToAllFrames[.overlay(overlay.id)] = false
            notice = "Now editing this frame only"
            selectArtFrame(updated, frame: frame)
        }
    }

    func editArtFrame(_ label: String, _ change: (inout ArtKeyframe) -> Void) {
        guard let overlay = selectedOverlay, let frame = overlay.editableArtFrames.first(where: { $0.id == selectedArtKeyID }) else { return }
        atomicEdit(label) { project in
            guard let index = project.overlays.firstIndex(where: { $0.id == overlay.id }) else {
                throw ProjectError.invalid("Art clip no longer exists.")
            }
            var updated = frame
            change(&updated)
            if frame.time == 0 || frame.time == 1 {
                try project.overlays[index].setArtBoundaryPose(updated.pose, at: frame.time)
                if let actual = project.overlays[index].artKeyframes?.first(where: { $0.id == updated.id }) {
                    updated.pose = actual.pose
                    project.overlays[index].setArtFrame(updated)
                }
            } else {
                project.overlays[index].materializeArtBoundaryFrames()
                project.overlays[index].setArtFrame(updated)
            }
            try project.syncArtBoundaries(from: overlay.id)
        }
    }

    func editArtPose(_ pose: ArtPose) {
        guard let overlay = selectedOverlay, let frame = overlay.editableArtFrames.first(where: { $0.id == selectedArtKeyID }) else { return }
        if appliesToAllFrames(.overlay(overlay.id)) {
            atomicEdit("Edit art frames") { project in
                guard let index = project.overlays.firstIndex(where: { $0.id == overlay.id }) else {
                    throw ProjectError.invalid("Art clip no longer exists.")
                }
                try project.overlays[index].applyPoseToAllFrames(from: frame.pose, to: pose)
                try project.syncArtBoundaries(from: overlay.id)
            }
            return
        }
        editArtFrame("Edit art frame") { $0.pose = pose }
    }

    func applyArtPreset(_ preset: OverlayClip) {
        guard let overlay = selectedOverlay, let frame = overlay.editableArtFrames.first(where: { $0.id == selectedArtKeyID }) else { return }
        atomicEdit("Overlay preset") { project in
            guard let index = project.overlays.firstIndex(where: { $0.id == overlay.id }) else {
                throw ProjectError.invalid("Art clip no longer exists.")
            }
            var updated = frame
            updated.pose = preset.artPose
            if appliesToAllFrames(.overlay(overlay.id)) {
                try project.overlays[index].applyPoseToAllFrames(from: frame.pose, to: preset.artPose)
            } else if frame.time == 0 || frame.time == 1 {
                try project.overlays[index].setArtBoundaryPose(updated.pose, at: frame.time)
            } else {
                project.overlays[index].materializeArtBoundaryFrames()
                project.overlays[index].setArtFrame(updated)
            }
            project.overlays[index].split = preset.split
            try project.syncArtBoundaries(from: overlay.id)
        }
    }

    func moveArtFrame(_ overlay: OverlayClip, frame: ArtKeyframe, to time: Double) {
        guard frame.time > 0, frame.time < 1, time > 0, time < 1 else { return }
        selectArtFrame(overlay, frame: frame)
        editArtFrame("Move art frame") { $0.time = time }
        if let updated = selectedOverlay, let moved = updated.editableArtFrames.first(where: { $0.id == frame.id }) {
            selectArtFrame(updated, frame: moved)
        }
    }

    func removeArtFrame(_ overlay: OverlayClip, frame: ArtKeyframe) {
        guard frame.time > 0, frame.time < 1 else { return }
        atomicEdit("Remove art frame") { project in
            guard let index = project.overlays.firstIndex(where: { $0.id == overlay.id }) else {
                throw ProjectError.invalid("Art clip no longer exists.")
            }
            project.overlays[index].materializeArtBoundaryFrames()
            project.overlays[index].artKeyframes?.removeAll { $0.id == frame.id }
        }
    }
}

private extension OverlayClip {
    mutating func materializeArtBoundaryFrames() {
        for frame in editableArtFrames where frame.time == 0 || frame.time == 1 {
            if artKeyframes?.contains(where: { $0.time == frame.time }) != true {
                setArtFrame(frame)
            }
        }
    }
}
