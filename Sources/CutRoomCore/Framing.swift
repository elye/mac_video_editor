import Foundation

public struct FramingTransform: Codable, Equatable, Sendable {
    public var centerX: Double
    public var centerY: Double
    public var zoom: Double
    public var rotation: Double

    public init(centerX: Double = 0.5, centerY: Double = 0.5, zoom: Double = 1, rotation: Double = 0) {
        self.centerX = centerX
        self.centerY = centerY
        self.zoom = zoom
        self.rotation = rotation
    }

    public func interpolated(to other: Self, progress: Double) -> Self {
        let p = max(0, min(1, progress))
        return Self(centerX: centerX + (other.centerX - centerX) * p,
                    centerY: centerY + (other.centerY - centerY) * p,
                    zoom: zoom + (other.zoom - zoom) * p,
                    rotation: rotation + (other.rotation - rotation) * p)
    }

    var isValid: Bool {
        [centerX, centerY, zoom, rotation].allSatisfy(\.isFinite)
            && (0...1).contains(centerX) && (0...1).contains(centerY)
            && (1...8).contains(zoom) && (-180...180).contains(rotation)
    }
}

public struct FramingKeyframe: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var time: Double
    public var transform: FramingTransform
    public var linkID: UUID?

    public init(id: UUID = UUID(), time: Double, transform: FramingTransform, linkID: UUID? = nil) {
        self.id = id
        self.time = time
        self.transform = transform
        self.linkID = linkID
    }
}

extension Clip {
    public func framingTransform(at sourceTime: Double) -> FramingTransform {
        let points = (framingKeyframes ?? []).sorted { $0.time < $1.time }
        guard let first = points.first, let last = points.last else { return FramingTransform(zoom: zoom) }
        if sourceTime <= first.time { return first.transform }
        if sourceTime >= last.time { return last.transform }
        for (left, right) in zip(points, points.dropFirst()) where sourceTime < right.time {
            return left.transform.interpolated(to: right.transform, progress: (sourceTime - left.time) / (right.time - left.time))
        }
        return last.transform
    }

    /// Duplicates clip and frame identities without linking the copy to any existing boundary.
    public func independentFramingCopy() -> Clip {
        var copy = self
        copy.id = UUID()
        copy.framingKeyframes = framingKeyframes?.map {
            FramingKeyframe(time: $0.time, transform: $0.transform)
        }
        return copy
    }

    /// Retain only each side's interpolation anchors; stale opposite-side keys must not survive.
    func splitFraming(at sourceTime: Double) -> (left: [FramingKeyframe]?, right: [FramingKeyframe]?) {
        let points: [FramingKeyframe]
        if let frames = framingKeyframes, !frames.isEmpty { points = frames }
        else {
            let pose = framingTransform(at: sourceTime)
            points = [FramingKeyframe(time: sourceIn, transform: pose), FramingKeyframe(time: sourceOut, transform: pose)]
        }
        let existing = points.first { abs($0.time - sourceTime) < 1e-9 }
        let link = existing?.linkID ?? UUID()
        let pose = framingTransform(at: sourceTime)
        let leftBoundary = FramingKeyframe(id: existing?.id ?? UUID(), time: sourceTime, transform: pose, linkID: link)
        let rightBoundary = FramingKeyframe(time: sourceTime, transform: pose, linkID: link)
        return ((points.filter { $0.time < sourceTime - 1e-9 } + [leftBoundary]).sorted { $0.time < $1.time },
                ([rightBoundary] + points.filter { $0.time > sourceTime + 1e-9 }).sorted { $0.time < $1.time })
    }
}

extension Project {
    /// Number of other frames sharing this transform, independent of stale single-member IDs.
    public func framingLinkPeerCount(clipID: UUID, keyframeID: UUID) -> Int {
        let visual = clips + overlays.map(\.clip)
        guard let clip = visual.first(where: { $0.id == clipID }),
              let point = clip.framingKeyframes?.first(where: { $0.id == keyframeID }), let link = point.linkID else { return 0 }
        return visual.reduce(0) { count, target in
            count + (target.framingKeyframes ?? []).filter {
                $0.linkID == link && !(target.id == clipID && $0.id == keyframeID)
            }.count
        }
    }

