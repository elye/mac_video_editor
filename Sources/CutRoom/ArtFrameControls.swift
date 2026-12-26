import SwiftUI
import CutRoomCore

struct ArtFrameControls: View {
    @ObservedObject var editor: EditorStore
    let overlay: OverlayClip
    @State private var drag: (id: UUID, time: Double)?
    private var frames: [ArtKeyframe] { overlay.editableArtFrames }
    private var selected: ArtKeyframe? { frames.first { $0.id == editor.selectedArtKeyID } }
    private var cursor: Double { (editor.playhead - overlay.start) / overlay.duration }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Art frames").font(.subheadline)
            rail
            HStack {
                Button("Add at Playhead") { editor.addArtFrame(overlay, at: cursor) }
                    .disabled(!(0...1).contains(cursor) || frames.contains { abs($0.time - cursor) * overlay.duration < 1.0 / 1200 })
                Button("Remove") { if let selected { editor.removeArtFrame(overlay, frame: selected) } }
                    .disabled(selected == nil || selected?.time == 0 || selected?.time == 1)
            }
            if let selected {
                Text("\(selected.time == 0 ? "Start" : selected.time == 1 ? "End" : "Frame"): \(timecode((drag?.time ?? selected.time) * overlay.duration))")
                    .foregroundStyle(.secondary)
                control("Horizontal (%)", \.x, 0...1, selected, factor: 100)
                control("Vertical (%)", \.y, 0...1, selected, factor: 100)
                control("Width (%)", \.width, 0.05...1, selected, factor: 100)
                control("Height (%)", \.height, 0.05...1, selected, factor: 100)
                control("Rotation (°)", \.rotation, -180...180, selected, factor: 1)
                ForEach([true, false], id: \.self) { arrive in
                    if arrive ? selected.time > 0 : selected.time < 1 {
                        Picker(arrive ? "Motion: Arrive" : "Motion: Depart", selection: Binding(
                            get: { arrive ? selected.arrive : selected.depart },
                            set: { curve in editor.editArtFrame("Art motion curve") { if arrive { $0.arrive = curve } else { $0.depart = curve } } })) {
                                ForEach(FramingEasing.allCases, id: \.self) { Text($0.title).tag($0) }
                            }
                    }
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
            editor.artPoseDraft = pose(value)
        }) { value in
            if editor.artPoseDraft == nil { editor.selectArtFrame(overlay, frame: frame) }
            editor.artPoseDraft = nil
            editor.editArtPose(pose(value))
        }
    }

    private var rail: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width - 16)
            ZStack(alignment: .leading) {
                Capsule().fill(.secondary.opacity(0.5)).frame(height: 3).padding(.horizontal, 8)
                Rectangle().fill(.clear).contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0).onChanged {
                    editor.seek(overlay.start + min(1, max(0, ($0.location.x - 8) / width)) * overlay.duration)
                })
                Rectangle().fill(.secondary).frame(width: 2, height: 22)
                    .offset(x: 7 + width * min(1, max(0, cursor))).allowsHitTesting(false)
                ForEach(frames) { frame in
                    let time = drag.flatMap { $0.id == frame.id ? $0.time : nil } ?? frame.time
                    Circle().fill(selected?.id == frame.id ? Color.yellow : studioAccent)
                        .frame(width: 10, height: 10).frame(width: 16, height: 28).contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("artFrameRail"))
                            .onChanged { value in
                                guard frame.time > 0, frame.time < 1, abs(value.translation.width) > 2 else { return }
                                drag = (frame.id, boundedTime(frame, frame.time + value.translation.width / width))
                            }.onEnded { _ in
                                if let drag, drag.id == frame.id { editor.moveArtFrame(overlay, frame: frame, to: drag.time) }
                                else { editor.selectArtFrame(overlay, frame: frame) }
                                drag = nil
                            })
                        .accessibilityLabel("Art frame at \(timecode(time * overlay.duration))")
                        .accessibilityAddTraits(.isButton).accessibilityAction { editor.selectArtFrame(overlay, frame: frame) }
                        .accessibilityAdjustableAction { direction in
                            editor.moveArtFrame(overlay, frame: frame,
                                                to: boundedTime(frame, frame.time + (direction == .increment ? 0.1 : -0.1) / overlay.duration))
                        }
                        .offset(x: width * time)
                }
            }.coordinateSpace(name: "artFrameRail")
        }.frame(height: 28)
    }

    private func boundedTime(_ frame: ArtKeyframe, _ time: Double) -> Double {
        let gap = min(1.0 / 600 / overlay.duration, 0.5)
        let lower = frames.last { $0.time < frame.time }.map { min(frame.time, $0.time + gap) } ?? 0
        let upper = frames.first { $0.time > frame.time }.map { max(frame.time, $0.time - gap) } ?? 1
        return min(upper, max(lower, time))
    }
}
