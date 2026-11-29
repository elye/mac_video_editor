import Foundation

public enum ClipSpeed {
    public static let presets: [Double] = [0.25, 0.5, 1, 1.5, 2, 4]

    public static func parse(_ text: String) -> Double? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.range(of: #"^[0-9]+(?:\.[0-9]+)?$"#, options: .regularExpression) != nil,
              let value = Double(text), value.isFinite, (0.25...4).contains(value) else { return nil }
        return value
    }
}
