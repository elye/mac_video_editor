import SwiftUI
import CutRoomCore

struct InspectorView: View {
    @ObservedObject var editor: EditorStore

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("INSPECTOR").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                if editor.selectedClip != nil || editor.selectedAudio != nil || editor.selectedBoundaryFrom != nil {
                    ToolButton(title: "Project settings", symbol: "slider.horizontal.3") {
                        editor.selectedClipID = nil
                        editor.selectedAudioID = nil
                        editor.selectedBoundaryFrom = nil
                    }
                }
            }.padding(.horizontal, 16).frame(height: 42)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let from = editor.selectedBoundaryFrom { transitionSettings(after: from) }
                    else if let clip = editor.selectedClip { videoSettings(clip) }
                    else if let audio = editor.selectedAudio { audioSettings(audio) }
                    else { projectSettings }
                }.padding(16)
            }
        }.background(Color(nsColor: .controlBackgroundColor).opacity(0.3)).disabled(editor.locked)
    }

    private var projectSettings: some View {
        Group {
            Text("Project").font(.headline)
            TextField("Project name", text: Binding(get: { editor.project.name }, set: { value in editor.edit("Rename") { $0.name = value } }))
                .textFieldStyle(.roundedBorder)
            section("Canvas") {
                Picker("Aspect ratio", selection: Binding(get: { editor.project.format }, set: { value in editor.edit("Canvas") { $0.format = value } })) {
                    ForEach(CanvasFormat.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).labelsHidden()
                LabeledContent("Resolution", value: "\(editor.project.format.width) x \(editor.project.format.height)")
                LabeledContent("Frame rate", value: "30 fps")
                LabeledContent("Duration", value: timecode(editor.project.duration))
            }
            section("Media") {
                LabeledContent("Video clips", value: String(editor.project.clips.count))
                LabeledContent("Audio layers", value: String(editor.project.audio.count))
                Button(action: editor.importMedia) { Label("Import Media", systemImage: "plus") }
            }
        }
    }

    @ViewBuilder
    private func videoSettings(_ clip: Clip) -> some View {
        Text(editor.media(clip.mediaID)?.name ?? "Video clip").font(.headline).lineLimit(2)
        Button(action: editor.split) { Label("Split at Playhead", systemImage: "scissors") }
            .disabled(editor.sourceName != nil || editor.playhead <= editor.project.start(of: clip.id) + 0.05 || editor.playhead >= editor.project.start(of: clip.id) + clip.duration - 0.05)
        if editor.nextClip(after: clip.id) != nil {
            Button { editor.selectBoundary(after: clip.id) } label: {
                Label("Transition to Next Clip", systemImage: "rectangle.on.rectangle")
            }
        }
        section("Source audio") {
            numeric("Volume", value: clipBinding(\.volume, "Volume"), range: 0...2, suffix: "x")
            Toggle("Mute", isOn: Binding(get: { clip.volume == 0 }, set: { editor.updateClip(\.volume, $0 ? 0 : 1, label: "Mute") }))
            DisclosureGroup("Volume points") { VolumeEnvelopeView(editor: editor, clip: clip.audioEnvelope).id(clip.id) }
        }
        section("Start & end transitions") {
            numeric("Fade in from black", value: clipBinding(\.fadeIn, "Fade in"), range: 0...max(0.01, min(3, clip.duration / 2)), suffix: "s")
            numeric("Fade out to black", value: clipBinding(\.fadeOut, "Fade out"), range: 0...max(0.01, min(3, clip.duration / 2)), suffix: "s")
        }
        section("Timing") {
            numeric("In", value: clipBinding(\.sourceIn, "Trim start"), range: 0...max(0, clip.sourceOut - 0.05), suffix: "s")
            numeric("Out", value: clipBinding(\.sourceOut, "Trim end"), range: min(clip.sourceIn + 0.05, clip.sourceOut)...max(clip.sourceOut, editor.media(clip.mediaID)?.duration ?? 0), suffix: "s")
            Picker("Speed", selection: clipBinding(\.speed, "Speed")) {
                ForEach([0.25, 0.5, 1, 1.5, 2, 4], id: \.self) { Text("\($0, specifier: "%.2g")x").tag($0) }
            }
            LabeledContent("Duration", value: timecode(clip.duration))
        }
        section("Color & framing") {
            Picker("Look", selection: clipBinding(\.look, "Look")) {
                ForEach(Look.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            numeric("Exposure", value: clipBinding(\.exposure, "Exposure"), range: -2...2, suffix: "EV")
            numeric("Saturation", value: clipBinding(\.saturation, "Saturation"), range: 0...2, suffix: "x")
            numeric("Zoom", value: clipBinding(\.zoom, "Zoom"), range: 1...3, suffix: "x")
        }
        section("Title") {
            TextField("Title text", text: Binding(get: { clip.title }, set: { editor.updateClip(\.title, String($0.prefix(160)), label: "Title") }), axis: .vertical)
                .lineLimit(2...4).textFieldStyle(.roundedBorder)
            Picker("Position", selection: clipBinding(\.titleAtBottom, "Title position")) {
                Text("Lower third").tag(true)
                Text("Center").tag(false)
            }.pickerStyle(.segmented).labelsHidden()
        }
        Button("Reset Adjustments") {
            editor.edit("Reset adjustments") { project in
                guard let index = project.clips.firstIndex(where: { $0.id == clip.id }) else { return }
                project.clips[index].look = .original
                project.clips[index].exposure = 0
                project.clips[index].saturation = 1
                project.clips[index].zoom = 1
            }
        }
    }

    @ViewBuilder
    private func audioSettings(_ clip: AudioClip) -> some View {
        Text(editor.media(clip.mediaID)?.name ?? "Audio clip").font(.headline).lineLimit(2)
        Button(action: editor.split) { Label("Split at Playhead", systemImage: "scissors") }
            .disabled(editor.sourceName != nil || editor.playhead <= clip.start + 0.05 || editor.playhead >= clip.start + clip.duration - 0.05)
        section("Volume envelope") {
            VolumeEnvelopeView(editor: editor, clip: clip).id(clip.id)
        }
        section("Placement") {
            numeric("Start", value: audioBinding(\.start, "Audio start"), range: 0...max(0.01, editor.project.duration), suffix: "s")
            numeric("In", value: audioBinding(\.sourceIn, "Audio in"), range: 0...max(0, clip.sourceOut - 0.05), suffix: "s")
            numeric("Out", value: audioBinding(\.sourceOut, "Audio out"), range: min(clip.sourceIn + 0.05, clip.sourceOut)...max(clip.sourceOut, editor.media(clip.mediaID)?.duration ?? 0), suffix: "s")
            if clip.start >= editor.project.duration { Label("Outside video duration", systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
        }
        section("Mix") {
            numeric("Volume", value: audioBinding(\.volume, "Audio volume"), range: 0...2, suffix: "x")
            Toggle("Mute", isOn: Binding(get: { clip.volume == 0 }, set: { editor.updateAudio(\.volume, $0 ? 0 : 1, label: "Mute music") }))
            numeric("Fade in", value: audioBinding(\.fadeIn, "Audio fade in"), range: 0...max(0.01, min(5, clip.duration / 2)), suffix: "s")
            numeric("Fade out", value: audioBinding(\.fadeOut, "Audio fade out"), range: 0...max(0.01, min(5, clip.duration / 2)), suffix: "s")
        }
    }

    @ViewBuilder
    private func transitionSettings(after from: UUID) -> some View {
        let maximum = editor.project.maximumTransitionFrames(after: from)
        Text("Transition").font(.headline)
        if let first = editor.project.clips.first(where: { $0.id == from }), let next = editor.nextClip(after: from) {
            HStack {
                Text(editor.media(first.mediaID)?.name ?? "Outgoing").lineLimit(1)
                Image(systemName: "arrow.right").foregroundStyle(.secondary)
                Text(editor.media(next.mediaID)?.name ?? "Incoming").lineLimit(1)
            }.font(.caption)
        }
        section("Style") {
            Picker("Transition", selection: Binding<TransitionStyle?>(get: { editor.selectedTransition?.style }, set: editor.setTransition)) {
                Text("None (Cut)").tag(nil as TransitionStyle?)
                ForEach(TransitionStyle.allCases, id: \.self) { Text($0.name).tag(Optional($0)) }
            }.labelsHidden().disabled(maximum == 0)
            if maximum == 0 { Text("Clips are too short for an overlap.").foregroundStyle(.secondary) }
        }
        if let transition = editor.selectedTransition {
            section("Timing") {
                Stepper(value: Binding(get: { editor.selectedTransition?.durationFrames ?? transition.durationFrames },
                                       set: { editor.updateTransition(\.durationFrames, $0, label: "Transition duration") }), in: 1...max(1, maximum)) {
                    Text("\(transition.durationFrames) frames").monospacedDigit()
                }
                Slider(value: Binding(get: { Double(editor.selectedTransition?.durationFrames ?? transition.durationFrames) },
                                      set: { editor.updateTransition(\.durationFrames, Int($0.rounded()), label: "Transition duration") }), in: 1...Double(max(1, maximum)), step: 1)
                    .accessibilityLabel("Transition duration in frames")
                LabeledContent("Overlap", value: String(format: "%.2f s", transition.duration))
                LabeledContent("Maximum", value: "\(maximum) frames")
                LabeledContent("Movie duration", value: timecode(editor.project.duration))
            }
            section("Source audio") {
                Picker("Crossfade", selection: Binding(get: { editor.selectedTransition?.audio ?? transition.audio },
                                                       set: { editor.updateTransition(\.audio, $0, label: "Transition audio") })) {
                    ForEach(TransitionAudio.allCases, id: \.self) { Text($0.name).tag($0) }
                }.labelsHidden()
            }
            Button(action: editor.previewBoundary) { Label("Preview Transition", systemImage: "play.fill") }
                .disabled(editor.isBuilding || editor.sourceName != nil)
            Button(role: .destructive) { editor.setTransition(nil) } label: { Label("Remove Transition", systemImage: "trash") }
        }
    }

    private func section<Content: View>(_ name: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Divider()
            Text(name).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            content()
        }.font(.system(size: 12))
    }

    private func numeric(_ name: String, value: Binding<Double>, range: ClosedRange<Double>, suffix: String) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(name)
                Spacer()
                TextField(name, value: value, format: .number.precision(.fractionLength(2)))
                    .textFieldStyle(.plain).multilineTextAlignment(.trailing).font(.system(size: 11, design: .monospaced)).frame(width: 56)
                Text(suffix).foregroundStyle(.secondary).font(.system(size: 10)).frame(width: 14, alignment: .leading)
            }
            Slider(value: Binding(get: { min(range.upperBound, max(range.lowerBound, value.wrappedValue)) }, set: { value.wrappedValue = $0 }), in: range)
                .controlSize(.small).accessibilityLabel(name)
        }
    }

    private func clipBinding<Value>(_ key: WritableKeyPath<Clip, Value>, _ label: String) -> Binding<Value> {
        let original = editor.selectedClip!
        return Binding(get: { (editor.selectedClip ?? original)[keyPath: key] }, set: { editor.updateClip(key, $0, label: label) })
    }

    private func audioBinding<Value>(_ key: WritableKeyPath<AudioClip, Value>, _ label: String) -> Binding<Value> {
        let original = editor.selectedAudio!
        return Binding(get: { (editor.selectedAudio ?? original)[keyPath: key] }, set: { editor.updateAudio(key, $0, label: label) })
    }
}