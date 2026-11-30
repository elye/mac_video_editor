import Foundation

public enum TextAnimation: String, Codable, CaseIterable, Sendable {
    case none, fade, slideUp, pop
}

public enum TextColor: String, Codable, CaseIterable, Sendable {
    case white, yellow, black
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

    /// Latest permitted project-time endpoint, including titles on the standalone black canvas.
    public static let maximumEnd: Double = 24 * 60 * 60

    public init(start: Double, duration: Double) {
        self.start = start
        self.duration = duration
    }

    public var end: Double { start + duration }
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
        }
    }
}
