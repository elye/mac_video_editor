import SwiftUI
import CutRoomCore

struct ArtFrameControls: View {
    @ObservedObject var editor: EditorStore
    let overlay: OverlayClip
    @State private var drag: (id: UUID, fraction: Double)?
    private var frames: [ArtKeyframe] { overlay.editableArtFrames }
    private var selected: ArtKeyframe? { frames.first { $0.id == editor.selectedArtKeyID } }
    private var cursor: Double { (editor.playhead - overlay.start) / overlay.duration }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ApplyToAllFramesToggle(editor: editor, selection: .overlay(overlay.id))
            ElementFrameRail(frames: frames.map { TimelinePositionDot(id: $0.id, fraction: $0.time) },
                             selectedID: selected?.id, duration: overlay.duration, cursor: cursor, kind: "Art", drag: $drag,
                             seek: { editor.seek(overlay.start + $0 * overlay.duration) },
                             select: { id in
                                 if let frame = frames.first(where: { $0.id == id }) { editor.selectArtFrame(overlay, frame: frame) }
                             }, move: { id, fraction in
                                 if let frame = frames.first(where: { $0.id == id }) { editor.moveArtFrame(overlay, frame: frame, to: fraction) }
                             })
            HStack {
                Button("Add at Playhead") { editor.addArtFrame(overlay, at: cursor) }
                    .disabled(!(0...1).contains(cursor) || frames.contains { abs($0.time - cursor) * overlay.duration < 1.0 / 1200 })
                Button("Remove") { if let selected { editor.removeArtFrame(overlay, frame: selected) } }
                    .disabled(selected == nil || selected?.time == 0 || selected?.time == 1)
            }
            if let selected {
                let displayed = drag.flatMap { $0.id == selected.id ? $0.fraction : nil } ?? selected.time
                Text("\(selected.time == 0 ? "Start" : selected.time == 1 ? "End" : "Frame"): \(timecode(displayed * overlay.duration))")
                    .foregroundStyle(.secondary)
                control("Horizontal (%)", \.x, 0...1, selected, factor: 100)
                control("Vertical (%)", \.y, 0...1, selected, factor: 100)
                control("Width (%)", \.width, 0.05...1, selected, factor: 100)
                control("Height (%)", \.height, 0.05...1, selected, factor: 100)
                control("Rotation (°)", \.rotation, -180...180, selected, factor: 1)
                ElementMotionCurves(fraction: selected.time, arrive: selected.arrive, depart: selected.depart) { arrive, curve in
                    editor.editArtFrame("Art motion curve") { if arrive { $0.arrive = curve } else { $0.depart = curve } }
                }
            }
        }.font(.caption)
    }

    private func control(_ title: String, _ path: WritableKeyPath<ArtPose, Double>, _ range: ClosedRange<Double>,
                         _ frame: ArtKeyframe, factor: Double) -> some View {
        func pose(_ value: Double) -> ArtPose {
            var pose = frame.pose
            pose[keyPath: path] = min(range.upperBound, max(range.lowerBound, value / factor))
            return pose
        }
        return FramingNumberControl(title: title, value: (editor.artPoseDraft ?? frame.pose)[keyPath: path] * factor,
                                    range: (range.lowerBound * factor)...(range.upperBound * factor), preview: { value in
            if editor.artPoseDraft == nil { editor.selectArtFrame(overlay, frame: frame) }
            editor.previewArtPose(pose(value))
        }) { value in
            if editor.artPoseDraft == nil { editor.selectArtFrame(overlay, frame: frame) }
            editor.commitArtPosePreview(pose(value))
        }
    }

}
