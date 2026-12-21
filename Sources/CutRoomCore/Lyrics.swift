import Foundation

public struct LyricCue: Identifiable, Codable, Equatable, Sendable {
    public var id = UUID()
    public var start: Double
    public var end: Double
    public var text: String

    public init(start: Double, end: Double, text: String) {
        self.start = start
        self.end = end
        self.text = text
    }
}

public enum LyricPosition: String, Codable, CaseIterable, Sendable {
    case center = "Center", bottom = "Lower Third"
}

public enum LyricText {
    public static func groupWords(_ words: [LyricCue]) -> [LyricCue] {
        var result: [LyricCue] = []
        var current: LyricCue?
        var count = 0
        for word in words.sorted(by: { $0.start < $1.start }) where word.end > word.start && !word.text.isEmpty {
            if let line = current, word.start - line.end > 0.7 || line.text.count + word.text.count > 42 || count >= 8 || word.end - line.start > 5 {
                var finished = line
                finished.end = min(finished.end, word.start)
                if finished.end > finished.start { result.append(finished) }
                current = nil
                count = 0
            }
            if current == nil { current = LyricCue(start: word.start, end: word.end, text: String(word.text.prefix(240))) }
            else if var line = current {
                line.text += " " + word.text
                line.end = max(line.end, word.end)
                current = line
            }
            count += 1
        }
        if let current { result.append(current) }
        return result
    }

