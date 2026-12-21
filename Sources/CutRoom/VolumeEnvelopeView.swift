import SwiftUI
import CutRoomCore

struct VolumeEnvelopeView: View {
    @ObservedObject var editor: EditorStore
    let clip: AudioClip
    @State private var selectedID: UUID?
    @State private var draft: VolumePoint?

    private var visualClip: Clip? {
        if let clip = editor.selectedClip, clip.id == self.clip.id { return clip }
        if let clip = editor.selectedOverlay?.clip, clip.id == self.clip.id { return clip }
        return nil
    }
    private var isReversed: Bool { visualClip?.isReversed ?? false }

    private var displayedClip: AudioClip {
        var result = clip
        if let draft, let index = result.volumePoints?.firstIndex(where: { $0.id == draft.id }) {
            result.volumePoints?[index] = draft
        }
        return result
    }

    private var selected: VolumePoint? {
        (clip.volumePoints ?? []).first { $0.id == selectedID && $0.time >= clip.sourceIn && $0.time <= clip.sourceOut }
    }

    var body: some View {
        VStack(spacing: 10) {
            chart
            controls
        }.textFieldStyle(.roundedBorder)
    }

    private var chart: some View {
            HStack(spacing: 6) {
                VStack {
                    Text("200%")
                    Spacer()
                    Text("100%")
                    Spacer()
                    Text("0%")
                }.font(.system(size: 9, design: .monospaced)).foregroundStyle(.secondary).frame(width: 32)
                GeometryReader { geometry in
                    plot(size: geometry.size)
                        .background {
                            if ProcessInfo.processInfo.arguments.contains("--smoke-test") { InspectorEnvelopeProbe(id: clip.id) }
                        }
                }
            }.frame(height: 130)
    }

    private func plot(size: CGSize) -> some View {
                    ZStack(alignment: .topLeading) {
                        Rectangle().fill(Color.black.opacity(0.25))
                            .gesture(SpatialTapGesture().onEnded { value in
                                let point = point(at: value.location, size: size)
                                selectedID = editor.setVolumePoint(time: point.time, gain: point.gain)
                            })
                        Path { path in
                            for fraction in [0.0, 0.5, 1.0] {
                                let vertical = 7 + fraction * (size.height - 14)
                                path.move(to: CGPoint(x: 7, y: vertical))
                                path.addLine(to: CGPoint(x: size.width - 7, y: vertical))
                            }
                        }.stroke(Color.white.opacity(0.15), style: StrokeStyle(lineWidth: 1, dash: [3, 3])).allowsHitTesting(false)
                        Path { path in
                            let times = [clip.sourceIn] + (displayedClip.volumePoints ?? []).filter { $0.time > clip.sourceIn && $0.time < clip.sourceOut }.map(\.time).sorted() + [clip.sourceOut]
                            for (index, time) in times.enumerated() {
                                let position = location(time: time, gain: displayedClip.envelopeGain(at: time), size: size)
                                if index == 0 { path.move(to: position) } else { path.addLine(to: position) }
                            }
                        }.stroke(studioAccent, lineWidth: 2).allowsHitTesting(false)
                        ForEach((displayedClip.volumePoints ?? []).filter { $0.time >= clip.sourceIn && $0.time <= clip.sourceOut }) { point in
                            handle(point, size: size)
                        }
                    }.coordinateSpace(name: "volume-envelope")
                        .help("Click to add a volume point. Drag a point to change its time and level.")
    }

