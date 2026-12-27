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
        func mix(_ a: Double, _ b: Double, _ range: ClosedRange<Double>) -> Double {
            min(range.upperBound, max(range.lowerBound, a + (b - a) * progress))
        }
        return Self(centerX: mix(centerX, other.centerX, 0...1), centerY: mix(centerY, other.centerY, 0...1),
                    zoom: mix(zoom, other.zoom, 1...8), rotation: mix(rotation, other.rotation, -180...180))
    }

    var isValid: Bool {
        [centerX, centerY, zoom, rotation].allSatisfy(\.isFinite)
            && (0...1).contains(centerX) && (0...1).contains(centerY)
            && (1...8).contains(zoom) && (-180...180).contains(rotation)
    }
}

public enum FramingLinkDirection: Sendable {
    case previous, next
}

private let framingBoundaryTolerance = 1e-6

public enum FramingEasing: String, CaseIterable, Codable, Sendable {
    case ease, linear, exponential, spring

    func accelerating(_ fraction: Double) -> Double {
        switch self {
        case .ease: return fraction * fraction
        case .linear: return fraction
        case .exponential: return (pow(2, 10 * fraction) - 1) / 1023
        case .spring:
            // Reverse-time residual of a damped oscillator, normalized to land exactly on both keys.
            let t = 1 - fraction, frequency = 3 * Double.pi
            let residual = exp(-6 * t) * (cos(frequency * t) + 6 / frequency * sin(frequency * t))
            return (residual + exp(-6)) / (1 + exp(-6))
        }
    }

    static func progress(_ fraction: Double, outgoing: Self, incoming: Self) -> Double {
        if outgoing == .spring && incoming == .spring { return 1 - incoming.accelerating(1 - fraction) }
        return fraction <= 0.5 ? 0.5 * outgoing.accelerating(2 * fraction)
            : 1 - 0.5 * incoming.accelerating(2 * (1 - fraction))
    }
}

public struct FramingCurvePoint: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var time: Double
    public var progress: Double

    public init(id: UUID = UUID(), time: Double, progress: Double) {
        self.id = id
        self.time = time
        self.progress = progress
    }
}

// Preserve the original analytic function when a split exposes only part of a preset segment.
struct FramingTimingSlice: Codable, Equatable, Sendable {
    var lower: Double
    var upper: Double
    var outgoing: FramingEasing
    var incoming: FramingEasing
    struct SpringSegment: Codable, Equatable, Sendable {
        var start: FramingTransform
        var end: FramingTransform
    }
    var springSegment: SpringSegment?

    func springPose(at time: Double) -> FramingTransform? {
        guard let springSegment else { return nil }
        if time == 0 { return springSegment.start }
        if time == 1 { return springSegment.end }
        return springSegment.start.interpolated(to: springSegment.end, progress: FramingEasing.progress(time, outgoing: outgoing, incoming: incoming))
    }

    func matches(_ left: FramingTransform, _ right: FramingTransform) -> Bool {
        springSegment == nil || (springPose(at: lower) == left && springPose(at: upper) == right)
    }

    func progress(_ fraction: Double) -> Double {
        let start = FramingEasing.progress(lower, outgoing: outgoing, incoming: incoming)
        let end = FramingEasing.progress(upper, outgoing: outgoing, incoming: incoming)
        guard end != start else { return fraction }
        return (FramingEasing.progress(lower + (upper - lower) * fraction, outgoing: outgoing, incoming: incoming) - start) / (end - start)
    }
}

