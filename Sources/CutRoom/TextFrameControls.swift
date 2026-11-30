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
                    let stack = key.effects(entering: enter)
                    if (enter ? key.time < clip.duration : key.time > 0) || !stack.isEmpty {
                        effectStack(stack, enter: enter)
                    }
                }
            }
            Button("Reset Appearance") { editor.resetTextAppearance(clip.id) }
                .help("Restore default appearance with identical Start and End frames. Keeps the text and timing.")
        }.font(.caption)
    }

    @ViewBuilder private func effectStack(_ stack: [TextEffect], enter: Bool) -> some View {
        let phase = enter ? "Enter" : "Exit"
        let available = TextAnimation.Style.allCases.filter { style in style != .none && !stack.contains { $0.animation.style == style } }
        HStack {
            Text(phase).bold()
            Menu("Add effect") {
                ForEach(available, id: \.self) { style in
                    Button(style.rawValue.capitalized) {
                        editor.editTextEffects(enter: enter, label: "Add \(phase) effect") {
                            $0.append(TextEffect(TextAnimation(style: style, edge: .left, enter: enter)))
                        }
                    }
                }
            }.disabled(available.isEmpty)
        }
        ForEach(stack, id: \.animation.style) { layer in
            layerControls(layer, enter: enter, phase: phase, canShare: stack.count > 1)
        }
    }

    private func layerControls(_ layer: TextEffect, enter: Bool, phase: String, canShare: Bool) -> some View {
        let style = layer.animation.style, name = style.rawValue.capitalized
        func update(_ change: (inout TextEffect) -> Void) {
            editor.editTextEffects(enter: enter, label: "Edit \(phase) \(name)") { stack in
                if let i = stack.firstIndex(where: { $0.animation.style == style }) { change(&stack[i]) }
            }
        }
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(name); Spacer()
                Button("Remove") {
                    editor.editTextEffects(enter: enter, label: "Remove \(phase) \(name)") {
                        $0.removeAll { $0.animation.style == style }
                    }
                }.accessibilityLabel("Remove \(phase) \(name)")
            }
            if style == .slide || style == .wipe {
                Picker(enter ? "From" : "Toward", selection: Binding(get: { layer.animation.edge(enter: enter) },
                    set: { edge in update { $0.animation = TextAnimation(style: style, edge: edge, enter: enter) } })) {
                    ForEach(TextAnimation.Edge.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }
            }
            if style == .wipe {
                Picker("Wipe edge", selection: Binding(get: { layer.gradient }, set: { group in update { $0.gradient = group } })) {
                    Text("Sharp").tag(nil as TextWipeGrouping?)
                    ForEach(TextWipeGrouping.allCases, id: \.self) { Text("Gradient: \($0.label)").tag(Optional($0)) }
                }
            }
            Picker("Curve", selection: Binding(get: { layer.curve }, set: { curve in update { $0.curve = curve } })) {
                ForEach(FramingEasing.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            let seconds = layer.duration ?? 0.35
            FramingNumberControl(title: "\(phase) \(name) duration (s)", value: seconds, range: 0...max(clip.duration, seconds)) { value in
                update { $0.duration = value }
            }
            if canShare {
                Button("Use timing for all \(phase) effects") {
                    editor.shareTextEffectTiming(enter: enter, from: layer)
                }
            }
        }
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
