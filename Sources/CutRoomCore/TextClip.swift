import Foundation

public enum TextAnimation: String, Codable, CaseIterable, Sendable {
    case none, fade, pop, slideUp, slideDown, slideLeft, slideRight, wipeLeft, wipeRight, wipeUp, wipeDown

    public var label: String {
        rawValue.reduce("") { $0 + ($1.isUppercase ? " " : "") + String($1) }.capitalized
    }

    public enum Style: String, CaseIterable { case none, fade, pop, slide, wipe }
    public enum Edge: String, CaseIterable, Sendable { case left, right, top, bottom }

    public var style: Style {
        switch self {
        case .none: return .none
        case .fade: return .fade
        case .pop: return .pop
        case .slideLeft, .slideRight, .slideUp, .slideDown: return .slide
        case .wipeLeft, .wipeRight, .wipeUp, .wipeDown: return .wipe
        }
    }

    public func edge(enter: Bool) -> Edge {
        switch self {
        case .slideRight, .wipeRight: return enter ? .left : .right
        case .slideLeft, .wipeLeft: return enter ? .right : .left
        case .slideDown, .wipeDown: return enter ? .top : .bottom
        default: return enter ? .bottom : .top
        }
    }

    public init(style: Style, edge: Edge, enter: Bool) {
        switch style {
        case .none: self = .none
        case .fade: self = .fade
        case .pop: self = .pop
        case .slide, .wipe:
            let slide = style == .slide
            switch edge {
            case .left: self = enter ? (slide ? .slideRight : .wipeRight) : (slide ? .slideLeft : .wipeLeft)
            case .right: self = enter ? (slide ? .slideLeft : .wipeLeft) : (slide ? .slideRight : .wipeRight)
            case .top: self = enter ? (slide ? .slideDown : .wipeDown) : (slide ? .slideUp : .wipeUp)
            case .bottom: self = enter ? (slide ? .slideUp : .wipeUp) : (slide ? .slideDown : .wipeDown)
            }
        }
    }

    public var defaultEffectCurve: FramingEasing { style == .slide ? .ease : .linear }
}

public enum TextColor: String, Codable, CaseIterable, Sendable {
    case white, yellow, black
}

public enum TextParagraphAlignment: String, Codable, CaseIterable, Sendable {
    case left, center, right, justified
}

public enum TextWipeGrouping: String, Codable, CaseIterable, Sendable {
    case title, word, letter

    public var label: String {
        switch self {
        case .title: return "All at once"
        case .word: return "Word by word"
        case .letter: return "Letter by letter"
        }
    }
}

public struct TextEffect: Codable, Equatable, Sendable {
    public var animation: TextAnimation
    public var duration: Double?
    public var curve: FramingEasing
    // nil selects a sharp wipe edge.
    public var gradient: TextWipeGrouping?
    fileprivate var smoothPop: Bool?

    fileprivate func paired(fromEnter: Bool) -> Self {
        // Horizontal slides continue through the resting position instead of retracing.
        if animation == .slideRight || animation == .slideLeft { return self }
        var copy = self
        copy.animation = TextAnimation(style: animation.style, edge: animation.edge(enter: fromEnter), enter: !fromEnter)
        return copy
    }

    public init(_ animation: TextAnimation, duration: Double? = 0.35, curve: FramingEasing? = nil, gradient: TextWipeGrouping? = nil) {
        self.animation = animation; self.duration = duration
        self.curve = curve ?? animation.defaultEffectCurve; self.gradient = gradient
    }
}

public enum TextTitlePreset: String, CaseIterable, Sendable {
    case none, fade, pop, slide, wipe

