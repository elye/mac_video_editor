import SwiftUI
import CutRoomCore

extension FramingEasing {
    var title: String {
        switch self {
        case .ease: return "Ease"
        case .linear: return "Linear"
        case .exponential: return "Exponential"
        case .spring: return "Spring"
        }
    }
}

struct FramingLinkView: View {
    @ObservedObject var editor: EditorStore
    let clipID: UUID
    var text = false
    var art = false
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
                    setLink(direction, linked: true, useOther: false)
                }
                Button(direction == .previous ? "Use Previous End Frame" : "Use Next Start Frame") {
                    setLink(direction, linked: true, useOther: true)
                }
                Button("Cancel", role: .cancel) { conflict = nil }
            }
        } message: {
            Text(text || art ? "The frames differ. Choose which position, size and rotation to share. Content, effects and timing stay independent." : "The two camera poses differ. Only these touching boundary frames will share the chosen pose. The other end of this clip stays independent.")
        }
    }

    private func linkRow(_ direction: FramingLinkDirection) -> some View {
        let previous = direction == .previous
        let neighbor = text || art ? nil : editor.project.framingNeighbor(clipID: clipID, direction: direction)
        let title = text ? editor.project.textNeighbor(clipID, direction: direction) : nil
        let artwork = art ? editor.project.artNeighbor(clipID, direction: direction) : nil
        let name = title.map { $0.text.isEmpty ? "Untitled text" : $0.text }
            ?? artwork.map { editor.media($0.clip.mediaID)?.name ?? "Art" }
            ?? neighbor.map { other in
                editor.project.textClips.first(where: { $0.id == other.id }).map { $0.text.isEmpty ? "Untitled text" : $0.text }
                    ?? editor.media(other.mediaID)?.name ?? "Clip"
            }
        let linked: Bool
        if text {
            linked = title.map { previous ? $0.linkedNextTextID == clipID : editor.selectedText?.linkedNextTextID == $0.id } ?? false
        } else if art {
            linked = artwork.map { previous ? $0.linkedNextArtID == clipID : editor.selectedOverlay?.linkedNextArtID == $0.id } ?? false
        } else {
            linked = editor.project.linkedFramingNeighbor(clipID: clipID, direction: direction) != nil
        }
        let item = text ? "title" : art ? "art" : "clip"
        return VStack(alignment: .leading, spacing: 5) {
            Label(previous ? "Start → Previous \(item)’s end" : "End → Next \(item)’s start", systemImage: previous ? "arrow.left" : "arrow.right")
                .font(.caption).fontWeight(.medium)
            if let name {
                Text("\(linked ? "Linked" : "Not linked"): \(name)")
                    .font(.caption).foregroundStyle(linked ? studioAccent : .secondary)
                    .lineLimit(2)
                Button(linked ? (previous ? "Unlink Previous" : "Unlink Next") : (previous ? "Link Previous" : "Link Next")) {
                    if linked { setLink(direction, linked: false) }
                    else { choose(direction) }
                }
            } else {
                Text(previous ? "No previous \(item)" : "No next \(item)").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func choose(_ direction: FramingLinkDirection) {
        if text {
            guard let clip = editor.selectedText, let other = editor.project.textNeighbor(clipID, direction: direction) else { return }
            if clip.boundaryMatches(other, direction: direction) { setLink(direction, linked: true) }
            else { conflict = direction }
            return
        }
        if art {
            guard let clip = editor.selectedOverlay, let other = editor.project.artNeighbor(clipID, direction: direction) else { return }
            if clip.artBoundaryMatches(other, direction: direction) { setLink(direction, linked: true) }
            else { conflict = direction }
            return
        }
        guard let clip = editor.visualClip(clipID), let other = editor.project.framingNeighbor(clipID: clipID, direction: direction) else { return }
        let current = clip.framingTransform(at: direction == .previous ? clip.sourceIn : clip.sourceOut)
        let target = other.framingTransform(at: direction == .previous ? other.sourceOut : other.sourceIn)
        if current == target { editor.linkFramingBoundary(clipID, direction: direction, useOther: false) }
        else { conflict = direction }
    }

    private func setLink(_ direction: FramingLinkDirection, linked: Bool, useOther: Bool = false) {
        if text {
            editor.atomicEdit(linked ? "Link text frames" : "Unlink text frames") {
                try $0.setTextBoundaryLink(clipID, direction: direction, linked: linked, useOther: useOther)
            }
        } else if art {
            editor.atomicEdit(linked ? "Link art frames" : "Unlink art frames") {
                try $0.setArtBoundaryLink(clipID, direction: direction, linked: linked, useOther: useOther)
            }
        } else if linked { editor.linkFramingBoundary(clipID, direction: direction, useOther: useOther) }
        else { editor.unlinkFramingBoundary(clipID, direction: direction) }
    }
}
