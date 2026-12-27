import Foundation

enum TimelineRows {
    static func pack<Item>(_ items: [Item], start: (Item) -> Double, end: (Item) -> Double) -> [[Item]] {
        var rows: [[Item]] = []
        for item in items.sorted(by: { start($0) < start($1) }) {
            if let row = rows.firstIndex(where: { ($0.last.map(end) ?? 0) <= start(item) }) {
                rows[row].append(item)
            } else {
                rows.append([item])
            }
        }
        return rows
    }
}

extension AudioClip {
    public static func timelineRows(_ clips: [AudioClip]) -> [[AudioClip]] {
        TimelineRows.pack(clips, start: \.start, end: { $0.start + $0.duration })
    }
}

public enum VideoInsertionPlacement {
    case before, split, after
}

extension Project {
    public var overlayTimelineRows: [[OverlayClip]] {
        let layers = Array(overlays.reversed())
        func disjoint(_ a: OverlayClip, _ b: OverlayClip) -> Bool {
            a.start + a.duration <= b.start + 1e-9 || b.start + b.duration <= a.start + 1e-9
        }
        var groups: [[OverlayClip]] = []
        for art in layers where art.gifAnimation != nil {
            if let id = art.artTrackGroupID,
               let index = groups.firstIndex(where: { $0[0].artTrackGroupID == id && $0.allSatisfy { disjoint($0, art) } }) {
                groups[index].append(art)
            } else {
                groups.append([art])
            }
        }
        var artRows: [[OverlayClip]] = []
        for group in groups {
            if let index = artRows.firstIndex(where: { row in
                row.allSatisfy { existing in group.allSatisfy { disjoint(existing, $0) } }
            }) {
                artRows[index].append(contentsOf: group)
            } else {
                artRows.append(group)
            }
        }
        artRows = artRows.map { $0.sorted { $0.start < $1.start } }
        var insertedArt = false
        var rows: [[OverlayClip]] = []
        for layer in layers {
            if layer.gifAnimation == nil {
                rows.append([layer])
            } else if !insertedArt {
                rows.append(contentsOf: artRows)
                insertedArt = true
            }
        }
        return rows
    }

    public func audioNeighbor(_ id: UUID, direction: FramingLinkDirection) -> AudioClip? {
        for row in AudioClip.timelineRows(audio) {
            guard let index = row.firstIndex(where: { $0.id == id }) else { continue }
            let neighbor = index + (direction == .previous ? -1 : 1)
            return row.indices.contains(neighbor) ? row[neighbor] : nil
        }
        return nil
    }

    public func videoInsertionNeedsChoice(at time: Double) throws -> Bool {
        let timings = schedule
        let end = TimeMapping.quantized(timings.last?.end ?? 0)
        guard time.isFinite, time >= 0, time <= max(end, timings.last?.end ?? 0) else {
            throw ProjectError.invalid("Place the playhead within the main video timeline, or at zero for the first video.")
        }
        let position = TimeMapping.quantized(time)
        guard transition(at: position) == nil else {
            throw ProjectError.invalid("Move the playhead outside the transition overlap before inserting video.")
        }
        if position == end || timings.contains(where: { $0.start == position }) { return false }
        guard timings.contains(where: { position > $0.start && position < $0.end }) else {
            throw ProjectError.invalid("Place the playhead at a cut or inside a video clip to insert.")
        }
        return true
    }

    /// Inserts a normal-speed video or picture without moving absolute audio/overlay placements.
    @discardableResult
    public mutating func insertVideoRange(mediaID: UUID, sourceIn: Double, sourceOut: Double, at time: Double,
                                          placement: VideoInsertionPlacement = .split) throws -> UUID {
        try validate()
        guard let item = media.first(where: { $0.id == mediaID }), item.kind == .video || item.kind == .image,
              sourceIn.isFinite, sourceOut.isFinite, sourceIn >= 0, (item.kind == .image || sourceOut <= item.duration),
              sourceOut - sourceIn >= 1.0 / 600 else {
            throw ProjectError.invalid("Choose a picture or video range at least 1/600 second long; video ranges must stay within the source.")
        }
        let timings = schedule
        let needsChoice = try videoInsertionNeedsChoice(at: time)
        let end = TimeMapping.quantized(timings.last?.end ?? 0)
        let position = TimeMapping.quantized(time)
        var candidate = self
        let index: Int
        if needsChoice, let containing = timings.firstIndex(where: { position > $0.start && position < $0.end }) {
            switch placement {
            case .before:
                guard timings[containing].incoming == nil else {
                    throw ProjectError.invalid("Cannot insert before this clip without removing its incoming transition. Choose Split and Insert instead.")
                }
                index = containing
            case .after:
                guard timings[containing].outgoing == nil else {
                    throw ProjectError.invalid("Cannot insert after this clip without removing its outgoing transition. Choose Split and Insert instead.")
                }
                index = containing + 1
            case .split:
                try candidate.split(at: position)
                index = containing + 1
            }
        } else if position == end {
            index = clips.count
        } else if let boundary = timings.firstIndex(where: { $0.start == position }) {
            index = boundary
        } else {
            throw ProjectError.invalid("Place the playhead at a cut or inside a video clip to insert.")
        }
        var inserted = Clip(mediaID: mediaID, sourceOut: sourceOut)
        inserted.sourceIn = sourceIn
        candidate.clips.insert(inserted, at: index)
        candidate.normalizeFramingLinks()
        try candidate.validate()
        self = candidate
        return inserted.id
    }
}