    fileprivate func layers(enter: Bool, duration: Double, curve: FramingEasing) -> [TextEffect] {
        func effect(_ animation: TextAnimation, gradient: TextWipeGrouping? = nil) -> TextEffect {
            TextEffect(animation, duration: duration, curve: curve, gradient: gradient)
        }
        switch self {
        case .none: return []
        case .fade: return [effect(.fade)]
        case .pop:
            var pop = effect(.pop)
            pop.smoothPop = true
            return [pop, effect(.fade)]
        case .slide: return [effect(.slideRight), effect(.fade)]
        case .wipe: return [effect(TextAnimation(style: .wipe, edge: .left, enter: enter), gradient: .letter)]
        }
    }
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
    public var arrive: FramingEasing
    public var depart: FramingEasing
    public var enterDuration: Double?
    public var exitDuration: Double?
    public var enterCurve: FramingEasing?
    public var exitCurve: FramingEasing?
    public var fadeOnEnter = false
    public var fadeOnExit = false
    public var enterWipeGrouping: TextWipeGrouping = .title
    public var exitWipeGrouping: TextWipeGrouping = .title
    fileprivate var enterStack: [TextEffect]?
    fileprivate var exitStack: [TextEffect]?

    public func effects(entering: Bool) -> [TextEffect] {
        if let stack = entering ? enterStack : exitStack { return stack }
        let preset = entering ? enter : exit
        guard preset != .none else { return [] }
        let fades = entering ? fadeOnEnter : fadeOnExit
        let primary = TextEffect(preset, duration: entering ? enterDuration : exitDuration,
                                 curve: entering ? enterCurve : exitCurve,
                                 gradient: preset.style == .wipe && fades ? (entering ? enterWipeGrouping : exitWipeGrouping) : nil)
        if preset.style == .slide && fades { return [primary, TextEffect(.fade, duration: primary.duration, curve: primary.curve)] }
        return [primary]
    }

    public mutating func setEffects(_ effects: [TextEffect], entering: Bool) {
        if entering { enterStack = effects } else { exitStack = effects }
    }

    fileprivate func hasExplicitWindow(entering: Bool) -> Bool {
        (entering ? enterStack != nil || enterDuration != nil : exitStack != nil || exitDuration != nil)
    }

    public init(id: UUID = UUID(), time: Double, pose: TextPose, enter: TextAnimation = .none, exit: TextAnimation = .none) {
        self.id = id; self.time = time; self.pose = pose; self.enter = enter; self.exit = exit
        arrive = .ease; depart = .ease
        enterDuration = 0.35; exitDuration = 0.35
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        time = try c.decode(Double.self, forKey: .time)
        pose = try c.decode(TextPose.self, forKey: .pose)
        enter = try c.decode(TextAnimation.self, forKey: .enter)
        exit = try c.decode(TextAnimation.self, forKey: .exit)
        arrive = try c.decodeIfPresent(FramingEasing.self, forKey: .arrive) ?? .linear
        depart = try c.decodeIfPresent(FramingEasing.self, forKey: .depart) ?? .linear
        enterDuration = try c.decodeIfPresent(Double.self, forKey: .enterDuration)
        exitDuration = try c.decodeIfPresent(Double.self, forKey: .exitDuration)
        enterCurve = try c.decodeIfPresent(FramingEasing.self, forKey: .enterCurve)
        exitCurve = try c.decodeIfPresent(FramingEasing.self, forKey: .exitCurve)
        fadeOnEnter = try c.decodeIfPresent(Bool.self, forKey: .fadeOnEnter) ?? false
        fadeOnExit = try c.decodeIfPresent(Bool.self, forKey: .fadeOnExit) ?? false
        enterWipeGrouping = try c.decodeIfPresent(TextWipeGrouping.self, forKey: .enterWipeGrouping) ?? .title
        exitWipeGrouping = try c.decodeIfPresent(TextWipeGrouping.self, forKey: .exitWipeGrouping) ?? .title
        enterStack = try c.decodeIfPresent([TextEffect].self, forKey: .enterStack)
        exitStack = try c.decodeIfPresent([TextEffect].self, forKey: .exitStack)
    }
}

public struct TextPresentation: Equatable, Sendable {
    struct WipeFade: Equatable, Sendable {
        var edge: TextAnimation.Edge
        var progress: Double
        var grouping: TextWipeGrouping
    }

    var wipeFade: WipeFade?
    public var pose: TextPose
    public var opacity: Double
    var animationOffsetX = 0.0
    var animationOffsetY = 0.0
    // Normalized Core Image coordinates within the unrotated title bitmap.
    public var visibleRect = CGRect(x: 0, y: 0, width: 1, height: 1)
}