public struct FramingKeyframe: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var time: Double
    public var transform: FramingTransform
    public var linkID: UUID?
    public var outgoingEasing: FramingEasing
    public var incomingEasing: FramingEasing
    public var outgoingCurve: [FramingCurvePoint]?
    var outgoingTimingSlice: FramingTimingSlice?

    public init(id: UUID = UUID(), time: Double, transform: FramingTransform, linkID: UUID? = nil,
                outgoingEasing: FramingEasing = .ease, incomingEasing: FramingEasing = .ease,
                outgoingCurve: [FramingCurvePoint]? = nil) {
        self.id = id
        self.time = time
        self.transform = transform
        self.linkID = linkID
        self.outgoingEasing = outgoingEasing
        self.incomingEasing = incomingEasing
        self.outgoingCurve = outgoingCurve
    }

    private enum CodingKeys: String, CodingKey {
        case id, time, transform, linkID, outgoingEasing, incomingEasing, outgoingCurve, outgoingTimingSlice
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        time = try values.decode(Double.self, forKey: .time)
        transform = try values.decode(FramingTransform.self, forKey: .transform)
        linkID = try values.decodeIfPresent(UUID.self, forKey: .linkID)
        outgoingEasing = try values.decodeIfPresent(FramingEasing.self, forKey: .outgoingEasing) ?? .linear
        incomingEasing = try values.decodeIfPresent(FramingEasing.self, forKey: .incomingEasing) ?? .linear
        outgoingCurve = try values.decodeIfPresent([FramingCurvePoint].self, forKey: .outgoingCurve)
        outgoingTimingSlice = try values.decodeIfPresent(FramingTimingSlice.self, forKey: .outgoingTimingSlice)
    }

    fileprivate func independentCopy() -> Self {
        var copy = self
        copy.id = UUID()
        copy.linkID = nil
        copy.outgoingCurve = outgoingCurve?.map { FramingCurvePoint(time: $0.time, progress: $0.progress) }
        return copy
    }
}

extension Clip {
    public var hasVisibleFramingChanges: Bool {
        let points = (framingKeyframes ?? []).sorted { $0.time < $1.time }
        guard !points.isEmpty else { return zoom != 1 }
        let neutral = FramingTransform()
        if framingTransform(at: sourceIn) != neutral || framingTransform(at: sourceOut) != neutral ||
            points.contains(where: { $0.time > sourceIn && $0.time < sourceOut && $0.transform != neutral }) {
            return true
        }
        return zip(points, points.dropFirst()).contains { left, right in
            guard left.time < sourceOut, right.time > sourceIn,
                  let slice = left.outgoingTimingSlice, slice.matches(left.transform, right.transform),
                  let spring = slice.springSegment else { return false }
            return spring.start != neutral || spring.end != neutral
        }
    }

    /// Actual stored keys within the visible range, including floating-point endpoint roundoff.
    public var visibleFramingKeyframes: [FramingKeyframe] {
        (framingKeyframes ?? []).filter {
            $0.time >= sourceIn - framingBoundaryTolerance && $0.time <= sourceOut + framingBoundaryTolerance
        }.sorted { $0.time < $1.time }
    }

    fileprivate func framingBoundary(_ direction: FramingLinkDirection) -> FramingKeyframe? {
        let time = direction == .previous ? sourceIn : sourceOut
        return (framingKeyframes ?? []).filter { abs($0.time - time) <= framingBoundaryTolerance }
            .min { abs($0.time - time) < abs($1.time - time) }
    }

    public func framingProgress(from left: FramingKeyframe, to right: FramingKeyframe, fraction: Double) -> Double {
        let t = fraction.isNaN ? 0 : max(0, min(1, fraction))
        if t == 0 || t == 1 { return t }
        if let curve = left.outgoingCurve {
            var previousTime = 0.0, previousProgress = 0.0
            for point in curve.sorted(by: { $0.time < $1.time }) {
                if t < point.time {
                    return previousProgress + (point.progress - previousProgress) * (t - previousTime) / (point.time - previousTime)
                }
                previousTime = point.time
                previousProgress = point.progress
            }
            return previousProgress + (1 - previousProgress) * (t - previousTime) / (1 - previousTime)
        }
        if let slice = left.outgoingTimingSlice, slice.matches(left.transform, right.transform) { return slice.progress(t) }
        return FramingEasing.progress(t, outgoing: left.outgoingEasing, incoming: right.incomingEasing)
    }

