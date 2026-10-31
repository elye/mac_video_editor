import Foundation

public enum TransitionStyle: String, Codable, CaseIterable, Sendable {
    case dissolve, dipBlack, dipWhite
    case wipeLeft, wipeRight, wipeUp, wipeDown
    case slideLeft, slideRight, slideUp, slideDown
    case pushLeft, pushRight, pushUp, pushDown
    case irisOpen, irisClose, blurDissolve, pixelDissolve

    public var name: String {
        switch self {
        case .dissolve: return "Cross Dissolve"
        case .dipBlack: return "Dip to Black"
        case .dipWhite: return "Dip to White"
        case .wipeLeft: return "Wipe from Left"
        case .wipeRight: return "Wipe from Right"
        case .wipeUp: return "Wipe from Bottom"
        case .wipeDown: return "Wipe from Top"
        case .slideLeft: return "Slide from Left"
        case .slideRight: return "Slide from Right"
        case .slideUp: return "Slide from Bottom"
        case .slideDown: return "Slide from Top"
        case .pushLeft: return "Push from Left"
        case .pushRight: return "Push from Right"
        case .pushUp: return "Push from Bottom"
        case .pushDown: return "Push from Top"
        case .irisOpen: return "Iris Open"
        case .irisClose: return "Iris Close"
        case .blurDissolve: return "Blur Dissolve"
        case .pixelDissolve: return "Pixel Dissolve"
        }
    }
}

public enum TransitionAudio: String, Codable, CaseIterable, Sendable {
    case equalPower, linear, cut

    public var name: String {
        switch self {
        case .equalPower: return "Equal Power"
        case .linear: return "Linear"
        case .cut: return "Cut at Midpoint"
        }
    }

    public func gain(progress: Double, incoming: Bool) -> Double {
        let fraction = max(0, min(1, progress))
        switch self {
        case .equalPower: return incoming ? sin(fraction * .pi / 2) : cos(fraction * .pi / 2)
        case .linear: return incoming ? fraction : 1 - fraction
        case .cut: return incoming ? (fraction >= 0.5 ? 1 : 0) : (fraction >= 0.5 ? 0 : 1)
        }
    }
}

public struct ClipTransition: Identifiable, Codable, Equatable, Sendable {
    public var id = UUID()
    public var from: UUID
    public var to: UUID
    public var style: TransitionStyle
    public var durationFrames: Int
    public var audio: TransitionAudio = .equalPower
    public var duration: Double { Double(durationFrames) / 30 }

    public init(from: UUID, to: UUID, style: TransitionStyle = .dissolve, durationFrames: Int = 15) {
        self.from = from
        self.to = to
        self.style = style
        self.durationFrames = durationFrames
    }
}

public struct ClipTiming: Sendable {
    public let clip: Clip
    public let start: Double
    public let duration: Double
    public let incoming: ClipTransition?
    public let outgoing: ClipTransition?
    public var end: Double { start + duration }
}

extension Project {
    public var schedule: [ClipTiming] {
        var position = 0.0
        return clips.map { clip in
            let incoming = transitions.first { $0.to == clip.id }
            let outgoing = transitions.first { $0.from == clip.id }
            let duration = (clip.duration * 600).rounded() / 600
            let timing = ClipTiming(clip: clip, start: position, duration: duration, incoming: incoming, outgoing: outgoing)
            position = ((position + duration - (outgoing?.duration ?? 0)) * 600).rounded() / 600
            return timing
        }
    }

    public func maximumTransitionFrames(after id: UUID) -> Int {
        guard let index = clips.firstIndex(where: { $0.id == id }), index + 1 < clips.count else { return 0 }
        let duration = min(clips[index].duration, clips[index + 1].duration)
        guard duration.isFinite, duration > 0 else { return 0 }
        return Int(min(Double(Int32.max), floor(duration * 15 + 0.000001)))
    }

    public func activeClips(at time: Double) -> [Clip] {
        schedule.filter { time >= $0.start && time < $0.end }.map(\.clip)
    }

    public func transition(at time: Double) -> ClipTransition? {
        schedule.first { timing in
            guard let incoming = timing.incoming else { return false }
            return time >= timing.start && time < timing.start + incoming.duration
        }?.incoming
    }

    public mutating func removeOrphanedTransitions() {
        let pairs = zip(clips, clips.dropFirst()).map { ($0.id, $1.id) }
        transitions.removeAll { boundary in !pairs.contains { $0.0 == boundary.from && $0.1 == boundary.to } }
    }
}