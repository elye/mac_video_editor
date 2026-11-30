import Foundation

public enum TextAnimation: String, Codable, CaseIterable, Sendable {
    case none, fade, slideUp, pop
}

public enum TextColor: String, Codable, CaseIterable, Sendable {
    case white, yellow, black
}

public struct TextPose: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var zoom: Double
    /// Clockwise degrees in the top-left-origin viewer.
    public var rotation: Double

    public init(x: Double = 0.5, y: Double = 0.5, zoom: Double = 1, rotation: Double = 0) {
        self.x = x; self.y = y; self.zoom = zoom; self.rotation = rotation
    }

    fileprivate var valid: Bool {
        (0...1).contains(x) && (0...1).contains(y) && (0.1...10).contains(zoom) && (-360...360).contains(rotation)
    }
}

public struct TextKeyframe: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var time: Double
    public var pose: TextPose
    public var enter: TextAnimation
    public var exit: TextAnimation

    public init(id: UUID = UUID(), time: Double, pose: TextPose, enter: TextAnimation = .none, exit: TextAnimation = .none) {
        self.id = id; self.time = time; self.pose = pose; self.enter = enter; self.exit = exit
    }
}

public struct TextPresentation: Equatable, Sendable {
    public var pose: TextPose
    public var opacity: Double
}

/// Independent project-time title. Position is its center, normalized from the top left.
public struct TextClip: Identifiable, Codable, Equatable, Sendable {
    public var id = UUID()
    public var text = "Text"
    public var start: Double
    public var duration: Double
    public var x = 0.5
    public var y = 0.5
    public var size = 0.08
    public var color: TextColor = .white
    public var animation: TextAnimation = .none
    public var zoom = 1.0
    public var rotation = 0.0
    public var keyframes: [TextKeyframe] = []

    // At a split retain the neighboring interpolation/effect spans, not a second entrance.
    private struct Continuation: Codable, Equatable, Sendable {
        var lead: Double
        var tail: Double
        var before: [TextKeyframe]
        var after: [TextKeyframe]
    }
    private var continuation: Continuation?

    /// Latest permitted project-time endpoint, including titles on the standalone black canvas.
    public static let maximumEnd: Double = 24 * 60 * 60

    public init(start: Double, duration: Double) {
        self.start = start
        self.duration = duration
    }

    public var end: Double { start + duration }

    // Older titles and split segments may have no local key. Offer a stable editing
    // handle without altering their saved motion or split continuation on selection.
    public var editableFrames: [TextKeyframe] {
        guard keyframes.isEmpty else { return keyframes }
        let time = duration / 2
        let neighbors = motionKeys
        let inherited = neighbors.min { abs($0.time - time) < abs($1.time - time) }
        var bytes = id.uuid
        // A split may retain this title's original center dot outside its local range.
        while neighbors.contains(where: { $0.id == UUID(uuid: bytes) }) { bytes.15 &+= 1 }
        return [TextKeyframe(id: UUID(uuid: bytes), time: time, pose: pose(at: time), enter: inherited?.enter ?? animation,
                             exit: inherited?.exit ?? (animation == .fade ? .fade : .none))]
    }

    public mutating func materializeCenterFrame() {
        if keyframes.isEmpty { keyframes = editableFrames }
    }

    public mutating func resetAppearance() {
        let centerID = keyframes.contains { $0.id == id } ? id : editableFrames.min { abs($0.time - duration / 2) < abs($1.time - duration / 2) }?.id ?? id
        continuation = nil
        animation = .none
        x = 0.5; y = 0.5; rotation = 0; zoom = 1; size = 0.08; color = .white
        keyframes = [TextKeyframe(id: centerID, time: duration / 2, pose: TextPose())]
    }

    private var motionKeys: [TextKeyframe] {
        guard let continuation else { return keyframes }
        return continuation.before + keyframes + continuation.after
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        text = try c.decode(String.self, forKey: .text)
        start = try c.decode(Double.self, forKey: .start)
        duration = try c.decode(Double.self, forKey: .duration)
        x = try c.decode(Double.self, forKey: .x)
        y = try c.decode(Double.self, forKey: .y)
        size = try c.decode(Double.self, forKey: .size)
        color = try c.decode(TextColor.self, forKey: .color)
        animation = try c.decode(TextAnimation.self, forKey: .animation)
        zoom = try c.decodeIfPresent(Double.self, forKey: .zoom) ?? 1
        rotation = try c.decodeIfPresent(Double.self, forKey: .rotation) ?? 0
        keyframes = try c.decodeIfPresent([TextKeyframe].self, forKey: .keyframes) ?? []
        continuation = try c.decodeIfPresent(Continuation.self, forKey: .continuation)
    }