    public func framingTransform(at sourceTime: Double) -> FramingTransform {
        let points = (framingKeyframes ?? []).sorted { $0.time < $1.time }
        guard let first = points.first, let last = points.last else { return FramingTransform(zoom: zoom) }
        if sourceTime <= first.time { return first.transform }
        if sourceTime >= last.time { return last.transform }
        for (left, right) in zip(points, points.dropFirst()) where sourceTime < right.time {
            let fraction = (sourceTime - left.time) / (right.time - left.time)
            if fraction == 0 { return left.transform }
            if let slice = left.outgoingTimingSlice, slice.matches(left.transform, right.transform),
               let pose = slice.springPose(at: slice.lower + (slice.upper - slice.lower) * fraction) { return pose }
            return left.transform.interpolated(to: right.transform, progress: framingProgress(from: left, to: right, fraction: fraction))
        }
        return last.transform
    }

    /// Duplicates clip and frame identities without linking the copy to any existing boundary.
    public func independentFramingCopy() -> Clip {
        var copy = self
        copy.id = UUID()
        copy.framingKeyframes = framingKeyframes?.map { $0.independentCopy() }
        return copy
    }

    /// Inserts a sampled anchor without restarting either half's animation.
    fileprivate func insertingFramingAnchor(in frames: [FramingKeyframe], at time: Double) -> [FramingKeyframe] {
        var points = frames.sorted { $0.time < $1.time }
        guard !points.contains(where: { abs($0.time - time) < 1e-9 }) else { return points }
        var anchor = FramingKeyframe(time: time, transform: framingTransform(at: time))
        if let index = points.indices.dropLast().first(where: { points[$0].time < time && time < points[$0 + 1].time }) {
            let left = points[index], right = points[index + 1]
            let fraction = (time - left.time) / (right.time - left.time)
            let progress = framingProgress(from: left, to: right, fraction: fraction)
            anchor.incomingEasing = right.incomingEasing
            anchor.outgoingEasing = left.outgoingEasing
            if let curve = left.outgoingCurve {
                points[index].outgoingCurve = curve.filter { $0.time < fraction }.map {
                    FramingCurvePoint(id: $0.id, time: $0.time / fraction, progress: progress > 0 ? $0.progress / progress : 0)
                }
                anchor.outgoingCurve = curve.filter { $0.time > fraction }.map {
                    FramingCurvePoint(time: ($0.time - fraction) / (1 - fraction), progress: progress < 1 ? ($0.progress - progress) / (1 - progress) : 0)
                }
            } else {
                // A spring may reverse or hit a zoom/position limit at the cut. Endpoint
                // normalization alone cannot reconstruct the original oscillation in that case.
                let original = left.outgoingTimingSlice.flatMap { $0.matches(left.transform, right.transform) ? $0 : nil }
                let spring = left.outgoingEasing == .spring || right.incomingEasing == .spring
                let slice = original ?? FramingTimingSlice(lower: 0, upper: 1, outgoing: left.outgoingEasing, incoming: right.incomingEasing,
                                                          springSegment: spring ? .init(start: left.transform, end: right.transform) : nil)
                let cut = slice.lower + (slice.upper - slice.lower) * fraction
                points[index].outgoingTimingSlice = slice
                points[index].outgoingTimingSlice?.upper = cut
                anchor.outgoingTimingSlice = slice
                anchor.outgoingTimingSlice?.lower = cut
                if let cutPose = slice.springPose(at: cut) { anchor.transform = cutPose }
            }
        }
        points.append(anchor)
        return points.sorted { $0.time < $1.time }
    }

    /// Retain only each side's interpolation anchors; stale opposite-side keys must not survive.
    func splitFraming(at sourceTime: Double) -> (left: [FramingKeyframe]?, right: [FramingKeyframe]?) {
        var points = framingKeyframes ?? []
        if points.isEmpty {
            let pose = framingTransform(at: sourceTime)
            points = [FramingKeyframe(time: sourceIn, transform: pose), FramingKeyframe(time: sourceOut, transform: pose)]
        }
        points = insertingFramingAnchor(in: points, at: sourceTime)
        var leftBoundary = points.first { abs($0.time - sourceTime) < 1e-9 }!
        var rightBoundary = leftBoundary.independentCopy()
        let link = leftBoundary.linkID ?? UUID()
        leftBoundary.linkID = link
        rightBoundary.linkID = link
        leftBoundary.outgoingCurve = nil
        leftBoundary.outgoingTimingSlice = nil
        return (points.filter { $0.time < sourceTime - 1e-9 } + [leftBoundary],
                [rightBoundary] + points.filter { $0.time > sourceTime + 1e-9 })
    }
}