    public static func parseLRC(_ text: String, duration: Double) throws -> [LyricCue] {
        guard text.utf8.count <= 1_000_000, duration.isFinite, duration > 0 else { throw ProjectError.invalid("The lyric file is too large or the source duration is invalid.") }
        let timestamp = try NSRegularExpression(pattern: #"\[(\d+):(\d{2}(?:\.\d{1,3})?)\]"#)
        let offsetPattern = try NSRegularExpression(pattern: #"\[offset:([+-]?\d+)\]"#, options: .caseInsensitive)
        let full = text as NSString
        let offsetMatch = offsetPattern.firstMatch(in: text, range: NSRange(location: 0, length: full.length))
        let offset = offsetMatch.flatMap { Double(full.substring(with: $0.range(at: 1))) }.map { $0 / 1000 } ?? 0
        var entries: [(time: Double, text: String)] = []
        for line in text.components(separatedBy: .newlines) {
            let value = line as NSString
            let matches = timestamp.matches(in: line, range: NSRange(location: 0, length: value.length))
            guard let last = matches.last else { continue }
            let content = value.substring(from: NSMaxRange(last.range)).trimmingCharacters(in: .whitespacesAndNewlines)
            for match in matches {
                guard let minutes = Double(value.substring(with: match.range(at: 1))), let seconds = Double(value.substring(with: match.range(at: 2))), seconds < 60 else {
                    throw ProjectError.invalid("Invalid LRC timestamp.")
                }
                let time = max(0, minutes * 60 + seconds + offset)
                if time < duration { entries.append((time, content)) }
            }
        }
        entries.sort { $0.time < $1.time }
        var cues: [LyricCue] = []
        for (index, entry) in entries.enumerated() {
            let end = index + 1 < entries.count ? entries[index + 1].time : duration
            guard end > entry.time else { throw ProjectError.invalid("The LRC file has duplicate timestamps.") }
            if !entry.text.isEmpty { cues.append(LyricCue(start: entry.time, end: end, text: entry.text)) }
        }
        guard !cues.isEmpty else { throw ProjectError.invalid("No timed lyric lines were found in this LRC file.") }
        return cues
    }
}

public struct LyricTrack: Identifiable, Codable, Equatable, Sendable {
    public var id = UUID()
    public var clipID: UUID
    public var cues: [LyricCue]
    public var enabled = true
    public var position: LyricPosition = .bottom
    public var fontScale: Double = 0.045

    public init(clipID: UUID, cues: [LyricCue] = []) {
        self.clipID = clipID
        self.cues = cues
    }
}

public struct LyricSource: Sendable {
    public let clipID: UUID
    public let mediaID: UUID
    public let start: Double
    public let sourceIn: Double
    public let sourceOut: Double
    public let speed: Double
    public let reversed: Bool
}

public struct TimedLyric: Sendable {
    public let trackID: UUID
    public let cue: LyricCue
    public let start: Double
    public let end: Double
    public let position: LyricPosition
    public let fontScale: Double
}

extension Project {
    public var lyricSources: [LyricSource] {
        schedule.map { LyricSource(clipID: $0.clip.id, mediaID: $0.clip.mediaID, start: $0.start, sourceIn: $0.clip.sourceIn, sourceOut: $0.clip.sourceOut, speed: $0.clip.speed, reversed: $0.clip.isReversed) }
        + audio.map { LyricSource(clipID: $0.id, mediaID: $0.mediaID, start: $0.start, sourceIn: $0.sourceIn, sourceOut: $0.sourceOut, speed: 1, reversed: false) }
        + overlays.map { LyricSource(clipID: $0.id, mediaID: $0.clip.mediaID, start: $0.start, sourceIn: $0.clip.sourceIn, sourceOut: $0.clip.sourceOut, speed: $0.clip.speed, reversed: $0.clip.isReversed) }
    }

    public var timedLyrics: [TimedLyric] {
        lyrics.filter(\.enabled).flatMap { track -> [TimedLyric] in
            guard let source = lyricSources.first(where: { $0.clipID == track.clipID }) else { return [] }
            let mapping = TimeMapping(sourceIn: source.sourceIn, speed: source.speed, start: source.start,
                                       sourceOut: source.sourceOut, reversed: source.reversed)
            return track.cues.compactMap { cue in
                let first = mapping.projectTime(atSourceTime: max(cue.start, source.sourceIn))
                let last = mapping.projectTime(atSourceTime: min(cue.end, source.sourceOut))
                let start = max(0, min(first, last))
                let end = min(duration, max(first, last))
                guard end > start else { return nil }
                return TimedLyric(trackID: track.id, cue: cue, start: start, end: end, position: track.position, fontScale: track.fontScale)
            }
        }
    }

    public mutating func copyLyrics(from original: UUID, to duplicate: UUID) {
        guard var track = lyrics.first(where: { $0.clipID == original }) else { return }
        track.id = UUID()
        track.clipID = duplicate
        lyrics.append(track)
    }

    public mutating func removeOrphanedLyrics() {
        let identifiers = Set(lyricSources.map(\.clipID))
        lyrics.removeAll { !identifiers.contains($0.clipID) }
    }

    func validateLyrics() throws {
        guard Set(lyrics.map(\.id)).count == lyrics.count, Set(lyrics.map(\.clipID)).count == lyrics.count else {
            throw ProjectError.invalid("A clip can have only one lyric track.")
        }
        for track in lyrics {
            guard let source = lyricSources.first(where: { $0.clipID == track.clipID }),
                  let media = media.first(where: { $0.id == source.mediaID }),
                  track.fontScale.isFinite, (0.02...0.1).contains(track.fontScale), track.cues.count <= 2000,
                  Set(track.cues.map(\.id)).count == track.cues.count else {
                throw ProjectError.invalid("Invalid lyric source, text size, or cue count (maximum 2000 per clip).")
            }
            let sorted = track.cues.sorted { $0.start < $1.start }
            guard sorted.allSatisfy({ $0.start.isFinite && $0.end.isFinite && $0.start >= 0 && $0.end > $0.start && $0.end <= media.duration + 0.01 && $0.text.count <= 240 && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
                  zip(sorted, sorted.dropFirst()).allSatisfy({ $0.end <= $1.start + 0.000001 }) else {
                throw ProjectError.invalid("Lyrics need non-overlapping source times within the media and 1-240 characters per line.")
            }
        }
    }
}