    public func pose(at localTime: Double) -> TextPose {
        interpolatedPose(at: localTime, keys: motionKeys)
    }

    private func interpolatedPose(at time: Double, keys: [TextKeyframe]) -> TextPose {
        guard let first = keys.first, let last = keys.last else {
            return TextPose(x: x, y: y, zoom: zoom, rotation: rotation)
        }
        guard time > first.time else { return first.pose }
        guard let i = keys.firstIndex(where: { $0.time >= time }) else { return last.pose }
        let a = keys[i - 1], b = keys[i]
        let fraction = (time - a.time) / (b.time - a.time)
        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * fraction }
        return TextPose(x: mix(a.pose.x, b.pose.x), y: mix(a.pose.y, b.pose.y),
                        zoom: mix(a.pose.zoom, b.pose.zoom), rotation: mix(a.pose.rotation, b.pose.rotation))
    }

    /// Each key owns the time between its neighboring midpoints, including the clip edges for
    /// the first/last keys. Its independent entrance and exit occupy at most half that span each.
    public func presentation(at localTime: Double, poseOverride: TextPose? = nil) -> TextPresentation {
        let keys = motionKeys
        let t = min(duration, max(0, localTime))
        var result = TextPresentation(pose: poseOverride ?? interpolatedPose(at: t, keys: keys), opacity: 1)
        let start = -(continuation?.lead ?? 0), end = duration + (continuation?.tail ?? 0)
        var lo = start, hi = end
        var entrance = animation, exit: TextAnimation = animation == .fade ? .fade : .none
        if !keys.isEmpty {
            var i = 0
            while i + 1 < keys.count {
                let mid = (keys[i].time + keys[i + 1].time) / 2
                // Translating a key's clock at a split can lose a few ulps at an exact midpoint.
                if t < mid - 1e-10 { hi = mid; break }
                lo = mid; i += 1
            }
            entrance = keys[i].enter; exit = keys[i].exit
        }
        let span = hi - lo
        guard span > 1.0 / 30 else { return result }
        let ramp = min(0.35, span / 2)
        func apply(_ effect: TextAnimation, _ progress: Double, exiting: Bool) {
            guard progress < 1 else { return }
            let remaining = 1 - max(0, progress)
            switch effect {
            case .none: break
            case .fade: result.opacity *= max(0, progress)
            case .slideUp: result.pose.y += (exiting ? -0.15 : 0.15) * remaining * remaining
            case .pop: result.pose.zoom *= 1 - 0.45 * remaining * remaining + 0.16 * sin(.pi * max(0, progress))
            }
        }
        apply(entrance, (t - lo) / ramp, exiting: false)
        apply(exit, (hi - t) / ramp, exiting: true)
        return result
    }

    @discardableResult
    public mutating func setKeyframe(at time: Double, pose: TextPose) throws -> UUID {
        guard time.isFinite, time >= 0, time <= duration, pose.valid else {
            throw ProjectError.invalid("Text frame time or transform is out of range.")
        }
        if let i = keyframes.firstIndex(where: { abs($0.time - time) < 1.0 / 1200 }) {
            keyframes[i].pose = pose
            return keyframes[i].id
        }
        guard motionKeys.count < 256 else { throw ProjectError.invalid("Use at most 256 frames per title.") }
        let first = motionKeys.isEmpty
        var key = TextKeyframe(time: time, pose: pose, enter: first ? animation : .none,
                               exit: first && animation == .fade ? .fade : .none)
        if let edge = continuation?.after.first, edge.time == time {
            key = edge; key.pose = pose
            continuation?.after.removeFirst()
        }
        keyframes.insert(key, at: keyframes.firstIndex(where: { $0.time > time }) ?? keyframes.count)
        return key.id
    }

    public mutating func setAnimations(id: UUID, enter: TextAnimation, exit: TextAnimation) throws {
        guard let index = keyframes.firstIndex(where: { $0.id == id }) else { throw ProjectError.invalid("Text frame not found.") }
        keyframes[index].enter = enter
        keyframes[index].exit = exit
    }

    public mutating func removeKeyframe(id: UUID) throws {
        guard let index = keyframes.firstIndex(where: { $0.id == id }) else { throw ProjectError.invalid("Text frame not found.") }
        let removed = keyframes.remove(at: index)
        if motionKeys.isEmpty {
            x = removed.pose.x; y = removed.pose.y; zoom = removed.pose.zoom; rotation = removed.pose.rotation
            animation = .none
        }
    }

    public mutating func resize(to newDuration: Double) throws {
        guard duration > 0, newDuration.isFinite, newDuration >= 1.0 / 600, start + newDuration <= Self.maximumEnd else {
            throw ProjectError.invalid("Invalid text duration.")
        }
        let factor = newDuration / duration
        func scaled(_ keys: [TextKeyframe]) -> [TextKeyframe] {
            keys.map { var k = $0; k.time = k.time == duration ? newDuration : k.time * factor; return k }
        }
        var copy = self
        copy.keyframes = scaled(keyframes)
        if let c = continuation {
            copy.continuation = Continuation(lead: c.lead * factor, tail: c.tail * factor,
                                             before: scaled(c.before), after: scaled(c.after))
        }
        copy.duration = newDuration
        try copy.validateMotion()
        self = copy
    }

    public mutating func split(at cut: Double) throws -> TextClip {
        guard cut >= 1.0 / 600, duration - cut >= 1.0 / 600 else { throw ProjectError.invalid("Split within the title.") }
        let keys = motionKeys
        let lead = continuation?.lead ?? 0, tail = continuation?.tail ?? 0
        let oldDuration = duration
        var right = self
        right.id = UUID()
        right.start += cut
        right.duration -= cut
        func shifted(_ keys: [TextKeyframe]) -> [TextKeyframe] {
            keys.map { var k = $0; k.time -= cut; return k }
        }
        right.keyframes = shifted(keyframes.filter { $0.time >= cut })
        right.continuation = Continuation(lead: lead + cut, tail: tail,
                                          before: shifted(Array(keys.filter { $0.time < cut }.suffix(2))),
                                          after: shifted(continuation?.after ?? []))
        keyframes.removeAll { $0.time >= cut }
        continuation = Continuation(lead: lead, tail: tail + oldDuration - cut, before: continuation?.before ?? [],
                                    after: Array(keys.filter { $0.time >= cut }.prefix(2)))
        duration = cut
        return right
    }

    fileprivate func validateMotion() throws {
        let keys = motionKeys
        guard TextPose(x: x, y: y, zoom: zoom, rotation: rotation).valid,
              keys.count <= 256, Set(keys.map(\.id)).count == keys.count,
              keys.allSatisfy({ $0.time.isFinite && $0.pose.valid }),
              zip(keys, keys.dropFirst()).allSatisfy({ $0.time < $1.time }),
              keyframes.allSatisfy({ $0.time >= 0 && $0.time <= duration }) else {
            throw ProjectError.invalid("Text frames must have valid transforms, unique identifiers and increasing local times.")
        }
        if let c = continuation {
            guard c.lead.isFinite, c.tail.isFinite, c.lead >= 0, c.tail >= 0, (duration + c.tail + c.lead).isFinite,
                  c.before.count <= 2, c.after.count <= 2,
                  c.before.allSatisfy({ $0.time < 0 && $0.time >= -c.lead - 1e-8 }),
                  c.after.allSatisfy({ $0.time >= duration - 1e-8 && $0.time <= duration + c.tail + 1e-8 }) else {
                throw ProjectError.invalid("Invalid split title continuation.")
            }
        }
    }
}

extension Project {
    func validateTextClips() throws {
        guard textClips.count <= 256, Set(textClips.map(\.id)).count == textClips.count else {
            throw ProjectError.invalid("Use at most 256 text clips with unique identifiers.")
        }
        for clip in textClips {
            guard clip.end <= TextClip.maximumEnd else {
                throw ProjectError.invalid("Text clips must end within 24 hours of the project start.")
            }
            guard clip.start >= 0, clip.duration >= 1.0 / 600, clip.end > clip.start,
                  (0...1).contains(clip.x), (0...1).contains(clip.y), (0.02...0.25).contains(clip.size),
                  clip.text.utf16.count <= 512 else {
                throw ProjectError.invalid("A text clip has invalid timing, placement, size or more than 512 UTF-16 text units.")
            }
            try clip.validateMotion()
        }
    }
}