/// Independent project-time title. Position is its center, normalized from the top left.
public struct TextClip: Identifiable, Codable, Equatable, Sendable {
    public static let defaultFontName = "HelveticaNeue-Bold"

    public var id = UUID()
    public var text = "Text"
    public var richText: Data?
    public var fontName = TextClip.defaultFontName
    public var start: Double
    public var duration: Double
    public var x = 0.5
    public var y = 0.5
    public var size = 0.08
    public var color: TextColor = .white
    public var alignment: TextParagraphAlignment = .center
    /// Extra space between lines, in multiples of the font size.
    public var lineSpacing = 0.0
    /// Outline width, as a fraction of the font size; zero disables it.
    public var outlineWidth = 0.0
    public var outlineColor: TextColor = .black
    public var shadowEnabled = false
    public var shadowColor: TextColor = .black
    public var animation: TextAnimation = .none
    public var zoom = 1.0
    public var rotation = 0.0
    public var keyframes: [TextKeyframe] = []
    public var linkedNextTextID: UUID?
    public var clipAnimation: GIFAnimation?
    public var contentFramingKeyframes: [FramingKeyframe]?
    public var contentFramingZoom: Double?
    private var pairEndpoints: Bool?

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

    public var contentFramingClip: Clip {
        var clip = Clip(mediaID: id, sourceOut: duration)
        clip.id = id
        clip.framingKeyframes = contentFramingKeyframes
        clip.zoom = contentFramingZoom ?? 1
        return clip
    }

    // Only materialize missing endpoints on edit: inserting them into an existing
    // motion path on load would change the timing of old effects and eased splits.
    public var editableFrames: [TextKeyframe] {
        var frames = keyframes
        let neighbors = motionKeys
        var bytes = id.uuid
        for time in [0, duration] where !frames.contains(where: { $0.time == time }) {
            let key: TextKeyframe
            if let exact = neighbors.first(where: { $0.time == time }) { key = exact }
            else {
                while neighbors.contains(where: { $0.id == UUID(uuid: bytes) }) || frames.contains(where: { $0.id == UUID(uuid: bytes) }) {
                    bytes.15 &+= 1
                    if bytes.15 == 0 { bytes.14 &+= 1 }
                }
                key = TextKeyframe(id: UUID(uuid: bytes), time: time, pose: pose(at: time),
                                   enter: neighbors.isEmpty && time == 0 ? animation : .none,
                                   exit: neighbors.isEmpty && time == duration && animation == .fade ? .fade : .none)
            }
            if time == 0 { frames.insert(key, at: 0) } else { frames.append(key) }
        }
        return frames
    }

    public mutating func materializeFrame(id: UUID) throws {
        guard !keyframes.contains(where: { $0.id == id }) else { return }
        guard let frame = editableFrames.first(where: { $0.id == id }) else { throw ProjectError.invalid("Text frame no longer exists.") }
        continuation?.after.removeAll { $0.id == id }
        keyframes.insert(frame, at: frame.time == 0 ? 0 : keyframes.count)
    }

    public mutating func applyPoseToAllFrames(from original: TextPose, to proposed: TextPose) throws {
        let poses = motionKeys.map(\.pose) + editableFrames.map(\.pose)
        let x = try FrameValueChange(values: poses.map(\.x), from: original.x, to: proposed.x, range: 0...1)
        let y = try FrameValueChange(values: poses.map(\.y), from: original.y, to: proposed.y, range: 0...1)
        let zoom = try FrameValueChange(values: poses.map(\.zoom), from: original.zoom, to: proposed.zoom, range: 0.1...10, scaled: true)
        let rotation = try FrameValueChange(values: poses.map(\.rotation), from: original.rotation, to: proposed.rotation, range: -360...360)
        func changed(_ frames: [TextKeyframe]) -> [TextKeyframe] {
            frames.map {
                var frame = $0
                frame.pose = TextPose(x: x.apply(frame.pose.x), y: y.apply(frame.pose.y),
                                      zoom: zoom.apply(frame.pose.zoom), rotation: rotation.apply(frame.pose.rotation))
                return frame
            }
        }
        var copy = self
        if copy.motionKeys.isEmpty { copy.materializeEndpoints() }
        copy.keyframes = changed(copy.keyframes)
        if var continuation = copy.continuation {
            continuation.before = changed(continuation.before)
            continuation.after = changed(continuation.after)
            copy.continuation = continuation
        }
        try copy.validateMotion()
        self = copy
    }