    /// Use after removing clips directly from either lane; surviving poses and times are unchanged.
    public mutating func removeOrphanedFramingLinks() {
        let visual = clips + overlays.map(\.clip)
        var counts: [UUID: Int] = [:]
        for clip in visual {
            for point in clip.framingKeyframes ?? [] {
                if let link = point.linkID { counts[link, default: 0] += 1 }
            }
        }
        for var clip in visual {
            for index in (clip.framingKeyframes ?? []).indices {
                if let link = clip.framingKeyframes![index].linkID, counts[link] == 1 {
                    clip.framingKeyframes![index].linkID = nil
                }
            }
            replaceVisualClip(clip)
        }
    }

    private func visualClip(_ id: UUID) throws -> Clip {
        guard let clip = clips.first(where: { $0.id == id }) ?? overlays.first(where: { $0.id == id })?.clip else {
            throw ProjectError.invalid("Select a picture or video clip to edit framing.")
        }
        return clip
    }

    private mutating func replaceVisualClip(_ clip: Clip) {
        if let index = clips.firstIndex(where: { $0.id == clip.id }) { clips[index] = clip }
        else if let index = overlays.firstIndex(where: { $0.id == clip.id }) { overlays[index].clip = clip }
    }

    @discardableResult
    public mutating func setFramingKeyframe(clipID: UUID, at sourceTime: Double, transform: FramingTransform) throws -> UUID {
        var candidate = self
        var clip = try candidate.visualClip(clipID)
        guard sourceTime.isFinite, sourceTime >= clip.sourceIn, sourceTime <= clip.sourceOut else {
            throw ProjectError.invalid("Place the framing keyframe within the selected clip's source range.")
        }
        if (clip.framingKeyframes ?? []).isEmpty {
            let pose = clip.framingTransform(at: clip.sourceIn)
            clip.framingKeyframes = [FramingKeyframe(time: clip.sourceIn, transform: pose), FramingKeyframe(time: clip.sourceOut, transform: pose)]
        }
        let id: UUID
        if let index = clip.framingKeyframes!.firstIndex(where: { abs($0.time - sourceTime) < 1e-9 }) {
            id = clip.framingKeyframes![index].id
        } else {
            let point = FramingKeyframe(time: sourceTime, transform: transform)
            id = point.id
            clip.framingKeyframes!.append(point)
            clip.framingKeyframes!.sort { $0.time < $1.time }
        }
        candidate.replaceVisualClip(clip)
        try candidate.updateFramingKeyframe(clipID: clipID, keyframeID: id, transform: transform)
        self = candidate
        return id
    }

    public mutating func updateFramingKeyframe(clipID: UUID, keyframeID: UUID, transform: FramingTransform) throws {
        var candidate = self
        let clip = try visualClip(clipID)
        guard let point = clip.framingKeyframes?.first(where: { $0.id == keyframeID }) else {
            throw ProjectError.invalid("Select a framing keyframe to edit.")
        }
        for var target in candidate.clips + candidate.overlays.map(\.clip) {
            for index in (target.framingKeyframes ?? []).indices {
                let key = target.framingKeyframes![index]
                if (target.id == clipID && key.id == keyframeID) || (point.linkID != nil && key.linkID == point.linkID) {
                    target.framingKeyframes![index].transform = transform
                }
            }
            candidate.replaceVisualClip(target)
        }
        try candidate.validate()
        self = candidate
    }

    public mutating func moveFramingKeyframe(clipID: UUID, keyframeID: UUID, to sourceTime: Double) throws {
        try editFramingKeyframe(clipID: clipID, keyframeID: keyframeID) { clip, index in
            guard sourceTime.isFinite, sourceTime >= clip.sourceIn, sourceTime <= clip.sourceOut else {
                throw ProjectError.invalid("Place the framing keyframe within the selected clip's source range.")
            }
            clip.framingKeyframes![index].time = sourceTime
            clip.framingKeyframes!.sort { $0.time < $1.time }
        }
    }

    public mutating func unlinkFramingKeyframe(clipID: UUID, keyframeID: UUID) throws {
        try editFramingKeyframe(clipID: clipID, keyframeID: keyframeID) { clip, index in
            clip.framingKeyframes![index].linkID = nil
        }
    }

    public mutating func removeFramingKeyframe(clipID: UUID, keyframeID: UUID) throws {
        try editFramingKeyframe(clipID: clipID, keyframeID: keyframeID) { clip, index in
            clip.framingKeyframes!.remove(at: index)
            if clip.framingKeyframes!.isEmpty { clip.framingKeyframes = nil }
        }
    }

    public mutating func resetFraming(clipID: UUID) throws {
        var candidate = self
        var clip = try visualClip(clipID)
        clip.framingKeyframes = nil
        clip.zoom = 1
        candidate.replaceVisualClip(clip)
        candidate.removeOrphanedFramingLinks()
        try candidate.validate()
        self = candidate
    }

