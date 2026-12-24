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

extension Project {
    public func audioNeighbor(_ id: UUID, direction: FramingLinkDirection) -> AudioClip? {
        for row in AudioClip.timelineRows(audio) {
            guard let index = row.firstIndex(where: { $0.id == id }) else { continue }
            let neighbor = index + (direction == .previous ? -1 : 1)
            return row.indices.contains(neighbor) ? row[neighbor] : nil
        }
        return nil
    }

    /// Inserts a normal-speed video or virtual picture range without moving absolute audio/overlay placements.
    /// Interior insertions split the existing clip; transition overlaps are never cut or removed.
    @discardableResult
    public mutating func insertVideoRange(mediaID: UUID, sourceIn: Double, sourceOut: Double, at time: Double) throws -> UUID {
        try validate()
        guard let item = media.first(where: { $0.id == mediaID }), item.kind != .audio,
              sourceIn.isFinite, sourceOut.isFinite, sourceIn >= 0, (item.kind == .image || sourceOut <= item.duration),
              sourceOut - sourceIn >= 1.0 / 600 else {
            throw ProjectError.invalid("Choose a picture or video range at least 1/600 second long; video ranges must stay within the source.")
        }
        let timings = schedule
        let end = timings.last?.end ?? 0
        guard time.isFinite, time >= 0, time <= end else {
            throw ProjectError.invalid("Place the playhead within the main video timeline, or at zero for the first video.")
        }
        let position = TimeMapping.quantized(time)
        guard transition(at: position) == nil else {
            throw ProjectError.invalid("Move the playhead outside the transition overlap before inserting video.")
        }
        var candidate = self
        let index: Int
        if position == end {
            index = clips.count
        } else if let boundary = timings.firstIndex(where: { $0.start == position }) {
            index = boundary
        } else if let containing = timings.firstIndex(where: { position > $0.start && position < $0.end }) {
            try candidate.split(at: position)
            index = containing + 1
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
