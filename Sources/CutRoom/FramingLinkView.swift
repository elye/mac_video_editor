import SwiftUI
import CutRoomCore

struct FramingLinkTarget: Identifiable {
    let clipID: UUID
    let keyframeID: UUID?
    let time: Double
    let transform: FramingTransform
    let label: String
    var id: String { "\(clipID)-\(time)" }
}

struct FramingLinkView: View {
    @ObservedObject var editor: EditorStore
    let clipID: UUID
    let keyframeID: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var conflict: FramingLinkTarget?

    private var targets: [FramingLinkTarget] {
        editor.adjacentFramingClips(clipID).flatMap { neighbor in
            let clip = neighbor.clip
            var points = (clip.framingKeyframes ?? []).filter { $0.time >= clip.sourceIn && $0.time <= clip.sourceOut }
            for time in [clip.sourceIn, clip.sourceOut] where !points.contains(where: { abs($0.time - time) < 0.000001 }) {
                points.append(FramingKeyframe(time: time, transform: clip.framingTransform(at: time)))
            }
            return points.sorted { $0.time < $1.time }.map { point in
                FramingLinkTarget(clipID: clip.id,
                                  keyframeID: clip.framingKeyframes?.first(where: { $0.id == point.id })?.id,
                                  time: point.time, transform: point.transform,
                                  label: "\(neighbor.label): \(editor.media(clip.mediaID)?.name ?? "Clip") · \(timecode((point.time - clip.sourceIn) / clip.speed))")
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Link to Another Frame").font(.title2)
            Text("Choose any frame in the previous or next clip in this lane. Linked groups share the camera pose, not timing or motion curves.")
                .font(.callout).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(targets) { target in
                        Button(target.label) { choose(target) }.buttonStyle(.bordered)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if targets.isEmpty { Text("There is no adjacent clip in this lane.").foregroundStyle(.secondary) }
            HStack { Spacer(); Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction) }
        }.padding(20).frame(width: 510, height: 330)
        .alert("Which frame should the linked group use?", isPresented: Binding(get: { conflict != nil }, set: { if !$0 { conflict = nil } })) {
            if let target = conflict {
                Button("Use This Frame") { link(target, useOther: false) }
                Button("Use Other Frame") { link(target, useOther: true) }
                Button("Cancel", role: .cancel) { conflict = nil }
            }
        } message: {
            Text("The camera poses differ. The chosen pose will update every frame in both linked groups. Timing and motion curves remain independent.")
        }
    }

    private func choose(_ target: FramingLinkTarget) {
        guard let point = editor.visualClip(clipID)?.framingKeyframes?.first(where: { $0.id == keyframeID }) else { return }
        if point.transform == target.transform { link(target, useOther: false) }
        else { conflict = target }
    }

    private func link(_ target: FramingLinkTarget, useOther: Bool) {
        editor.linkFraming(clipID, keyframeID: keyframeID, target: target, useOther: useOther)
        dismiss()
    }
}