    private func handle(_ point: VolumePoint, size: CGSize) -> some View {
                            Circle().fill(selectedID == point.id ? Color.yellow : studioAccent)
                                .frame(width: 12, height: 12)
                                .contentShape(Circle())
                                .position(location(time: point.time, gain: point.gain, size: size))
                                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("volume-envelope"))
                                    .onChanged { value in
                                        selectedID = point.id
                                        var changed = self.point(at: value.location, size: size)
                                        changed.id = point.id
                                        let others = (clip.volumePoints ?? []).filter { $0.id != point.id }
                                        let original = selected?.time ?? point.time
                                        let lower = others.filter { $0.time < original }.map(\.time).max().map { $0 + 1.0 / 600 } ?? clip.sourceIn
                                        let upper = others.filter { $0.time > original }.map(\.time).min().map { $0 - 1.0 / 600 } ?? clip.sourceOut
                                        changed.time = min(upper, max(lower, changed.time))
                                        draft = changed
                                    }.onEnded { _ in
                                        if let draft { editor.setVolumePoint(draft.id, time: draft.time, gain: draft.gain) }
                                        draft = nil
                                    })
                                .accessibilityLabel(Text("Volume point at \(isReversed ? clip.sourceOut - point.time : point.time - clip.sourceIn, specifier: "%.2f") seconds, \(point.gain * 100, specifier: "%.0f") percent"))
                                .accessibilityAddTraits(.isButton)
                                .accessibilityAction { selectedID = point.id }
    }

    @ViewBuilder
    private var controls: some View {
            HStack {
                Text("0:00")
                Spacer()
                Text(timecode(clip.duration))
            }.font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
            HStack {
                Button {
                    let start = editor.selectedClip.map { editor.project.start(of: $0.id) } ?? editor.selectedOverlay?.start ?? clip.start
                    let localTime = max(0, editor.playhead - start)
                    let sourceTime = visualClip?.sourceTime(atClipTime: localTime)
                        ?? clip.sourceIn + min(clip.duration, localTime)
                    selectedID = editor.setVolumePoint(time: min(clip.sourceOut, max(clip.sourceIn, sourceTime)), gain: clip.envelopeGain(at: sourceTime))
                } label: { Label("Add Point", systemImage: "plus") }
                    .help("Add a volume point at the playhead")
                Spacer()
                Button {
                    if let selectedID { editor.removeVolumePoint(selectedID); self.selectedID = nil }
                } label: { Image(systemName: "trash") }.disabled(selected == nil).help("Delete selected volume point")
                Button { editor.clearVolumePoints(); selectedID = nil } label: { Image(systemName: "arrow.counterclockwise") }
                    .disabled((clip.volumePoints ?? []).isEmpty).help("Reset volume envelope")
            }
            if let selected {
                LabeledContent("Point time (s)") {
                    TextField("Point time", value: Binding(get: { isReversed ? clip.sourceOut - selected.time : selected.time - clip.sourceIn }, set: {
                        guard $0.isFinite else { return }
                        let offset = min(clip.duration, max(0, $0))
                        editor.setVolumePoint(selected.id, time: isReversed ? clip.sourceOut - offset : clip.sourceIn + offset, gain: selected.gain)
                    }), format: .number.precision(.fractionLength(3))).frame(width: 72)
                }
                LabeledContent("Point level (%)") {
                    TextField("Point level", value: Binding(get: { selected.gain * 100 }, set: {
                        editor.setVolumePoint(selected.id, time: selected.time, gain: $0 / 100)
                    }), format: .number.precision(.fractionLength(0))).frame(width: 72)
                }
                Slider(value: Binding(get: { selected.gain }, set: {
                    editor.setVolumePoint(selected.id, time: selected.time, gain: $0)
                }), in: 0...2).accessibilityLabel("Selected volume point level")
            }
    }

    private func point(at location: CGPoint, size: CGSize) -> VolumePoint {
        let progress = min(1, max(0, (location.x - 7) / max(1, size.width - 14)))
        let gain = 2 * (1 - min(1, max(0, (location.y - 7) / max(1, size.height - 14))))
        let time = isReversed ? clip.sourceOut - progress * clip.duration : clip.sourceIn + progress * clip.duration
        return VolumePoint(time: time, gain: gain)
    }

    private func location(time: Double, gain: Double, size: CGSize) -> CGPoint {
        let progress = isReversed ? (clip.sourceOut - time) / max(0.0001, clip.duration) : (time - clip.sourceIn) / max(0.0001, clip.duration)
        return CGPoint(x: 7 + progress * (size.width - 14), y: 7 + (1 - gain / 2) * (size.height - 14))
    }
}

private struct InspectorEnvelopeProbe: NSViewRepresentable {
    let id: UUID

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        NativeSmoke.inspectorEnvelopeViews[id] = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { NativeSmoke.inspectorEnvelopeViews[id] = view }
}