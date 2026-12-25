import CoreTransferable
import Foundation
import SwiftUI

extension View {
    func timelineDropHighlight(_ targeted: Bool) -> some View {
        overlay((targeted ? studioAccent.opacity(0.15) : Color.clear).allowsHitTesting(false))
    }
}

/// A lane accepts both Finder files and the editor's existing media/clip drag tokens.
enum TimelineDropItem: Transferable {
    case file(URL)
    case token(String)

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation { (item: TimelineDropItem) -> URL in
            guard case .file(let url) = item else { throw CocoaError(.fileReadUnsupportedScheme) }
            return url
        } importing: { url in
            url.isFileURL ? TimelineDropItem.file(url) : TimelineDropItem.token(url.absoluteString)
        }
        ProxyRepresentation { (item: TimelineDropItem) -> String in
            guard case .token(let token) = item else { throw CocoaError(.fileReadCorruptFile) }
            return token
        } importing: { text in
            if let url = URL(string: text), url.isFileURL { return TimelineDropItem.file(url) }
            return TimelineDropItem.token(text)
        }
    }
}