    public mutating func resetAppearance() {
        continuation = nil
        pairEndpoints = nil
        animation = .none
        clipAnimation = nil
        contentFramingKeyframes = nil
        contentFramingZoom = nil
        x = 0.5; y = 0.5; rotation = 0; zoom = 1; size = 0.08; color = .white; fontName = Self.defaultFontName
        alignment = .center; lineSpacing = 0
        outlineWidth = 0; outlineColor = .black; shadowEnabled = false; shadowColor = .black
        keyframes = [TextKeyframe(time: 0, pose: TextPose()), TextKeyframe(time: duration, pose: TextPose())]
    }

    /// Identify the preset from the actual stacks so undo, reload and manual edits cannot leave a stale label.
    public var titlePreset: TextTitlePreset? {
        let frames = editableFrames
        let endpoints = (frames[0].effects(entering: true), frames[frames.count - 1].effects(entering: false))
        for key in motionKeys {
            if key.time != 0 && !key.effects(entering: true).isEmpty { return nil }
            if key.time != duration && !key.effects(entering: false).isEmpty { return nil }
        }
        guard endpointsMatch(entrance: endpoints.0, exit: endpoints.1) else { return nil }
        return Self.matchPreset(endpoints.0, entering: true)
    }

    private static func matchPreset(_ stack: [TextEffect], entering: Bool) -> TextTitlePreset? {
        guard let first = stack.first else { return TextTitlePreset.none }
        guard let seconds = first.duration else { return nil }
        return TextTitlePreset.allCases.first { preset in
            let expected = preset.layers(enter: entering, duration: seconds, curve: first.curve)
            return expected.count == stack.count && expected.allSatisfy(stack.contains)
        }
    }

    public func endpointEffects(entering: Bool) -> [TextEffect] {
        let frames = editableFrames
        return (entering ? frames[0] : frames[frames.count - 1]).effects(entering: entering)
    }

    public func endpointPreset(entering: Bool) -> TextTitlePreset? {
        Self.matchPreset(endpointEffects(entering: entering), entering: entering)
    }

    private func endpointsMatch(entrance: [TextEffect], exit: [TextEffect]) -> Bool {
        entrance.count == exit.count && entrance.allSatisfy { exit.contains($0.paired(fromEnter: true)) }
    }

    public var endpointEffectsMatch: Bool {
        endpointsMatch(entrance: endpointEffects(entering: true), exit: endpointEffects(entering: false))
    }

    public var pairsTitleEffects: Bool { pairEndpoints ?? endpointEffectsMatch }

    public mutating func setTitlePairing(_ paired: Bool, keepEnter: Bool) {
        if paired && !endpointEffectsMatch {
            let copy = endpointEffects(entering: keepEnter).map { $0.paired(fromEnter: keepEnter) }
            setEndpointEffects(copy, entering: !keepEnter)
        }
        pairEndpoints = paired
    }

    private mutating func materializeEndpoints() {
        let frames = editableFrames
        // Capture both virtual endpoints before materializing either (legacy unkeyed titles).
        for frame in [frames[0], frames[frames.count - 1]] where !keyframes.contains(where: { $0.id == frame.id }) {
            continuation?.after.removeAll { $0.id == frame.id }
            keyframes.insert(frame, at: frame.time == 0 ? 0 : keyframes.count)
        }
    }

    private mutating func setEndpointEffects(_ effects: [TextEffect], entering: Bool) {
        materializeEndpoints()
        keyframes[entering ? 0 : keyframes.count - 1].setEffects(effects, entering: entering)
    }

