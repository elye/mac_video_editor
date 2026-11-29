import SwiftUI
import CutRoomCore

extension FramingEasing {
    var title: String {
        switch self {
        case .ease: return "Ease"
        case .linear: return "Linear"
        case .exponential: return "Exponential"
        }
    }
}

struct FramingLinkView: View {
    @ObservedObject var editor: EditorStore
    let clipID: UUID
    @State private var conflict: FramingLinkDirection?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Boundary Links").font(.headline)
            linkRow(.previous)
            linkRow(.next)
        }
        .alert("Which boundary frame should be used?", isPresented: Binding(get: { conflict != nil }, set: { if !$0 { conflict = nil } })) {
            if let direction = conflict {
                Button(direction == .previous ? "Use This Start Frame" : "Use This End Frame") {
                    editor.linkFramingBoundary(clipID, direction: direction, useOther: false)
                }
                Button(direction == .previous ? "Use Previous End Frame" : "Use Next Start Frame") {
                    editor.linkFramingBoundary(clipID, direction: direction, useOther: true)
                }
                Button("Cancel", role: .cancel) { conflict = nil }
            }
        } message: {
            Text("The two camera poses differ. Only these touching boundary frames will share the chosen pose. The other end of this clip stays independent.")
        }
    }

    private func linkRow(_ direction: FramingLinkDirection) -> some View {
        let previous = direction == .previous
        let neighbor = editor.project.framingNeighbor(clipID: clipID, direction: direction)
        let linked = editor.project.linkedFramingNeighbor(clipID: clipID, direction: direction) != nil
        return VStack(alignment: .leading, spacing: 5) {
            Label(previous ? "Start → Previous clip’s end" : "End → Next clip’s start", systemImage: previous ? "arrow.left" : "arrow.right")
                .font(.caption).fontWeight(.medium)
            if let neighbor {
                Text("\(linked ? "Linked" : "Not linked"): \(editor.media(neighbor.mediaID)?.name ?? "Clip")")
                    .font(.caption).foregroundStyle(linked ? studioAccent : .secondary)
                    .lineLimit(2)
                Button(linked ? (previous ? "Unlink Previous" : "Unlink Next") : (previous ? "Link Previous" : "Link Next")) {
                    if linked { editor.unlinkFramingBoundary(clipID, direction: direction) }
                    else { choose(direction) }
                }
            } else {
                Text(previous ? "No previous clip" : "No next clip").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func choose(_ direction: FramingLinkDirection) {
        guard let clip = editor.visualClip(clipID), let other = editor.project.framingNeighbor(clipID: clipID, direction: direction) else { return }
        let current = clip.framingTransform(at: direction == .previous ? clip.sourceIn : clip.sourceOut)
        let target = other.framingTransform(at: direction == .previous ? other.sourceOut : other.sourceIn)
        if current == target { editor.linkFramingBoundary(clipID, direction: direction, useOther: false) }
        else { conflict = direction }
    }
}
