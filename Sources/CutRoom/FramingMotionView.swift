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

struct FramingMotionView: View {
    @ObservedObject var editor: EditorStore
    let clipID: UUID
    let initialID: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var segmentID: UUID?

    private var clip: Clip? { editor.visualClip(clipID) }
    private var points: [FramingKeyframe] {
        guard let clip else { return [] }
        return (clip.framingKeyframes ?? []).filter { $0.time >= clip.sourceIn && $0.time <= clip.sourceOut }.sorted { $0.time < $1.time }
    }
    private var index: Int { points.firstIndex(where: { $0.id == segmentID }) ?? 0 }

    var body: some View {
        let frames = points
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Frame-to-Frame Motion").font(.title2)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if let clip, frames.count > 1 {
                Picker("Segment", selection: Binding(get: { frames[min(index, frames.count - 2)].id }, set: { segmentID = $0 })) {
                    ForEach(Array(frames.dropLast())) { point in
                        let i = frames.firstIndex(where: { $0.id == point.id }) ?? 0
                        Text("\(timecode((point.time - clip.sourceIn) / clip.speed)) → \(timecode((frames[i + 1].time - clip.sourceIn) / clip.speed))").tag(point.id)
                    }
                }
                let left = frames[min(index, frames.count - 2)]
                let right = frames[min(index + 1, frames.count - 1)]
                HStack {
                    Picker("Out of first frame", selection: Binding(get: { left.outgoingEasing }, set: {
                        editor.setFramingEasing(clipID, point: left, incoming: left.incomingEasing, outgoing: $0)
                    })) { ForEach(FramingEasing.allCases, id: \.self) { Text($0.title).tag($0) } }
                    Picker("Into next frame", selection: Binding(get: { right.incomingEasing }, set: {
                        editor.setFramingEasing(clipID, point: right, incoming: $0, outgoing: right.outgoingEasing)
                    })) { ForEach(FramingEasing.allCases, id: \.self) { Text($0.title).tag($0) } }
                }
                Text(left.outgoingCurve == nil ? "Preset curve · Ease on both ends starts and finishes gently." : "Custom curve · Dots override the presets for this segment.")
                    .font(.callout).foregroundStyle(.secondary)
                FramingCurveGraph(clip: clip, left: left, right: right) { dots in
                    editor.setFramingCurve(clipID, keyframeID: left.id, points: dots)
                }.id(left.id)
                HStack {
                    Button("Use Presets") { editor.setFramingCurve(clipID, keyframeID: left.id, points: nil) }
                    Spacer()
                    Text("Horizontal: elapsed time   •   Vertical: motion progress").font(.caption)
                }
                Text("Double-click the graph to add a dot. Drag dots to adjust the speed; right-click a dot to remove it. Progress cannot run backwards. This changes camera motion, not clip duration or playback speed.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else { Text("Add at least two frames to edit motion.") }
        }.padding(20).frame(width: 650, height: 500).preferredColorScheme(.dark).tint(studioAccent)
        .onAppear {
            if let i = points.firstIndex(where: { $0.id == initialID }), points.count > 1 {
                segmentID = points[min(i, points.count - 2)].id
            }
        }
    }
}

private struct FramingCurveGraph: View {
    let clip: Clip
    let left: FramingKeyframe
    let right: FramingKeyframe
    let commit: ([FramingCurvePoint]) -> Void
    @State private var draft: [FramingCurvePoint]?
    private var dots: [FramingCurvePoint] { draft ?? left.outgoingCurve ?? [] }

    var body: some View {
        GeometryReader { geometry in
            let size = CGSize(width: max(1, geometry.size.width - 20), height: max(1, geometry.size.height - 20))
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.35))
                Path { path in
                    for i in 0...4 {
                        let fraction = Double(i) / 4
                        path.move(to: CGPoint(x: 10 + fraction * size.width, y: 10))
                        path.addLine(to: CGPoint(x: 10 + fraction * size.width, y: size.height + 10))
                        path.move(to: CGPoint(x: 10, y: 10 + fraction * size.height))
                        path.addLine(to: CGPoint(x: size.width + 10, y: 10 + fraction * size.height))
                    }
                }.stroke(Color.white.opacity(0.12), lineWidth: 1)
                Path { path in
                    var start = left
                    if let draft { start.outgoingCurve = draft }
                    for i in 0...160 {
                        let time = Double(i) / 160
                        let progress = clip.framingProgress(from: start, to: right, fraction: time)
                        let position = CGPoint(x: 10 + time * size.width, y: 10 + (1 - progress) * size.height)
                        if i == 0 { path.move(to: position) } else { path.addLine(to: position) }
                    }
                }.stroke(studioAccent, lineWidth: 2).allowsHitTesting(false)
                ForEach(dots) { dot in
                    Circle().fill(Color.yellow).frame(width: 12, height: 12)
                        .position(x: 10 + dot.time * size.width, y: 10 + (1 - dot.progress) * size.height)
                        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("motion-curve")).onChanged { value in
                            var changed = dots
                            guard let i = changed.firstIndex(where: { $0.id == dot.id }) else { return }
                            let previousTime = i == 0 ? 0 : changed[i - 1].time
                            let nextTime = i + 1 == changed.count ? 1 : changed[i + 1].time
                            let previousProgress = i == 0 ? 0 : changed[i - 1].progress
                            let nextProgress = i + 1 == changed.count ? 1 : changed[i + 1].progress
                            changed[i].time = min(nextTime - 0.001, max(previousTime + 0.001, (value.location.x - 10) / size.width))
                            changed[i].progress = min(nextProgress, max(previousProgress, 1 - (value.location.y - 10) / size.height))
                            draft = changed
                        }.onEnded { _ in if let draft { commit(draft) }; draft = nil }, including: .all)
                        .contextMenu { Button("Remove Dot", role: .destructive) { commit(dots.filter { $0.id != dot.id }) } }
                        .accessibilityLabel("Motion dot: \(Int(dot.time * 100)) percent time, \(Int(dot.progress * 100)) percent progress")
                }
            }
            .coordinateSpace(name: "motion-curve")
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture(count: 2).onEnded { value in
                let time = min(0.999, max(0.001, (value.location.x - 10) / size.width))
                guard !dots.contains(where: { abs($0.time - time) < 0.002 }) else { return }
                let previous = dots.last(where: { $0.time < time })?.progress ?? 0
                let next = dots.first(where: { $0.time > time })?.progress ?? 1
                let progress = min(next, max(previous, 1 - (value.location.y - 10) / size.height))
                commit((dots + [FramingCurvePoint(time: time, progress: progress)]).sorted { $0.time < $1.time })
            })
        }.frame(height: 240)
        .background {
            if ProcessInfo.processInfo.arguments.contains("--smoke-test") {
                FramingControlProbe { NativeSmoke.framingCurveView = $0 }
            }
        }
    }
}