    public mutating func editFrameEffects(id: UUID, entering: Bool, change: (inout [TextEffect]) -> Void) throws {
        guard let frame = editableFrames.first(where: { $0.id == id }) else { throw ProjectError.invalid("Text frame no longer exists.") }
        var stack = frame.effects(entering: entering)
        change(&stack)
        let paired = pairsTitleEffects
        if frame.time == (entering ? 0 : duration) {
            setEndpointEffects(stack, entering: entering)
            if paired { setEndpointEffects(stack.map { $0.paired(fromEnter: entering) }, entering: !entering) }
            pairEndpoints = paired
        } else {
            try materializeFrame(id: id)
            guard let index = keyframes.firstIndex(where: { $0.id == id }) else { throw ProjectError.invalid("Text frame no longer exists.") }
            keyframes[index].setEffects(stack, entering: entering)
        }
    }

    public mutating func applyTitlePreset(_ preset: TextTitlePreset, seconds: Double, curve: FramingEasing, entering: Bool? = nil) throws {
        guard (0...Self.maximumEnd).contains(seconds) else { throw ProjectError.invalid("Invalid text preset duration.") }
        if let entering {
            setEndpointEffects(preset.layers(enter: entering, duration: seconds, curve: curve), entering: entering)
            pairEndpoints = false
            return
        }
        materializeEndpoints()
        pairEndpoints = true
        animation = .none
        let endTime = duration
        func configure(_ key: inout TextKeyframe) {
            key.setEffects(key.time == 0 ? preset.layers(enter: true, duration: seconds, curve: curve) : [], entering: true)
            key.setEffects(key.time == endTime ? preset.layers(enter: false, duration: seconds, curve: curve) : [], entering: false)
        }
        for i in keyframes.indices { configure(&keyframes[i]) }
        if var c = continuation {
            for i in c.before.indices { configure(&c.before[i]) }
            for i in c.after.indices { configure(&c.after[i]) }
            continuation = c
        }
    }

    private var motionKeys: [TextKeyframe] {
        guard let continuation else { return keyframes }
        return continuation.before + keyframes + continuation.after
    }

    public var hasLegacyTextEffects: Bool {
        animation != .none || motionKeys.contains {
            !$0.effects(entering: true).isEmpty || !$0.effects(entering: false).isEmpty
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        text = try c.decode(String.self, forKey: .text)
        richText = try c.decodeIfPresent(Data.self, forKey: .richText)
        fontName = try c.decodeIfPresent(String.self, forKey: .fontName) ?? Self.defaultFontName
        start = try c.decode(Double.self, forKey: .start)
        duration = try c.decode(Double.self, forKey: .duration)
        x = try c.decode(Double.self, forKey: .x)
        y = try c.decode(Double.self, forKey: .y)
        size = try c.decode(Double.self, forKey: .size)
        color = try c.decode(TextColor.self, forKey: .color)
        alignment = try c.decodeIfPresent(TextParagraphAlignment.self, forKey: .alignment) ?? .center
        lineSpacing = try c.decodeIfPresent(Double.self, forKey: .lineSpacing) ?? 0
        outlineWidth = try c.decodeIfPresent(Double.self, forKey: .outlineWidth) ?? 0
        outlineColor = try c.decodeIfPresent(TextColor.self, forKey: .outlineColor) ?? .black
        shadowEnabled = try c.decodeIfPresent(Bool.self, forKey: .shadowEnabled) ?? false
        shadowColor = try c.decodeIfPresent(TextColor.self, forKey: .shadowColor) ?? .black
        animation = try c.decode(TextAnimation.self, forKey: .animation)
        zoom = try c.decodeIfPresent(Double.self, forKey: .zoom) ?? 1
        rotation = try c.decodeIfPresent(Double.self, forKey: .rotation) ?? 0
        keyframes = try c.decodeIfPresent([TextKeyframe].self, forKey: .keyframes) ?? []
        linkedNextTextID = try c.decodeIfPresent(UUID.self, forKey: .linkedNextTextID)
        clipAnimation = try c.decodeIfPresent(GIFAnimation.self, forKey: .clipAnimation)
        contentFramingKeyframes = try c.decodeIfPresent([FramingKeyframe].self, forKey: .contentFramingKeyframes)
        contentFramingZoom = try c.decodeIfPresent(Double.self, forKey: .contentFramingZoom)
        pairEndpoints = try c.decodeIfPresent(Bool.self, forKey: .pairEndpoints)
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
        if time == b.time { return b.pose }
        let fraction = FramingEasing.progress((time - a.time) / (b.time - a.time), outgoing: a.depart, incoming: b.arrive)
        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * fraction }
        return TextPose(x: min(1, max(0, mix(a.pose.x, b.pose.x))), y: min(1, max(0, mix(a.pose.y, b.pose.y))),
                        zoom: min(10, max(0.1, mix(a.pose.zoom, b.pose.zoom))),
                        rotation: min(360, max(-360, mix(a.pose.rotation, b.pose.rotation))))
    }

