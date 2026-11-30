import SwiftUI
import CutRoomCore

struct TextTimelineTrack: View {
    @ObservedObject var editor: EditorStore
    let rows: [[TextClip]]
    let pixelsPerSecond: Double
    let width: Double
    static let rowHeight = 32.0
    @State private var draggedID: UUID?
    @State private var translation = 0.0

    static func rows(for clips: [TextClip]) -> [[TextClip]] {
        var result: [[TextClip]] = []
        for clip in clips.sorted(by: { $0.start < $1.start }) {
            if let row = result.firstIndex(where: { row in
                guard let last = row.last else { return true }
                return last.start + last.duration <= clip.start
            }) { result[row].append(clip) }
            else { result.append([clip]) }
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if rows.isEmpty {
                Button(action: editor.addText) { Label("Add Text at Playhead", systemImage: "plus") }
                    .buttonStyle(.borderless).font(.caption).padding(.leading, 6).frame(height: Self.rowHeight)
            }
            ForEach(rows.indices, id: \.self) { index in
                ZStack(alignment: .leading) {
                    ForEach(rows[index]) { clip in
                        let start = max(0, clip.start + (draggedID == clip.id ? translation / pixelsPerSecond : 0))
                        Text(clip.text.isEmpty ? "Text" : clip.text)
                            .font(.caption).lineLimit(1).padding(.horizontal, 4)
                            .frame(width: max(1, clip.duration * pixelsPerSecond), height: 24, alignment: .leading)
                            .background(Color.purple.opacity(0.55), in: RoundedRectangle(cornerRadius: 4))
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(editor.selectedTextID == clip.id ? Color.yellow : Color.purple))
                            .contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("timeline"))
                                .onChanged { value in draggedID = clip.id; translation = value.translation.width }
                                .onEnded { value in
                                    draggedID = nil; translation = 0
                                    if abs(value.translation.width) < 3 { editor.selectText(clip.id) }
                                    else { editor.moveText(clip.id, to: max(0, clip.start + value.translation.width / pixelsPerSecond)) }
                                })
                            .accessibilityAddTraits(.isButton)
                            .accessibilityLabel("Text: \(clip.text), at \(timecode(clip.start))")
                            .accessibilityAction { editor.selectText(clip.id) }
                            .help("Click to edit text; drag to move it. \(timecode(clip.start)) – \(timecode(clip.start + clip.duration))")
                            .background {
                                if editor.selectedTextID == clip.id && ProcessInfo.processInfo.arguments.contains("--smoke-test") {
                                    FramingControlProbe { NativeSmoke.selectedTextStrip = $0 }
                                }
                            }
                            .offset(x: start * pixelsPerSecond)
                    }
                }.frame(width: width, height: Self.rowHeight, alignment: .leading)
            }
        }.frame(width: width, alignment: .leading).background(Color.purple.opacity(0.05)).clipped()
    }
}