extension Project {
    private var ambiguousFramingIDs: Set<UUID> {
        Set((clips + overlays.map(\.clip)).map(\.id)).intersection(textClips.map(\.id))
    }

    private var allFramingClips: [Clip] {
        let ambiguous = ambiguousFramingIDs
        return clips + overlays.map(\.clip) + textClips.filter { !ambiguous.contains($0.id) }.map(\.contentFramingClip)
    }

    private var framingLanes: [[Clip]] {
        [clips, overlays.enumerated().sorted {
            $0.element.start == $1.element.start ? $0.offset < $1.offset : $0.element.start < $1.element.start
        }.map { $0.element.clip }] + TextClip.timelineRows(textClips).map { $0.map(\.contentFramingClip) }
    }

    /// Neighbors are lane-local: main array order, or stable overlay start-time order.
    public func framingNeighbor(clipID: UUID, direction: FramingLinkDirection) -> Clip? {
        for lane in framingLanes {
            if let index = lane.firstIndex(where: { $0.id == clipID }) {
                let neighbor = index + (direction == .previous ? -1 : 1)
                return lane.indices.contains(neighbor) ? lane[neighbor] : nil
            }
        }
        return nil
    }

    public func linkedFramingNeighbor(clipID: UUID, direction: FramingLinkDirection) -> Clip? {
        guard let clip = try? visualClip(clipID),
              let neighbor = framingNeighbor(clipID: clipID, direction: direction),
              let point = clip.framingBoundary(direction), let link = point.linkID,
              let peer = neighbor.framingBoundary(direction == .previous ? .next : .previous),
              peer.linkID == link, peer.transform == point.transform else { return nil }
        return neighbor
    }

    /// Opening-project migration only. Regular edits should call normalizeFramingLinks instead.
    public mutating func simplifyFraming() {
        for var clip in allFramingClips {
            for index in (clip.framingKeyframes ?? []).indices where clip.framingKeyframes![index].outgoingCurve != nil {
                clip.framingKeyframes![index].outgoingCurve = nil
                clip.framingKeyframes![index].outgoingTimingSlice = nil
            }
            replaceVisualClip(clip)
        }
        normalizeFramingLinks()
    }

    /// Keep only adjacent end/start pairs, splitting legacy groups without altering poses or timing.
    public mutating func normalizeFramingLinks() {
        var retained: [UUID: [UUID: UUID]] = [:]
        var usedLinks = Set<UUID>()
        for lane in framingLanes {
            for (left, right) in zip(lane, lane.dropFirst()) {
                guard let end = left.framingBoundary(.next), let start = right.framingBoundary(.previous),
                      let oldLink = end.linkID, start.linkID == oldLink, end.transform == start.transform else { continue }
                let link = usedLinks.insert(oldLink).inserted ? oldLink : UUID()
                retained[left.id, default: [:]][end.id] = link
                retained[right.id, default: [:]][start.id] = link
            }
        }
        for var clip in allFramingClips {
            for index in (clip.framingKeyframes ?? []).indices {
                clip.framingKeyframes![index].linkID = retained[clip.id]?[clip.framingKeyframes![index].id]
            }
            replaceVisualClip(clip)
        }
    }