    /// Each key owns the time between its neighboring midpoints, including the clip edges for
    /// the first/last keys. Its independent entrance and exit occupy at most half that span each.
    public func presentation(at localTime: Double, poseOverride: TextPose? = nil) -> TextPresentation {
        if let poseOverride { return TextPresentation(pose: poseOverride, opacity: 1) }
        let keys = motionKeys
        let t = min(duration, max(0, localTime))
        var result = TextPresentation(pose: interpolatedPose(at: t, keys: keys), opacity: 1)
        if let clipAnimation {
            let effect = clipAnimation.pose(at: t, duration: duration)
            result.pose.zoom *= effect.scale
            result.pose.rotation += effect.rotation
            result.opacity = effect.opacity
            result.animationOffsetX = effect.x
            result.animationOffsetY = effect.y
            return result
        }
        let start = -(continuation?.lead ?? 0), end = duration + (continuation?.tail ?? 0)
        var lo = start, hi = end
        var entrance: [TextEffect], exit: [TextEffect]
        if keys.count == 2, abs(keys[0].time - start) < 1e-10, abs(keys[1].time - end) < 1e-10,
           keys[0].hasExplicitWindow(entering: true), keys[1].hasExplicitWindow(entering: false),
           keys[0].effects(entering: false).isEmpty, keys[1].effects(entering: true).isEmpty {
            entrance = keys[0].effects(entering: true); exit = keys[1].effects(entering: false)
        } else if !keys.isEmpty {
            var i = 0
            while i + 1 < keys.count {
                let mid = (keys[i].time + keys[i + 1].time) / 2
                // Translating a key's clock at a split can lose a few ulps at an exact midpoint.
                if t < mid - 1e-10 { hi = mid; break }
                lo = mid; i += 1
            }
            entrance = keys[i].effects(entering: true); exit = keys[i].effects(entering: false)
        } else {
            entrance = animation == .none ? [] : [TextEffect(animation, duration: nil)]
            exit = animation == .fade ? entrance : []
        }
        let span = hi - lo
        guard span > 1.0 / 30 else { return result }
        let legacyRamp = min(0.35, span / 2)
        func ramp(_ effect: TextEffect) -> Double { min(span, effect.duration ?? legacyRamp) }
        let inRamp = entrance.map(ramp).max() ?? 0, outRamp = exit.map(ramp).max() ?? 0
        let scale = span / max(span, inRamp + outRamp)
        func apply(_ layer: TextEffect, elapsed: Double, exiting: Bool) {
            let duration = ramp(layer) * scale
            guard duration > 0 else { return }
            let rawProgress = elapsed / duration
            guard rawProgress < 1 else { return }
            let effect = layer.animation
            let remaining = layer.curve.accelerating(1 - max(0, rawProgress))
            let progress = 1 - remaining
            switch effect {
            case .none: break
            case .fade: result.opacity *= min(1, max(0, progress))
            case .slideUp, .slideDown, .slideLeft, .slideRight:
                let offset = (exiting ? -0.15 : 0.15) * remaining
                switch effect {
                case .slideUp: result.pose.y += offset
                case .slideDown: result.pose.y -= offset
                case .slideLeft: result.pose.x += offset
                default: result.pose.x -= offset
                }
            case .wipeLeft, .wipeRight, .wipeUp, .wipeDown:
                let p = min(1, max(0, progress))
                if let gradient = layer.gradient, p > 0 {
                    result.wipeFade = .init(edge: effect.edge(enter: !exiting), progress: p, grouping: gradient)
                    return
                }
                switch effect {
                case .wipeRight, .wipeLeft:
                    result.visibleRect = CGRect(x: (effect == .wipeLeft) != exiting ? 1 - p : 0, y: 0, width: p, height: 1)
                default:
                    result.visibleRect = CGRect(x: 0, y: (effect == .wipeDown) != exiting ? 1 - p : 0, width: 1, height: p)
                }
            case .pop:
                result.pose.zoom *= layer.smoothPop == true || layer.curve == .spring ? 1 - 0.45 * remaining :
                    1 - 0.45 * remaining * remaining + 0.16 * sin(.pi * max(0, progress))
            }
        }
        for layer in entrance { apply(layer, elapsed: t - lo, exiting: false) }
        for layer in exit { apply(layer, elapsed: hi - t, exiting: true) }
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
        keyframes[index].enterStack = nil
        keyframes[index].exitStack = nil
    }

