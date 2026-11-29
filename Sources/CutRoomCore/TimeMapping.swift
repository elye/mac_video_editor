import Foundation

/// Constant-speed mapping for validated clips. Conversion does not clamp to trim bounds.
public struct TimeMapping: Sendable {
    public let sourceIn: Double
    public let speed: Double
    public let start: Double

    public init(sourceIn: Double, speed: Double = 1, start: Double) {
        self.sourceIn = sourceIn
        self.speed = speed
        self.start = start
    }

    public func sourceTime(atClipTime time: Double) -> Double {
        sourceIn + time * speed
    }

    public func clipTime(atSourceTime time: Double) -> Double {
        (time - sourceIn) / speed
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

extension ClipTiming {
    public var timeMapping: TimeMapping {
        TimeMapping(sourceIn: clip.sourceIn, speed: clip.speed, start: start)
    }
}
