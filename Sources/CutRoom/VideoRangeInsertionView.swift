import SwiftUI
import CutRoomCore

struct VideoRangeInsertionView: View {
    @ObservedObject var editor: EditorStore
    let media: MediaItem
    let position: Double
    @Environment(\.dismiss) private var dismiss
    @State private var sourceIn = "0"
    @State private var sourceOut: String
    @State private var error: String?

    init(editor: EditorStore, media: MediaItem, position: Double) {
        self.editor = editor
        self.media = media
        self.position = position
        _sourceOut = State(initialValue: String(media.duration))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Insert Video Range").font(.title2)
            Text(media.name).lineLimit(2)
            Form {
                TextField("Source in (seconds)", text: $sourceIn)
                TextField("Source out (seconds)", text: $sourceOut)
            }
            Text("Source: 0–\(media.duration.formatted()) seconds. Insert at \(timecode(position)) at normal speed.")
                .font(.caption).foregroundStyle(.secondary)
            Text("Inside a clip, choose to insert before, split and insert, or insert after. Music and overlays stay at their current times. Transition overlaps cannot be split.")
                .font(.caption).foregroundStyle(.secondary)
            if let error { Text(error).foregroundStyle(.red).font(.callout) }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Insert") {
                    guard let start = Double(sourceIn.trimmingCharacters(in: .whitespacesAndNewlines)),
                          let end = Double(sourceOut.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                        error = "Enter source times in seconds using a decimal point, for example 1.25."
                        return
                    }
                    if editor.insertVideoRange(media, sourceIn: start, sourceOut: end, at: position) {
                        dismiss()
                    } else if let insertionError = editor.error {
                        error = insertionError
                        editor.error = nil
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(editor.locked)
            }
        }
        .padding(24)
        .frame(width: 420)
    }
}
