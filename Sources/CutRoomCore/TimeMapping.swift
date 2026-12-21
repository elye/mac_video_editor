import Foundation

/// Constant-speed mapping for validated clips. Conversion does not clamp to trim bounds.
public struct TimeMapping: Sendable {
    public let sourceIn: Double
    public let sourceOut: Double
    public let speed: Double
    public let start: Double
    public let reversed: Bool

    public init(sourceIn: Double, speed: Double = 1, start: Double, sourceOut: Double? = nil, reversed: Bool = false) {
        self.sourceIn = sourceIn
        self.sourceOut = sourceOut ?? sourceIn
        self.speed = speed
        self.start = start
        self.reversed = reversed
    }

    public func sourceTime(atClipTime time: Double) -> Double {
        reversed ? sourceOut - time * speed : sourceIn + time * speed
    }

    public func clipTime(atSourceTime time: Double) -> Double {
        reversed ? (sourceOut - time) / speed : (time - sourceIn) / speed
    }

    public func sourceTime(atProjectTime time: Double) -> Double {
        sourceTime(atClipTime: time - start)
    }

    public func projectTime(atSourceTime time: Double) -> Double {
        start + clipTime(atSourceTime: time)
    }

    /// Editing uses the existing 600-tick schedule, not the selected export frame rate.
    public static func quantized(_ seconds: Double) -> Double {
        (seconds * 600).rounded() / 600
    }
}

extension Clip {
    public func sourceTime(atClipTime time: Double) -> Double {
        TimeMapping(sourceIn: sourceIn, speed: speed, start: 0, sourceOut: sourceOut, reversed: isReversed)
            .sourceTime(atClipTime: time)
    }

    public func clipTime(atSourceTime time: Double) -> Double {
        TimeMapping(sourceIn: sourceIn, speed: speed, start: 0, sourceOut: sourceOut, reversed: isReversed)
            .clipTime(atSourceTime: time)
    }
}

extension ClipTiming {
    public var timeMapping: TimeMapping {
        TimeMapping(sourceIn: clip.sourceIn, speed: clip.speed, start: start,
                    sourceOut: clip.sourceOut, reversed: clip.isReversed)
    }
}