    /// Materializes missing boundary anchors and links the pair as one atomic mutation.
    public mutating func linkFramingBoundary(clipID: UUID, direction: FramingLinkDirection, useOtherTransform: Bool) throws {
        var candidate = self
        var clip = try candidate.visualClip(clipID)
        guard var neighbor = candidate.framingNeighbor(clipID: clipID, direction: direction) else {
            throw ProjectError.invalid("There is no neighboring clip in this lane to link.")
        }
        _ = try candidate.visualClip(neighbor.id)
        func materialize(_ target: inout Clip, direction: FramingLinkDirection) -> UUID {
            if (target.framingKeyframes ?? []).isEmpty {
                let pose = target.framingTransform(at: target.sourceIn)
                target.framingKeyframes = [FramingKeyframe(time: target.sourceIn, transform: pose),
                                          FramingKeyframe(time: target.sourceOut, transform: pose)]
            }
            if let point = target.framingBoundary(direction) { return point.id }
            let time = direction == .previous ? target.sourceIn : target.sourceOut
            target.framingKeyframes = target.insertingFramingAnchor(in: target.framingKeyframes!, at: time)
            return target.framingBoundary(direction)!.id
        }
        let key = materialize(&clip, direction: direction)
        let otherKey = materialize(&neighbor, direction: direction == .previous ? .next : .previous)
        candidate.replaceVisualClip(clip)
        candidate.replaceVisualClip(neighbor)
        try candidate.linkFramingKeyframes(clipID: clipID, keyframeID: key, otherClipID: neighbor.id,
                                          otherKeyframeID: otherKey, useOtherTransform: useOtherTransform)
        self = candidate
    }

    /// Number of other frames sharing this transform, independent of stale single-member IDs.
    public func framingLinkPeerCount(clipID: UUID, keyframeID: UUID) -> Int {
        let visual = allFramingClips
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
        let visual = allFramingClips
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
        guard !ambiguousFramingIDs.contains(id) else {
            throw ProjectError.invalid("Cannot edit framing because a text clip and a visual clip share an identifier.")
        }
        guard let clip = clips.first(where: { $0.id == id }) ?? overlays.first(where: { $0.id == id })?.clip
                ?? textClips.first(where: { $0.id == id })?.contentFramingClip else {
            throw ProjectError.invalid("Select a picture, video, or text clip to edit framing.")
        }
        return clip
    }

