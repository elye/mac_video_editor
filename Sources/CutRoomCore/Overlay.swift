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
    public var duration: Double { clip.duration }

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