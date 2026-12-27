import SwiftUI
import CutRoomCore

struct TextFrameControls: View {
    @ObservedObject var editor: EditorStore
    let clip: TextClip
    @State private var drag: (id: UUID, fraction: Double)?
    private var cursor: Double { editor.playhead - clip.start }
    private var frames: [TextKeyframe] { clip.editableFrames }
    private var key: TextKeyframe? { frames.first { $0.id == editor.selectedTextKeyID } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ApplyToAllFramesToggle(editor: editor, selection: .text(clip.id))
            ElementFrameRail(frames: frames.map { TimelinePositionDot(id: $0.id, fraction: $0.time / clip.duration) },
                             selectedID: key?.id, duration: clip.duration, cursor: cursor / clip.duration, kind: "Text", drag: $drag,
                             seek: { editor.seek(clip.start + $0 * clip.duration) },
                             select: { id in
                                 if let frame = frames.first(where: { $0.id == id }) { editor.selectTextFrame(clip, key: frame) }
                             }, move: { id, fraction in
                                 if let frame = frames.first(where: { $0.id == id }) { editor.moveTextFrame(clip, key: frame, to: fraction * clip.duration) }
                             })
                .overlay {
                    if ProcessInfo.processInfo.arguments.contains("--smoke-test") {
                        FramingControlProbe { NativeSmoke.textFrameRails[clip.id] = $0 }.allowsHitTesting(false)
                    }
                }
            HStack {
                Button("Add at Playhead") { editor.addTextFrame(clip.id, at: cursor) }
                    .disabled(!(0...clip.duration).contains(cursor) || frames.contains { abs($0.time - cursor) < 1.0 / 1200 })
                Button("Remove") { if let key { editor.removeTextFrame(clip.id, key: key) } }
                    .disabled(key == nil || key?.time == 0 || key?.time == clip.duration)
            }
            if let key {
                let displayed = drag.flatMap { $0.id == key.id ? $0.fraction * clip.duration : nil } ?? key.time
                Text("\(key.time == 0 ? "Start" : key.time == clip.duration ? "End" : "Frame"): \(timecode(displayed))").foregroundStyle(.secondary)
                slider("Horizontal", \.x, 0...1, key, factor: 100, unit: "%")
                slider("Vertical", \.y, 0...1, key, factor: 100, unit: "%")
                slider("Size", \.zoom, 0.1...10, key, factor: clip.size * 100, unit: "% H")
                slider("Rotation", \.rotation, -360...360, key, factor: 1, unit: "°")
                ElementMotionCurves(fraction: key.time / clip.duration, arrive: key.arrive, depart: key.depart) {
                    editor.changeTextEasing(arrive: $0, curve: $1)
                }
            }
        }.font(.caption)
    }

}

private extension TextFrameControls {
    func slider(_ label: String, _ path: WritableKeyPath<TextPose, Double>, _ range: ClosedRange<Double>,
                        _ frame: TextKeyframe, factor: Double, unit: String) -> some View {
        func pose(_ value: Double) -> TextPose {
            var changed = frame.pose
            changed[keyPath: path] = min(range.upperBound, max(range.lowerBound, value / factor))
            return changed
        }
        return FramingNumberControl(title: "\(label) (\(unit))", value: (editor.textPoseDraft ?? frame.pose)[keyPath: path] * factor,
                                    range: (range.lowerBound * factor)...(range.upperBound * factor), preview: { value in
            if editor.textPoseDraft == nil { editor.selectTextFrame(clip, key: frame) }
            editor.textPoseDraft = pose(value)
        }) { value in
            if editor.textPoseDraft == nil { editor.selectTextFrame(clip, key: frame) }
            editor.editTextPose(pose(value))
            editor.textPoseDraft = nil
        }
    }

}