    private mutating func replaceVisualClip(_ clip: Clip) {
        if let index = clips.firstIndex(where: { $0.id == clip.id }) { clips[index] = clip }
        else if let index = overlays.firstIndex(where: { $0.id == clip.id }) { overlays[index].clip = clip }
        else if let index = textClips.firstIndex(where: { $0.id == clip.id }) {
            textClips[index].contentFramingKeyframes = clip.framingKeyframes
            textClips[index].contentFramingZoom = clip.zoom == 1 ? nil : clip.zoom
        }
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

    /// Links only one adjacent end/start pair; timing settings remain local to each key.
    public mutating func linkFramingKeyframes(clipID: UUID, keyframeID: UUID, otherClipID: UUID,
                                              otherKeyframeID: UUID, useOtherTransform: Bool) throws {
        let clip = try visualClip(clipID), other = try visualClip(otherClipID)
        let validPair = [FramingLinkDirection.previous, .next].contains { direction in
            framingNeighbor(clipID: clipID, direction: direction)?.id == otherClipID
                && clip.framingBoundary(direction)?.id == keyframeID
                && other.framingBoundary(direction == .previous ? .next : .previous)?.id == otherKeyframeID
        }
        guard validPair,
              let point = clip.framingKeyframes?.first(where: { $0.id == keyframeID }),
              let otherPoint = other.framingKeyframes?.first(where: { $0.id == otherKeyframeID }) else {
            throw ProjectError.invalid("Link a clip's start to the previous clip's end, or its end to the next clip's start in the same lane.")
        }
        var candidate = self
        candidate.normalizeFramingLinks()
        let link = (try candidate.visualClip(clipID)).framingKeyframes?.first { $0.id == keyframeID }?.linkID ?? UUID()
        let pose = useOtherTransform ? otherPoint.transform : point.transform
        for var target in candidate.allFramingClips {
            for index in (target.framingKeyframes ?? []).indices {
                let key = target.framingKeyframes![index]
                if (target.id == clipID && key.id == keyframeID)
                    || (target.id == otherClipID && key.id == otherKeyframeID) {
                    target.framingKeyframes![index].linkID = link
                    target.framingKeyframes![index].transform = pose
                }
            }
            candidate.replaceVisualClip(target)
        }
        try candidate.validate()
        self = candidate
    }

    public mutating func setFramingEasing(clipID: UUID, keyframeID: UUID, incoming: FramingEasing, outgoing: FramingEasing) throws {
        try editFramingKeyframe(clipID: clipID, keyframeID: keyframeID) { clip, index in
            let key = clip.framingKeyframes![index]
            if key.outgoingEasing != outgoing {
                clip.framingKeyframes![index].outgoingCurve = nil
                clip.framingKeyframes![index].outgoingTimingSlice = nil
            }
            if key.incomingEasing != incoming,
               let previous = clip.framingKeyframes!.indices.filter({ clip.framingKeyframes![$0].time < key.time })
                .max(by: { clip.framingKeyframes![$0].time < clip.framingKeyframes![$1].time }) {
                clip.framingKeyframes![previous].outgoingCurve = nil
                clip.framingKeyframes![previous].outgoingTimingSlice = nil
            }
            clip.framingKeyframes![index].incomingEasing = incoming
            clip.framingKeyframes![index].outgoingEasing = outgoing
        }
    }

    public mutating func setFramingCurve(clipID: UUID, keyframeID: UUID, points: [FramingCurvePoint]?) throws {
        try editFramingKeyframe(clipID: clipID, keyframeID: keyframeID) { clip, index in
            clip.framingKeyframes![index].outgoingCurve = points?.sorted { $0.time < $1.time }
            clip.framingKeyframes![index].outgoingTimingSlice = nil
        }
    }

    public mutating func updateFramingKeyframe(clipID: UUID, keyframeID: UUID, transform: FramingTransform) throws {
        var candidate = self
        let clip = try visualClip(clipID)
        guard let point = clip.framingKeyframes?.first(where: { $0.id == keyframeID }) else {
            throw ProjectError.invalid("Select a framing keyframe to edit.")
        }
        for var target in candidate.allFramingClips {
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
            for time in [clip.sourceIn, oldEnd] where !points.contains(where: { abs($0.time - time) <= framingBoundaryTolerance }) {
                points = clip.insertingFramingAnchor(in: points, at: time)
            }
            let newEnd = clip.sourceIn + duration * clip.speed
            let startID = points.filter { abs($0.time - clip.sourceIn) <= framingBoundaryTolerance }
                .min { abs($0.time - clip.sourceIn) < abs($1.time - clip.sourceIn) }?.id
            let endID = points.filter { abs($0.time - oldEnd) <= framingBoundaryTolerance }
                .min { abs($0.time - oldEnd) < abs($1.time - oldEnd) }?.id
            for index in points.indices {
                if points[index].id == startID {
                    points[index].time = clip.sourceIn
                } else if points[index].id == endID {
                    // Pin, rather than multiply, so rounding never pushes the endpoint offscreen.
                    points[index].time = newEnd
                } else if points[index].time >= clip.sourceIn && points[index].time <= oldEnd {
                    points[index].time = clip.sourceIn + (points[index].time - clip.sourceIn) * scale
                } else if points[index].time > oldEnd {
                    points[index].time += newEnd - oldEnd
                }
            }
            clip.framingKeyframes = points.sorted { $0.time < $1.time }
        }
        clip.sourceOut = clip.sourceIn + duration * clip.speed
        candidate.replaceVisualClip(clip)
        candidate.normalizeArtBoundaryLinks()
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
        let mapping = TimeMapping(sourceIn: original.clip.sourceIn, speed: original.clip.speed, start: original.start,
                                  sourceOut: original.clip.sourceOut, reversed: original.clip.isReversed)
        let sourceTime = mapping.sourceTime(atProjectTime: time)
        let frames = original.clip.splitFraming(at: sourceTime)
        var right = original
        right.clip.id = UUID()
        right.start = time
        let fraction = (time - original.start) / original.duration
        candidate.overlays[index].rebaseArtFrames(offset: 0, scale: fraction)
        right.rebaseArtFrames(offset: fraction, scale: 1 - fraction)
        if original.clip.isReversed {
            right.clip.sourceOut = sourceTime
            right.clip.framingKeyframes = frames.left
            candidate.overlays[index].clip.sourceIn = sourceTime
            candidate.overlays[index].clip.framingKeyframes = frames.right
        } else {
            right.clip.sourceIn = sourceTime
            right.clip.framingKeyframes = frames.right
            candidate.overlays[index].clip.sourceOut = sourceTime
            candidate.overlays[index].clip.framingKeyframes = frames.left
        }
        right.clip.fadeIn = 0
        candidate.overlays[index].clip.fadeOut = 0
        right.gifAnimation?.entrance = .none
        candidate.overlays[index].gifAnimation?.exit = .none
        if original.gifAnimation != nil {
            let overlapsGroup = candidate.overlays.contains {
                $0.id != original.id && $0.artTrackGroupID != nil && $0.artTrackGroupID == original.artTrackGroupID &&
                $0.start < original.start + original.duration - 1e-9 &&
                original.start < $0.start + $0.duration - 1e-9
            }
            let groupID = overlapsGroup ? UUID() : (original.artTrackGroupID ?? UUID())
            candidate.overlays[index].artTrackGroupID = groupID
            right.artTrackGroupID = groupID
        }
        candidate.overlays.insert(right, at: index + 1)
        if original.gifAnimation != nil {
            candidate.overlays[index].linkedNextArtID = right.id
        }
        candidate.normalizeArtBoundaryLinks()
        candidate.copyLyrics(from: id, to: right.id)
        try candidate.validate()
        self = candidate
    }

    func validateFraming() throws {
        var links: [UUID: FramingTransform] = [:]
        let ambiguous = ambiguousFramingIDs
        if textClips.contains(where: {
            ambiguous.contains($0.id) && ($0.contentFramingKeyframes?.isEmpty == false || ($0.contentFramingZoom ?? 1) != 1)
        }) {
            throw ProjectError.invalid("Text and visual clips with content framing must have distinct identifiers.")
        }
        let sources = (clips + overlays.map(\.clip)).map { ($0, false) }
            + textClips.map { ($0.contentFramingClip, true) }
        for (clip, isText) in sources {
            let points = (clip.framingKeyframes ?? []).sorted { $0.time < $1.time }
            let item = media.first { $0.id == clip.mediaID }
            guard points.count <= 512, Set(points.map(\.id)).count == points.count,
                  points.allSatisfy({ $0.time.isFinite && $0.time >= 0 && $0.transform.isValid
                      && (isText ? $0.time <= clip.duration + 0.01
                          : item?.kind == .image || $0.time <= (item?.duration ?? 0) + 0.01) }),
                  zip(points, points.dropFirst()).allSatisfy({ $1.time - $0.time > 1e-9 }) else {
                throw ProjectError.invalid("Framing needs distinct finite source times, centers from 0 to 1, zoom from 1 to 8, and rotation from −180 to 180 degrees (maximum 512 frames).")
            }
            for point in points {
                if let curve = point.outgoingCurve {
                    let sorted = curve.sorted { $0.time < $1.time }
                    guard Set(curve.map(\.id)).count == curve.count,
                          curve.allSatisfy({ $0.time.isFinite && $0.progress.isFinite && $0.time > 0 && $0.time < 1 && (0...1).contains($0.progress) }),
                          zip(sorted, sorted.dropFirst()).allSatisfy({ $1.time > $0.time && $1.progress >= $0.progress }) else {
                        throw ProjectError.invalid("Framing curve dots need unique identities, distinct finite times strictly between 0 and 1, and nondecreasing finite progress from 0 to 1.")
                    }
                }
                if let slice = point.outgoingTimingSlice {
                    if let segment = slice.springSegment, !segment.start.isValid || !segment.end.isValid {
                        throw ProjectError.invalid("Invalid spring framing segment.")
                    }
                    guard slice.lower.isFinite, slice.upper.isFinite, slice.lower >= 0,
                          slice.upper <= 1, slice.lower < slice.upper else {
                        throw ProjectError.invalid("Framing timing slices need an increasing finite interval within 0 to 1.")
                    }
                }
                guard let id = point.linkID else { continue }
                if let pose = links[id], pose != point.transform {
                    throw ProjectError.invalid("Linked framing boundaries must have the same transform.")
                }
                links[id] = point.transform
            }
        }
    }
}
