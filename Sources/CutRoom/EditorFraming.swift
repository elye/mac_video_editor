import Foundation
import CutRoomCore

extension EditorStore {
    var framingClip: Clip? { selectedClip ?? selectedOverlay?.clip ?? selectedText?.contentFramingClip }

    func visualClip(_ id: UUID) -> Clip? {
        project.clips.first { $0.id == id } ?? project.overlays.first { $0.id == id }?.clip
            ?? project.textClips.first { $0.id == id }?.contentFramingClip
    }

    func visualStart(_ id: UUID) -> Double {
        project.overlays.first { $0.id == id }?.start ?? project.textClips.first { $0.id == id }?.start ?? project.start(of: id)
    }

    func framingAspect(_ id: UUID) -> Double {
        let aspect = Double(project.format.width) / Double(project.format.height)
        guard let overlay = project.overlays.first(where: { $0.id == id }) else { return aspect }
        return aspect * overlay.width / overlay.height
    }

    func framingFill(_ id: UUID) -> Bool {
        project.overlays.first { $0.id == id }?.fill ?? false
    }

    func openFramingEditor(keyframeID: UUID? = nil) {
        guard !locked, let clip = framingClip else { return }
        player.pause()
        isPlaying = false
        guard atomicEdit("Enable framing", { candidate in
            try candidate.setFramingKeyframe(clipID: clip.id, at: clip.sourceIn, transform: clip.framingTransform(at: clip.sourceIn))
            try candidate.setFramingKeyframe(clipID: clip.id, at: clip.sourceOut, transform: clip.framingTransform(at: clip.sourceOut))
        }) else { return }
        selectedFramingID = keyframeID ?? visualClip(clip.id)?.framingKeyframes?.first(where: { abs($0.time - clip.sourceIn) < 0.000001 })?.id
        if let point = visualClip(clip.id)?.framingKeyframes?.first(where: { $0.id == selectedFramingID }) {
            seekFraming(clip.id, sourceTime: point.time)
        }
        showFramingEditor = true
    }

    func seekFraming(_ clipID: UUID, sourceTime: Double) {
        guard let clip = visualClip(clipID) else { return }
        player.pause()
        isPlaying = false
        let endInset = min(1.0 / 30, clip.duration / 2)
        let position = visualStart(clipID) + min(max(0, clip.clipTime(atSourceTime: sourceTime)), clip.duration - endInset)
        if sourceName != nil { rebuild() }
        seek(position)
    }

    @discardableResult
    func setFramingKeyframe(_ clipID: UUID, id: UUID? = nil, time: Double, transform: FramingTransform) -> UUID? {
        var result: UUID?
        let succeeded = atomicEdit(id == nil ? "Add framing keyframe" : "Edit framing keyframe") { candidate in
            if let id {
                if let point = self.visualClip(clipID)?.framingKeyframes?.first(where: { $0.id == id }), abs(point.time - time) > 0.0000001 {
                    try candidate.moveFramingKeyframe(clipID: clipID, keyframeID: id, to: time)
                }
                try candidate.updateFramingKeyframe(clipID: clipID, keyframeID: id, transform: transform)
                result = id
            } else {
                result = try candidate.setFramingKeyframe(clipID: clipID, at: time, transform: transform)
            }
        }
        return succeeded ? result : nil
    }

    func removeFramingKeyframe(_ clipID: UUID, id: UUID) {
        atomicEdit("Remove framing keyframe") { try $0.removeFramingKeyframe(clipID: clipID, keyframeID: id) }
    }

    func unlinkFramingKeyframe(_ clipID: UUID, id: UUID) {
        atomicEdit("Unlink framing boundary") { try $0.unlinkFramingKeyframe(clipID: clipID, keyframeID: id) }
    }

    func linkFramingBoundary(_ clipID: UUID, direction: FramingLinkDirection, useOther: Bool) {
        atomicEdit(direction == .previous ? "Link previous frame" : "Link next frame") {
            try $0.linkFramingBoundary(clipID: clipID, direction: direction, useOtherTransform: useOther)
        }
    }

    func unlinkFramingBoundary(_ clipID: UUID, direction: FramingLinkDirection) {
        guard let clip = visualClip(clipID),
              let point = clip.framingKeyframes?.first(where: { abs($0.time - (direction == .previous ? clip.sourceIn : clip.sourceOut)) < 0.000001 }) else { return }
        unlinkFramingKeyframe(clipID, id: point.id)
    }

    func moveFramingPoint(_ clipID: UUID, keyframeID: UUID, time: Double) {
        atomicEdit("Move framing keyframe") { try $0.moveFramingKeyframe(clipID: clipID, keyframeID: keyframeID, to: time) }
    }

    func setFramingEasing(_ clipID: UUID, point: FramingKeyframe, incoming: FramingEasing, outgoing: FramingEasing) {
        atomicEdit("Change framing easing") {
            try $0.setFramingEasing(clipID: clipID, keyframeID: point.id, incoming: incoming, outgoing: outgoing)
        }
    }

    func framingLinkLabel(_ clip: Clip, point: FramingKeyframe) -> String? {
        if abs(point.time - clip.sourceIn) < 0.000001,
           project.linkedFramingNeighbor(clipID: clip.id, direction: .previous) != nil { return "Linked to Previous" }
        if abs(point.time - clip.sourceOut) < 0.000001,
           project.linkedFramingNeighbor(clipID: clip.id, direction: .next) != nil { return "Linked to Next" }
        return nil
    }

    func resetFraming(_ clipID: UUID) {
        atomicEdit("Reset framing") { try $0.resetFraming(clipID: clipID) }
    }

    func setPictureDuration(_ clipID: UUID, duration: Double) {
        atomicEdit("Picture duration") { try $0.setStillDuration(clipID: clipID, duration: duration) }
    }
}
