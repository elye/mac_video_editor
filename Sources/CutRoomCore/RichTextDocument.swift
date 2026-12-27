import AppKit
import Foundation

public enum RichTextDocument {
    public static let maximumBytes = 1_000_000

    public static func load(from url: URL) throws -> Data {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        guard let size, size <= maximumBytes else {
            throw ProjectError.invalid("RTF documents must be smaller than 1 MB.")
        }
        let data = try Data(contentsOf: url)
        _ = try read(data)
        return data
    }

    public static func read(_ data: Data) throws -> NSAttributedString {
        guard !data.isEmpty, data.count <= maximumBytes else {
            throw ProjectError.invalid("RTF documents must be smaller than 1 MB.")
        }
        let text = try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                          documentAttributes: nil)
        guard text.string.utf16.count <= 512 else {
            throw ProjectError.invalid("Text clips support at most 512 UTF-16 text units.")
        }
        try checkAttachments(text)
        return text
    }

    public static func write(_ text: NSAttributedString) throws -> Data {
        guard text.string.utf16.count <= 512 else {
            throw ProjectError.invalid("Text clips support at most 512 UTF-16 text units.")
        }
        try checkAttachments(text)
        let data = try text.data(from: NSRange(location: 0, length: text.length),
                                 documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        _ = try read(data)
        return data
    }

    private static func checkAttachments(_ text: NSAttributedString) throws {
        var hasAttachment = false
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            if value != nil { hasAttachment = true }
        }
        guard !hasAttachment else { throw ProjectError.invalid("RTF documents with attachments are not supported.") }
    }
}
