import Foundation

struct FrameValueChange {
    let amount: Double
    let scaled: Bool
    let range: ClosedRange<Double>
    let original: Double
    let target: Double

    init(values: [Double], from old: Double, to new: Double, range: ClosedRange<Double>, scaled: Bool = false) throws {
        guard old.isFinite, new.isFinite, !scaled || old > 0 else {
            throw ProjectError.invalid("Choose a valid frame position or size.")
        }
        self.scaled = scaled
        self.range = range
        original = old
        if scaled {
            let lower = values.map { range.lowerBound / $0 }.max() ?? 1
            let upper = values.map { range.upperBound / $0 }.min() ?? 1
            amount = min(upper, max(lower, new / old))
        } else {
            let lower = values.map { range.lowerBound - $0 }.max() ?? 0
            let upper = values.map { range.upperBound - $0 }.min() ?? 0
            amount = min(upper, max(lower, new - old))
        }
        let requested = scaled ? new / old : new - old
        target = amount == requested ? new : (scaled ? old * amount : old + amount)
    }

    func apply(_ value: Double) -> Double {
        if value == original { return min(range.upperBound, max(range.lowerBound, target)) }
        return min(range.upperBound, max(range.lowerBound, scaled ? value * amount : value + amount))
    }
}

extension OverlayClip {
    public mutating func applyPoseToAllFrames(from original: ArtPose, to proposed: ArtPose) throws {
        let frames = editableArtFrames
        let poses = (artKeyframes ?? []).map(\.pose) + frames.map(\.pose)
        let x = try FrameValueChange(values: poses.map(\.x), from: original.x, to: proposed.x, range: 0...1)
        let y = try FrameValueChange(values: poses.map(\.y), from: original.y, to: proposed.y, range: 0...1)
        let width = try FrameValueChange(values: poses.map(\.width), from: original.width, to: proposed.width, range: 0.05...1, scaled: true)
        let height = try FrameValueChange(values: poses.map(\.height), from: original.height, to: proposed.height, range: 0.05...1, scaled: true)
        let rotation = try FrameValueChange(values: poses.map(\.rotation), from: original.rotation, to: proposed.rotation, range: -180...180)
        var copy = self
        for frame in frames where frame.time == 0 || frame.time == 1 { copy.setArtFrame(frame) }
        copy.artKeyframes = copy.artKeyframes?.map {
            var frame = $0
            frame.pose = ArtPose(x: x.apply(frame.pose.x), y: y.apply(frame.pose.y),
                                 width: width.apply(frame.pose.width), height: height.apply(frame.pose.height),
                                 rotation: rotation.apply(frame.pose.rotation))
            return frame
        }
        self = copy
    }
}