    public mutating func removeKeyframe(id: UUID) throws {
        guard let index = keyframes.firstIndex(where: { $0.id == id }) else { throw ProjectError.invalid("Text frame not found.") }
        guard keyframes[index].time > 0, keyframes[index].time < duration else { throw ProjectError.invalid("Start and End text frames cannot be removed.") }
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
        copy.contentFramingKeyframes = contentFramingKeyframes?.map {
            var frame = $0
            frame.time = frame.time == duration ? newDuration : frame.time * factor
            return frame
        }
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
        if contentFramingKeyframes?.isEmpty == false {
            let framing = contentFramingClip.splitFraming(at: cut)
            contentFramingKeyframes = framing.left
            right.contentFramingKeyframes = framing.right?.map {
                var frame = $0
                frame.time -= cut
                return frame
            }
        }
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
        if clipAnimation != nil {
            clipAnimation?.exit = .none
            right.clipAnimation?.entrance = .none
        }
        if !endpointEffectsMatch { pairEndpoints = false }
        if !right.endpointEffectsMatch { right.pairEndpoints = false }
        return right
    }

    fileprivate func validateMotion() throws {
        try clipAnimation?.validate()
        let keys = motionKeys
        for key in keys {
            for stack in [key.enterStack, key.exitStack].compactMap({ $0 }) {
                guard stack.count <= 4, Set(stack.map(\.animation.style)).count == stack.count,
                      stack.allSatisfy({ $0.animation != .none && ($0.gradient == nil || $0.animation.style == .wipe) &&
                          ($0.duration.map { (0...Self.maximumEnd).contains($0) } ?? true) }) else {
                    throw ProjectError.invalid("Text effect stacks require distinct effects, valid durations and gradients only on wipes.")
                }
            }
        }
        guard TextPose(x: x, y: y, zoom: zoom, rotation: rotation).valid,
              (1...3).contains(contentFramingZoom ?? 1),
              keys.count <= 256, Set(keys.map(\.id)).count == keys.count,
              keys.allSatisfy({ $0.time.isFinite && $0.pose.valid && [$0.enterDuration, $0.exitDuration].compactMap { $0 }.allSatisfy { (0...Self.maximumEnd).contains($0) } }),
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
                  (0...2).contains(clip.lineSpacing), (0...0.2).contains(clip.outlineWidth),
                  (clip.richText?.count ?? 0) <= RichTextDocument.maximumBytes,
                  !clip.fontName.isEmpty, clip.fontName.utf8.count <= 256, clip.text.utf16.count <= 512 else {
                throw ProjectError.invalid("A text clip has invalid timing, placement, size, spacing, outline width, font or more than 512 UTF-16 text units.")
            }
            if let data = clip.richText, try RichTextDocument.read(data).string != clip.text {
                throw ProjectError.invalid("Rich text content does not match the title.")
            }
            try clip.validateMotion()
        }
        if textClips.contains(where: { $0.linkedNextTextID != nil }) {
            var checked = self
            checked.normalizeTextBoundaryLinks()
            guard checked.textClips == textClips else { throw ProjectError.invalid("Text boundary links must join matching endpoints of neighboring titles on the same row.") }
        }
    }
}
