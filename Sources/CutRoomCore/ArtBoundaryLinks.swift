import Foundation

extension OverlayClip {
    public func artBoundaryMatches(_ other: OverlayClip, direction: FramingLinkDirection) -> Bool {
        let a = artPose(at: direction == .previous ? 0 : 1)
        let b = other.artPose(at: direction == .previous ? 1 : 0)
        return abs(a.x - b.x) < 1e-10 && abs(a.y - b.y) < 1e-10 &&
            abs(a.width - b.width) < 1e-10 && abs(a.height - b.height) < 1e-10 &&
            abs(a.rotation - b.rotation) < 1e-10
    }

    public mutating func setArtBoundaryPose(_ pose: ArtPose, at time: Double) throws {
        guard gifAnimation != nil, (time == 0 || time == 1), pose.valid else {
            throw ProjectError.invalid("Choose a valid Start or End art frame.")
        }
        let oppositeTime = 1 - time
        let opposite = artPose(at: oppositeTime)
        try assignArtBoundaryPose(pose, at: time)
        if artPose(at: oppositeTime) != opposite { try assignArtBoundaryPose(opposite, at: oppositeTime) }
    }

    private mutating func assignArtBoundaryPose(_ pose: ArtPose, at time: Double) throws {
        guard var frame = editableArtFrames.first(where: { $0.time == time }) else {
            throw ProjectError.invalid("Art boundary frame not found.")
        }
        frame.pose = pose
        setArtFrame(frame)
    }
}

extension Project {
    public func artNeighbor(_ id: UUID, direction: FramingLinkDirection) -> OverlayClip? {
        for row in overlayTimelineRows where row.first?.gifAnimation != nil {
            guard let index = row.firstIndex(where: { $0.id == id }) else { continue }
            let neighbor = index + (direction == .previous ? -1 : 1)
            return row.indices.contains(neighbor) ? row[neighbor] : nil
        }
        return nil
    }

    public mutating func setArtBoundaryLink(_ id: UUID, direction: FramingLinkDirection, linked: Bool, useOther: Bool = false) throws {
        guard let neighbor = artNeighbor(id, direction: direction),
              let i = overlays.firstIndex(where: { $0.id == id }),
              let j = overlays.firstIndex(where: { $0.id == neighbor.id }) else {
            throw ProjectError.invalid("No neighboring art on this row.")
        }
        let left = direction == .previous ? j : i, right = direction == .previous ? i : j
        if linked && !overlays[i].artBoundaryMatches(overlays[j], direction: direction) {
            let target = useOther ? i : j, source = useOther ? j : i
            let pose = overlays[source].artPose(at: target == left ? 0 : 1)
            try overlays[target].setArtBoundaryPose(pose, at: target == left ? 1 : 0)
        }
        overlays[left].linkedNextArtID = linked ? overlays[right].id : nil
    }

    public mutating func syncArtBoundaries(from id: UUID) throws {
        guard let source = overlays.first(where: { $0.id == id }) else { return }
        for i in overlays.indices {
            if source.linkedNextArtID == overlays[i].id && !source.artBoundaryMatches(overlays[i], direction: .next) {
                try overlays[i].setArtBoundaryPose(source.artPose(at: 1), at: 0)
            } else if overlays[i].linkedNextArtID == id && !source.artBoundaryMatches(overlays[i], direction: .previous) {
                try overlays[i].setArtBoundaryPose(source.artPose(at: 0), at: 1)
            }
        }
    }

    public mutating func normalizeArtBoundaryLinks() {
        guard overlays.contains(where: { $0.linkedNextArtID != nil }) else { return }
        var valid = Set<UUID>()
        for row in overlayTimelineRows where row.first?.gifAnimation != nil {
            for (a, b) in zip(row, row.dropFirst()) where a.linkedNextArtID == b.id && a.artBoundaryMatches(b, direction: .next) {
                valid.insert(a.id)
            }
        }
        for i in overlays.indices where overlays[i].linkedNextArtID != nil && !valid.contains(overlays[i].id) {
            overlays[i].linkedNextArtID = nil
        }
    }
}
