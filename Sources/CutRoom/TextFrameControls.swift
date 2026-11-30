import SwiftUI
import CutRoomCore

struct TextFrameControls: View {
    @ObservedObject var editor: EditorStore
    let clip: TextClip
    private var local: Double { editor.textEditTime(clip) }
    private var key: TextKeyframe? { clip.keyframes.first { abs($0.time - local) < 1.0 / 1200 } }
    private var inRange: Bool {
        editor.sourceName == nil && editor.playhead >= clip.start && editor.playhead <= clip.start + clip.duration
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Text frames").font(.headline)
            Text("Position the playhead, then add a frame or drag the text in the movie preview.")
                .font(.caption).foregroundStyle(.secondary)
            if !clip.keyframes.isEmpty {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(clip.keyframes) { frame in
                            Button { editor.selectTextFrame(clip, key: frame) } label: {
                                Label(timecode(frame.time), systemImage: frame.id == key?.id ? "diamond.fill" : "diamond")
                            }.font(.caption).help("Select frame \(timecode(frame.time)) into this title")
                        }
                    }
                }
            }
            HStack {
                Button("Add Frame Here") { editor.addTextFrame(clip.id, at: local) }
                    .disabled(!inRange || key != nil)
                if let key {
                    Button("Remove Frame") { editor.removeTextFrame(clip.id, key: key) }
                }
            }
            Group {
                poseField("Horizontal (0–1)", \.x)
                poseField("Vertical (0–1)", \.y)
                poseField("Zoom", \.zoom)
                poseField("Rotation (°)", \.rotation)
                animationPicker("Enter", enter: true)
                animationPicker("Exit", enter: false)
            }.disabled(!inRange)
        }.font(.caption)
    }

    private func poseField(_ title: String, _ path: WritableKeyPath<TextPose, Double>) -> some View {
        LabeledContent(title) {
            TextField(title, value: Binding(get: { clip.pose(at: local)[keyPath: path] }, set: {
                var pose = clip.pose(at: local)
                pose[keyPath: path] = $0
                editor.editTextPose(clip.id, at: local, pose: pose)
            }), format: .number.precision(.fractionLength(0...3))).frame(width: 72)
        }
    }

    private func animationPicker(_ title: String, enter: Bool) -> some View {
        Picker(title, selection: Binding(get: {
            if let key { return enter ? key.enter : key.exit }
            return clip.keyframes.isEmpty && (enter || clip.animation == .fade) ? clip.animation : .none
        }, set: { editor.changeTextAnimation(clip.id, at: local, enter: enter, preset: $0) })) {
            ForEach(TextAnimation.allCases, id: \.self) { preset in
                Text(preset == .slideUp ? "Slide Up" : preset.rawValue.capitalized).tag(preset)
            }
        }
    }
}