    private mutating func editFramingKeyframe(clipID: UUID, keyframeID: UUID, edit: (inout Clip, Int) throws -> Void) throws {
        var candidate = self
        var clip = try visualClip(clipID)
        guard let index = clip.framingKeyframes?.firstIndex(where: { $0.id == keyframeID }) else {
            throw ProjectError.invalid("Select a framing keyframe to edit.")
        }
        try edit(&clip, index)
        candidate.replaceVisualClip(clip)
        candidate.removeOrphanedFramingLinks()
        try candidate.validate()
        self = candidate
    }

    /// Picture durations stretch their source-time path; linked peers retain their own key times.
    public mutating func setStillDuration(clipID: UUID, duration: Double) throws {
        var candidate = self
        var clip = try visualClip(clipID)
        guard media.contains(where: { $0.id == clip.mediaID && $0.kind == .image }),
              duration.isFinite, duration >= 1.0 / 600 else {
            throw ProjectError.invalid("Choose a positive picture duration of at least 1/600 second.")
        }
        let oldEnd = clip.sourceOut
        let scale = duration / clip.duration
        if var points = clip.framingKeyframes, !points.isEmpty {
            // Materialize visible endpoints before stretching; preserve hidden trim anchors outside it.
            for time in [clip.sourceIn, oldEnd] where !points.contains(where: { abs($0.time - time) < 1e-9 }) {
                points.append(FramingKeyframe(time: time, transform: clip.framingTransform(at: time)))
            }
            let newEnd = clip.sourceIn + duration * clip.speed
            for index in points.indices {
                if points[index].time >= clip.sourceIn && points[index].time <= oldEnd {
                    points[index].time = clip.sourceIn + (points[index].time - clip.sourceIn) * scale
                } else if points[index].time > oldEnd {
                    points[index].time += newEnd - oldEnd
                }
            }
            clip.framingKeyframes = points.sorted { $0.time < $1.time }
        }
        clip.sourceOut = clip.sourceIn + duration * clip.speed
        candidate.replaceVisualClip(clip)
        try candidate.validate()
        self = candidate
    }

    public mutating func splitOverlay(_ id: UUID, at time: Double) throws {
        var candidate = self
        guard time.isFinite, let index = candidate.overlays.firstIndex(where: { $0.id == id }),
              time - overlays[index].start > 0.05, time - overlays[index].start < overlays[index].duration - 0.05 else {
            throw ProjectError.invalid("Place the playhead inside the selected overlay to split it.")
        }
        let original = candidate.overlays[index]
        let sourceTime = TimeMapping(sourceIn: original.clip.sourceIn, speed: original.clip.speed, start: original.start).sourceTime(atProjectTime: time)
        let frames = original.clip.splitFraming(at: sourceTime)
        var right = original
        right.clip.id = UUID()
        right.start = time
        right.clip.sourceIn = sourceTime
        right.clip.fadeIn = 0
        right.clip.framingKeyframes = frames.right
        candidate.overlays[index].clip.sourceOut = sourceTime
        candidate.overlays[index].clip.fadeOut = 0
        candidate.overlays[index].clip.framingKeyframes = frames.left
        candidate.overlays.insert(right, at: index + 1)
        candidate.copyLyrics(from: id, to: right.id)
        try candidate.validate()
        self = candidate
    }

    func validateFraming() throws {
        var links: [UUID: FramingTransform] = [:]
        for clip in clips + overlays.map(\.clip) {
            let points = (clip.framingKeyframes ?? []).sorted { $0.time < $1.time }
            let item = media.first { $0.id == clip.mediaID }
            guard points.count <= 512, Set(points.map(\.id)).count == points.count,
                  points.allSatisfy({ $0.time.isFinite && $0.time >= 0 && $0.transform.isValid
                      && (item?.kind == .image || $0.time <= (item?.duration ?? 0) + 0.01) }),
                  zip(points, points.dropFirst()).allSatisfy({ $1.time - $0.time > 1e-9 }) else {
                throw ProjectError.invalid("Framing needs distinct finite source times, centers from 0 to 1, zoom from 1 to 8, and rotation from −180 to 180 degrees (maximum 512 frames).")
            }
            for point in points {
                guard let id = point.linkID else { continue }
                if let pose = links[id], pose != point.transform {
                    throw ProjectError.invalid("Linked framing boundaries must have the same transform.")
                }
                links[id] = point.transform
            }
        }
    }
}
