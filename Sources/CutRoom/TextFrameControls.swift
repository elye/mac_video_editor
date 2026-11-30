import SwiftUI
import CutRoomCore

struct TextFrameControls: View {
    @ObservedObject var editor: EditorStore
    let clip: TextClip
    @State private var drag: (id: UUID, time: Double)?
    private var cursor: Double { editor.playhead - clip.start }
    private var frames: [TextKeyframe] { clip.editableFrames }
    private var key: TextKeyframe? { frames.first { $0.id == editor.selectedTextKeyID } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Text frames").font(.subheadline)
            rail
            HStack {
                Button("Add at Playhead") { editor.addTextFrame(clip.id, at: cursor) }
                    .disabled(!(0...clip.duration).contains(cursor) || frames.contains { abs($0.time - cursor) < 1.0 / 1200 })
                Button("Remove") { if let key { editor.removeTextFrame(clip.id, key: key) } }
                    .disabled(key == nil || key?.time == 0 || key?.time == clip.duration)
            }
            if let key {
                Text("\(key.time == 0 ? "Start" : key.time == clip.duration ? "End" : "Frame"): \(timecode(drag?.time ?? key.time))").foregroundStyle(.secondary)
                slider("Horizontal", \.x, 0...1, key, factor: 100, unit: "%")
                slider("Vertical", \.y, 0...1, key, factor: 100, unit: "%")
                slider("Size", \.zoom, 0.1...10, key, factor: clip.size * 100, unit: "% H")
                slider("Rotation", \.rotation, -360...360, key, factor: 1, unit: "°")
                ForEach([true, false], id: \.self) { enter in
                    if enter ? key.time > 0 : key.time < clip.duration {
                        Picker(enter ? "Motion: Arrive" : "Motion: Depart", selection: Binding(get: { enter ? key.arrive : key.depart },
                            set: { editor.changeTextEasing(arrive: enter, curve: $0) })) {
                            ForEach(FramingEasing.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                        }
                    }
                }
                ForEach([true, false], id: \.self) { enter in
                    if (enter ? key.time < clip.duration : key.time > 0) || (enter ? key.enter : key.exit) != .none {
                        let effect = enter ? key.enter : key.exit
                        Picker(enter ? "Enter" : "Exit", selection: Binding(get: { effect.style },
                            set: { editor.changeTextAnimation(enter: enter, preset: TextAnimation(style: $0, edge: effect.edge(enter: enter), enter: enter)) })) {
                            ForEach(TextAnimation.Style.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                        }
                        if effect.style == .slide || effect.style == .wipe {
                            Picker(enter ? "From" : "Toward", selection: Binding(get: { effect.edge(enter: enter) },
                                set: { editor.changeTextAnimation(enter: enter, preset: TextAnimation(style: effect.style, edge: $0, enter: enter)) })) {
                                ForEach(TextAnimation.Edge.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                            }
                            Toggle(enter ? "Also fade in" : "Also fade out", isOn: Binding(get: { enter ? key.fadeOnEnter : key.fadeOnExit },
                                set: { editor.changeTextEffectFade(enter: enter, enabled: $0) }))
                            if effect.style == .wipe && (enter ? key.fadeOnEnter : key.fadeOnExit) {
                                Picker("Gradient", selection: Binding(get: { enter ? key.enterWipeGrouping : key.exitWipeGrouping },
                                    set: { editor.changeTextWipeGrouping(enter: enter, grouping: $0) })) {
                                    ForEach(TextWipeGrouping.allCases, id: \.self) { Text($0.label).tag($0) }
                                }
                            }
                        }
                        if effect != .none {
                            Picker(enter ? "Enter curve" : "Exit curve", selection: Binding(get: {
                                (enter ? key.enterCurve : key.exitCurve) ?? effect.defaultEffectCurve
                            }, set: { editor.changeTextEffectCurve(enter: enter, curve: $0) })) {
                                ForEach(FramingEasing.allCases, id: \.self) { Text($0.title).tag($0) }
                            }
                            let seconds = (enter ? key.enterDuration : key.exitDuration) ?? 0.35
                            FramingNumberControl(title: enter ? "Enter duration (s)" : "Exit duration (s)",
                                                 value: seconds, range: 0...max(clip.duration, seconds)) {
                                editor.changeTextEffectDuration(enter: enter, seconds: $0)
                            }
                        }
                    }
                }
            }
            Button("Reset Appearance") { editor.resetTextAppearance(clip.id) }
                .help("Restore default appearance with identical Start and End frames. Keeps the text and timing.")
        }.font(.caption)
    }

    private func slider(_ label: String, _ path: WritableKeyPath<TextPose, Double>, _ range: ClosedRange<Double>,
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

    private var rail: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width - 16)
            ZStack(alignment: .leading) {
                Capsule().fill(.secondary.opacity(0.5)).frame(height: 3).padding(.horizontal, 8)
                Rectangle().fill(.clear).contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0).onChanged {
                    editor.seek(clip.start + min(1, max(0, ($0.location.x - 8) / width)) * clip.duration)
                })
                Rectangle().fill(.secondary).frame(width: 2, height: 22)
                    .offset(x: 7 + width * min(1, max(0, cursor / clip.duration))).allowsHitTesting(false)
                ForEach(frames) { frame in
                    let time = drag.flatMap { $0.id == frame.id ? $0.time : nil } ?? frame.time
                    Circle().fill(key?.id == frame.id ? Color.yellow : studioAccent)
                        .frame(width: 10, height: 10).frame(width: 16, height: 28).contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("textFrameRail"))
                            .onChanged { value in
                                guard frame.time > 0, frame.time < clip.duration, abs(value.translation.width) > 2 else { return }
                                drag = (frame.id, boundedTime(frame, frame.time + value.translation.width / width * clip.duration))
                            }.onEnded { _ in
                                if let drag, drag.id == frame.id { editor.moveTextFrame(clip, key: frame, to: drag.time) }
                                else { editor.selectTextFrame(clip, key: frame) }
                                drag = nil
                            })
                        .accessibilityLabel("Text frame at \(timecode(time))")
                        .accessibilityAddTraits(.isButton).accessibilityAction { editor.selectTextFrame(clip, key: frame) }
                        .accessibilityAdjustableAction { direction in
                            editor.moveTextFrame(clip, key: frame, to: boundedTime(frame, frame.time + (direction == .increment ? 0.1 : -0.1)))
                        }
                        .offset(x: width * time / clip.duration)
                }
            }.coordinateSpace(name: "textFrameRail")
        }.frame(height: 28)
        .overlay {
            if ProcessInfo.processInfo.arguments.contains("--smoke-test") {
                FramingControlProbe { NativeSmoke.textFrameRails[clip.id] = $0 }.allowsHitTesting(false)
            }
        }
    }

    private func boundedTime(_ frame: TextKeyframe, _ time: Double) -> Double {
        let lower = frames.last { $0.time < frame.time }.map { min(frame.time, $0.time + 1.0 / 600) } ?? 0
        let upper = frames.first { $0.time > frame.time }.map { max(frame.time, $0.time - 1.0 / 600) } ?? clip.duration
        return min(upper, max(lower, time))
    }
}
