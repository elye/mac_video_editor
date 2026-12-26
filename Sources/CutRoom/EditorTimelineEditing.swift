import Foundation
import CutRoomCore

extension EditorStore {
    var timelineVideoEnd: Double? { project.clips.isEmpty ? nil : project.duration }

    func clampedTimelineStart(_ proposed: Double, duration: Double) -> Double {
        max(0, min(proposed, timelineVideoEnd.map { max(0, $0 - duration) } ?? proposed))
    }

    func timelineClipRange(_ selection: TimelineClipSelection) -> ClosedRange<Double>? {
        switch selection {
        case .video(let id):
            guard let clip = project.clips.first(where: { $0.id == id }) else { return nil }
            let start = project.start(of: id)
            return start...(start + clip.duration)
        case .overlay(let id):
            guard let clip = project.overlays.first(where: { $0.id == id }) else { return nil }
            return clip.start...(clip.start + clip.duration)
        case .audio(let id):
            guard let clip = project.audio.first(where: { $0.id == id }) else { return nil }
            return clip.start...(clip.start + clip.duration)
        case .text(let id):
            guard let clip = project.textClips.first(where: { $0.id == id }) else { return nil }
            return clip.start...(clip.start + clip.duration)
        }
    }

    @discardableResult
    func moveTimelineClip(_ selection: TimelineClipSelection, to proposed: Double) -> Bool {
        guard !locked else { return false }
        guard proposed.isFinite, let range = timelineClipRange(selection) else {
            error = "Choose a valid timeline clip and position."
            return false
        }
        let duration = min(range.upperBound - range.lowerBound, timelineVideoEnd ?? .infinity)
        let start = clampedTimelineStart(proposed, duration: duration)
        do {
            var candidate = project
            try setTimelineRange(selection, start: start, duration: duration, trimmingLeading: false, in: &candidate)
            edit("Move clip") { $0 = candidate }
            return project == candidate
        } catch { self.error = error.localizedDescription; return false }
    }

    @discardableResult
    func resizeTimelineClip(_ selection: TimelineClipSelection, leading: Bool, to proposed: Double) -> Bool {
        guard !locked else { return false }
        guard proposed.isFinite, let range = timelineClipRange(selection) else {
            error = "Choose a valid timeline clip and edge position."
            return false
        }
        do {
            let allowance = try timelineSourceAllowance(selection)
            let maximumEnd = min(timelineVideoEnd ?? .infinity, range.upperBound + allowance.after)
            let minimumDuration = min(1.0 / 600, maximumEnd)
            var start = min(range.lowerBound, maximumEnd - minimumDuration)
            var end = min(range.upperBound, maximumEnd)
            if leading {
                let minimumStart = max(0, range.lowerBound - allowance.before)
                guard minimumStart <= end - minimumDuration else {
                    throw ProjectError.invalid("There is not enough source media before this clip.")
                }
                start = max(minimumStart, min(proposed, end - minimumDuration))
            } else {
                end = max(start + minimumDuration, min(proposed, maximumEnd))
            }
            var candidate = project
            try setTimelineRange(selection, start: start, duration: end - start,
                                 trimmingLeading: leading, in: &candidate)
            edit("Resize clip") { $0 = candidate }
            return project == candidate
        } catch { self.error = error.localizedDescription; return false }
    }

    private func timelineSourceAllowance(_ selection: TimelineClipSelection) throws -> (before: Double, after: Double) {
        switch selection {
        case .text: return (.infinity, .infinity)
        case .audio(let id):
            guard let clip = project.audio.first(where: { $0.id == id }), let media = media(clip.mediaID) else {
                throw ProjectError.invalid("Audio clip no longer exists.")
            }
            return (clip.sourceIn, max(0, media.duration - clip.sourceOut))
        case .overlay(let id):
            guard let overlay = project.overlays.first(where: { $0.id == id }), let media = media(overlay.clip.mediaID) else {
                throw ProjectError.invalid("Art clip no longer exists.")
            }
            if media.kind == .image { return (.infinity, .infinity) }
            let clip = overlay.clip
            let before = clip.isReversed ? media.duration - clip.sourceOut : clip.sourceIn
            let after = clip.isReversed ? clip.sourceIn : media.duration - clip.sourceOut
            return (max(0, before) / clip.speed, max(0, after) / clip.speed)
        case .video:
            throw ProjectError.invalid("Use the video's source trim handles.")
        }
    }

    private func setTimelineRange(_ selection: TimelineClipSelection, start: Double, duration: Double,
                                  trimmingLeading: Bool, in candidate: inout Project) throws {
        switch selection {
        case .text(let id):
            guard let index = candidate.textClips.firstIndex(where: { $0.id == id }) else {
                throw ProjectError.invalid("Text clip no longer exists.")
            }
            candidate.textClips[index].start = start
            if candidate.textClips[index].duration != duration { try candidate.textClips[index].resize(to: duration) }
        case .audio(let id):
            guard let index = candidate.audio.firstIndex(where: { $0.id == id }) else {
                throw ProjectError.invalid("Audio clip no longer exists.")
            }
            var clip = candidate.audio[index]
            if trimmingLeading { clip.sourceIn = max(0, clip.sourceIn + start - clip.start) }
            clip.start = start
            clip.sourceOut = clip.sourceIn + duration
            candidate.audio[index] = clip
        case .overlay(let id):
            guard let index = candidate.overlays.firstIndex(where: { $0.id == id }) else {
                throw ProjectError.invalid("Art clip no longer exists.")
            }
            let oldStart = candidate.overlays[index].start
            candidate.overlays[index].start = start
            if media(candidate.overlays[index].clip.mediaID)?.kind == .image {
                if candidate.overlays[index].duration != duration { try candidate.setStillDuration(clipID: id, duration: duration) }
            } else {
                var clip = candidate.overlays[index].clip
                let delta = trimmingLeading ? (start - oldStart) * clip.speed : 0
                if clip.isReversed {
                    clip.sourceOut -= delta
                    clip.sourceIn = max(0, clip.sourceOut - duration * clip.speed)
                } else {
                    clip.sourceIn = max(0, clip.sourceIn + delta)
                    clip.sourceOut = clip.sourceIn + duration * clip.speed
                }
                candidate.overlays[index].clip = clip
            }
        case .video:
            throw ProjectError.invalid("Use the video's source trim handles.")
        }
    }
}
