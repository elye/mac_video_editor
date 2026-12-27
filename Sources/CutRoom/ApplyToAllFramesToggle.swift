import SwiftUI

extension EditorStore {
    func initializeFrameEditing(_ selection: TimelineClipSelection) {
        if applyToAllFrames[selection] == nil { applyToAllFrames[selection] = appliesToAllFrames(selection) }
    }

    func appliesToAllFrames(_ selection: TimelineClipSelection) -> Bool {
        if let choice = applyToAllFrames[selection] { return choice }
        switch selection {
        case .overlay(let id):
            guard let clip = project.overlays.first(where: { $0.id == id }), let first = clip.editableArtFrames.first else { return false }
            return clip.editableArtFrames.allSatisfy { $0.pose == first.pose }
        case .text(let id):
            guard let clip = project.textClips.first(where: { $0.id == id }), let first = clip.editableFrames.first else { return false }
            return clip.editableFrames.allSatisfy { $0.pose == first.pose }
        case .video, .audio: return false
        }
    }
}

struct ApplyToAllFramesToggle: View {
    @ObservedObject var editor: EditorStore
    let selection: TimelineClipSelection

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Apply changes to all frames", isOn: Binding(
                get: { editor.appliesToAllFrames(selection) },
                set: {
                    editor.applyToAllFrames[selection] = $0
                    editor.notice = $0 ? "Editing all frames" : "Editing selected frame"
                }))
                .toggleStyle(.checkbox)
            Text(editor.appliesToAllFrames(selection) ? "Editing all frames" : "Editing selected frame")
                .font(.caption2).foregroundStyle(.secondary)
        }
        .help("Move every frame by the same offset and resize proportionally, preserving motion. Adding a frame switches to editing that frame only.")
    }
}
