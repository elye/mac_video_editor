import Foundation

public enum OverlayBlend: String, Codable, CaseIterable, Sendable {
    case normal = "Normal", screen = "Screen", multiply = "Multiply", add = "Add"
}

public enum OverlaySplit: String, Codable, CaseIterable, Sendable {
    case none, left, right, top, bottom
}

public enum OverlayPreset: String, CaseIterable, Sendable {
    case topLeft = "Top Left", topRight = "Top Right", bottomLeft = "Bottom Left", bottomRight = "Bottom Right"
    case full = "Full Frame", left = "Split Left", right = "Split Right", top = "Split Top", bottom = "Split Bottom"
}

public struct ArtPose: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public var rotation: Double

    public init(x: Double, y: Double, width: Double, height: Double, rotation: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height; self.rotation = rotation
    }

    var valid: Bool {
        [x, y, width, height, rotation].allSatisfy(\.isFinite) &&
        (0...1).contains(x) && (0...1).contains(y) && (0.05...1).contains(width) &&
        (0.05...1).contains(height) && (-180...180).contains(rotation)
    }
}

public struct ArtKeyframe: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    /// Fraction of the clip duration. Frames outside 0...1 preserve paths across splits.
    public var time: Double
    public var pose: ArtPose
    public var arrive: FramingEasing
    public var depart: FramingEasing

    public init(id: UUID = UUID(), time: Double, pose: ArtPose,
                arrive: FramingEasing = .ease, depart: FramingEasing = .ease) {
        self.id = id; self.time = time; self.pose = pose; self.arrive = arrive; self.depart = depart
    }
}

public struct OverlayClip: Identifiable, Codable, Equatable, Sendable {
    public var clip: Clip
    public var id: UUID { clip.id }
    public var start: Double = 0
    public var x: Double = 0.65
    public var y: Double = 0.05
    public var width: Double = 0.3
    public var height: Double = 0.3
    public var opacity: Double = 1
    public var rotation: Double = 0
    public var fill: Bool = false
    public var blend: OverlayBlend = .normal
    public var split: OverlaySplit = .none
    public var gifAnimation: GIFAnimation?
    public var artKeyframes: [ArtKeyframe]?
    public var artTrackGroupID: UUID?
    public var linkedNextArtID: UUID?
    public var duration: Double { clip.duration }

    public var artPose: ArtPose { ArtPose(x: x, y: y, width: width, height: height, rotation: rotation) }

    public func artPose(at fraction: Double) -> ArtPose {
        guard let keys = artKeyframes, let first = keys.first, let last = keys.last else { return artPose }
        guard fraction > first.time else { return first.pose }
        guard let index = keys.firstIndex(where: { $0.time >= fraction }) else { return last.pose }
        let a = keys[index - 1], b = keys[index]
        if fraction == b.time { return b.pose }
        let progress = FramingEasing.progress((fraction - a.time) / (b.time - a.time), outgoing: a.depart, incoming: b.arrive)
        func mix(_ a: Double, _ b: Double, _ range: ClosedRange<Double>) -> Double {
            min(range.upperBound, max(range.lowerBound, a + (b - a) * progress))
        }
        return ArtPose(x: mix(a.pose.x, b.pose.x, 0...1), y: mix(a.pose.y, b.pose.y, 0...1),
                       width: mix(a.pose.width, b.pose.width, 0.05...1), height: mix(a.pose.height, b.pose.height, 0.05...1),
                       rotation: mix(a.pose.rotation, b.pose.rotation, -180...180))
    }

    public var editableArtFrames: [ArtKeyframe] {
        let keys = artKeyframes ?? []
        var frames = keys.filter { (0...1).contains($0.time) }
        var bytes = id.uuid
        for time in [0.0, 1.0] where !frames.contains(where: { $0.time == time }) {
            while keys.contains(where: { $0.id == UUID(uuid: bytes) }) || frames.contains(where: { $0.id == UUID(uuid: bytes) }) {
                bytes.15 &+= 1
                if bytes.15 == 0 { bytes.14 &+= 1 }
            }
            let frame = ArtKeyframe(id: UUID(uuid: bytes), time: time, pose: artPose(at: time))
            if time == 0 { frames.insert(frame, at: 0) } else { frames.append(frame) }
        }
        return frames
    }

    public mutating func setArtFrame(_ frame: ArtKeyframe) {
        var keys = artKeyframes ?? []
        if let index = keys.firstIndex(where: { $0.id == frame.id || abs($0.time - frame.time) < 1e-10 }) {
            keys[index] = frame
        } else {
            keys.append(frame)
        }
        artKeyframes = keys.sorted { $0.time < $1.time }
    }

    public mutating func rebaseArtFrames(offset: Double, scale: Double) {
        artKeyframes = artKeyframes?.map {
            var frame = $0
            frame.time = ($0.time - offset) / scale
            return frame
        }
    }

    public init(mediaID: UUID, sourceOut: Double) {
        clip = Clip(mediaID: mediaID, sourceOut: sourceOut)
        clip.volume = 0
    }

    public mutating func apply(_ preset: OverlayPreset) {
        split = .none
        rotation = 0
        width = 0.3
        height = 0.3
        switch preset {
        case .topLeft: x = 0.05; y = 0.05
        case .topRight: x = 0.65; y = 0.05
        case .bottomLeft: x = 0.05; y = 0.65
        case .bottomRight: x = 0.65; y = 0.65
        case .full: x = 0; y = 0; width = 1; height = 1
        case .left: x = 0; y = 0; width = 0.5; height = 1; split = .left
        case .right: x = 0.5; y = 0; width = 0.5; height = 1; split = .right
        case .top: x = 0; y = 0; width = 1; height = 0.5; split = .top
        case .bottom: x = 0; y = 0.5; width = 1; height = 0.5; split = .bottom
        }
    }
}