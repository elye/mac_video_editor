import Foundation

extension TextClip {
    public static func timelineRows(_ clips: [TextClip]) -> [[TextClip]] {
        var rows: [[TextClip]] = []
        for clip in clips.sorted(by: { $0.start < $1.start }) {
            if let row = rows.firstIndex(where: { ($0.last?.end ?? 0) <= clip.start }) { rows[row].append(clip) }
            else { rows.append([clip]) }
        }
        return rows
    }

    // Compare the visible text size, not the zoom multiplier of a legacy base font.
    public func boundaryMatches(_ other: TextClip, direction: FramingLinkDirection) -> Bool {
        let a = pose(at: direction == .previous ? 0 : duration)
        let b = other.pose(at: direction == .previous ? other.duration : 0)
        return abs(a.x - b.x) < 1e-10 && abs(a.y - b.y) < 1e-10 && abs(a.rotation - b.rotation) < 1e-10 &&
            abs(a.zoom * size - b.zoom * other.size) < 1e-10
    }

    fileprivate mutating func copyBoundary(from source: TextClip, direction: FramingLinkDirection) throws {
        guard !boundaryMatches(source, direction: direction) else { return }
        var pose = source.pose(at: direction == .previous ? source.duration : 0)
        pose.zoom *= source.size / size
        guard (0.1...10).contains(pose.zoom) else {
            throw ProjectError.invalid("This frame's size is outside the neighboring title's size range.")
        }
        try setBoundaryPose(pose, at: direction == .previous ? 0 : duration)
    }

    public mutating func setBoundaryPose(_ pose: TextPose, at time: Double) throws {
        guard time == 0 || time == duration else { throw ProjectError.invalid("Choose a Start or End text frame.") }
        let oppositeTime = time == 0 ? duration : 0
        let opposite = self.pose(at: oppositeTime)
        try assignBoundaryPose(pose, at: time)
        if self.pose(at: oppositeTime) != opposite { try assignBoundaryPose(opposite, at: oppositeTime) }
    }

    private mutating func assignBoundaryPose(_ pose: TextPose, at time: Double) throws {
        guard let key = editableFrames.first(where: { $0.time == time }) else { throw ProjectError.invalid("Text boundary not found.") }
        try materializeFrame(id: key.id)
        guard let i = keyframes.firstIndex(where: { $0.id == key.id }) else { throw ProjectError.invalid("Text boundary not found.") }
        keyframes[i].pose = pose
    }
}

extension Project {
    public func textNeighbor(_ id: UUID, direction: FramingLinkDirection) -> TextClip? {
        for row in TextClip.timelineRows(textClips) {
            guard let index = row.firstIndex(where: { $0.id == id }) else { continue }
            let neighbor = index + (direction == .previous ? -1 : 1)
            return row.indices.contains(neighbor) ? row[neighbor] : nil
        }
        return nil
    }

    public mutating func setTextBoundaryLink(_ id: UUID, direction: FramingLinkDirection, linked: Bool, useOther: Bool = false) throws {
        guard let neighbor = textNeighbor(id, direction: direction),
              let i = textClips.firstIndex(where: { $0.id == id }),
              let j = textClips.firstIndex(where: { $0.id == neighbor.id }) else { throw ProjectError.invalid("No neighboring title on this row.") }
        let left = direction == .previous ? j : i, right = direction == .previous ? i : j
        if linked {
            let target = useOther ? i : j, source = useOther ? j : i
            let original = textClips[source]
            try textClips[target].copyBoundary(from: original, direction: target == left ? .next : .previous)
        }
        textClips[left].linkedNextTextID = linked ? textClips[right].id : nil
    }

    public mutating func syncTextBoundaries(from id: UUID) throws {
        guard let source = textClips.first(where: { $0.id == id }) else { return }
        for i in textClips.indices {
            if source.linkedNextTextID == textClips[i].id { try textClips[i].copyBoundary(from: source, direction: .previous) }
            else if textClips[i].linkedNextTextID == id { try textClips[i].copyBoundary(from: source, direction: .next) }
        }
    }

    public mutating func normalizeTextBoundaryLinks() {
        guard textClips.contains(where: { $0.linkedNextTextID != nil }) else { return }
        let rows = TextClip.timelineRows(textClips)
        var valid = Set<UUID>()
        for row in rows {
            for (a, b) in zip(row, row.dropFirst()) where a.linkedNextTextID == b.id && a.boundaryMatches(b, direction: .next) {
                valid.insert(a.id)
            }
        }
        for i in textClips.indices where textClips[i].linkedNextTextID != nil && !valid.contains(textClips[i].id) {
            textClips[i].linkedNextTextID = nil
        }
    }
}
