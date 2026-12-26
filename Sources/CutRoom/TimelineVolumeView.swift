import SwiftUI
import CutRoomCore

struct TimelineVolumeView: View {
    @ObservedObject var editor: EditorStore
    let clip: AudioClip
    var moveClip: ((Double) -> Void)? = nil
    var finishClipMove: (() -> Void)? = nil
    let select: () -> Void
    @State private var movingClip: Bool?
    @GestureState private var draggingLine = false
    @State private var draftVolume: Double?
    @State private var draftPoint: VolumePoint?

    private var isReversed: Bool {
        editor.project.clips.first { $0.id == clip.id }?.isReversed
            ?? editor.project.overlays.first { $0.id == clip.id }?.clip.isReversed
            ?? false
    }
    private var maximum: Double { max(2, clip.volume * ((clip.volumePoints ?? []).map(\.gain).max() ?? 1)) }
    private var displayed: AudioClip {
        var result = clip
        result.volume = draftVolume ?? clip.volume
        if let draftPoint, let index = result.volumePoints?.firstIndex(where: { $0.id == draftPoint.id }) {
            result.volumePoints?[index] = draftPoint
        }
        return result
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Color.black.opacity(0.65))
                    .gesture(SpatialTapGesture(count: 2).onEnded { value in add(at: value.location, size: geometry.size) })
                    .onTapGesture { select() }
                curve(size: geometry.size).stroke(studioAccent, lineWidth: 2).allowsHitTesting(false)
                curve(size: geometry.size).stroke(Color.white.opacity(0.001), lineWidth: 12)
                    .gesture(SpatialTapGesture(count: 2).onEnded { value in add(at: value.location, size: geometry.size) })
                    .simultaneousGesture(DragGesture(minimumDistance: 3, coordinateSpace: .named("timeline"))
                        .updating($draggingLine) { _, active, _ in active = true }
                        .onChanged { value in
                            if movingClip == nil {
                                movingClip = moveClip != nil && abs(value.translation.width) > abs(value.translation.height)
                            }
                            if movingClip == true {
                                moveClip?(value.translation.width)
                                return
                            }
                            if draftVolume == nil { select(); editor.beginVolumeGesture() }
                            let localStart = geometry.frame(in: .named("timeline"))
                            let sourceTime = sourceTime(at: value.startLocation.x - localStart.minX, width: geometry.size.width)
                            let multiplier = max(0.1, clip.envelopeGain(at: sourceTime))
                            draftVolume = min(2, max(0, clip.volume - value.translation.height / max(1, geometry.size.height - 12) * maximum / multiplier))
                        }.onEnded { _ in
                            if movingClip == true { finishClipMove?() }
                            else if let draftVolume { editor.setSelectedVolume(draftVolume) }
                            movingClip = nil
                            draftVolume = nil
                        })
                    .help(moveClip == nil
                          ? "Drag the line to adjust volume. Double-click to add a volume point."
                          : "Drag horizontally to move the clip, or vertically to adjust volume. Double-click to add a volume point.")
                ForEach((displayed.volumePoints ?? []).filter { $0.time >= clip.sourceIn && $0.time <= clip.sourceOut }) { point in
                    pointHandle(point, size: geometry.size)
                }
                ForEach([clip.sourceIn, clip.sourceOut], id: \.self) { time in
                    if !(displayed.volumePoints ?? []).contains(where: { abs($0.time - time) < 1.0 / 1200 }) {
                        Button {
                            select()
                            editor.setVolumePoint(time: time, gain: clip.envelopeGain(at: time))
                        } label: {
                            Circle().fill(studioAccent).frame(width: 10, height: 10)
                        }.buttonStyle(.plain)
                            .position(location(time: time, gain: displayed.envelopeGain(at: time), size: geometry.size))
                            .accessibilityLabel(time == clip.sourceIn ? "Start volume point" : "End volume point")
                            .help("Click to edit this endpoint's volume.")
                    }
                }
            }.coordinateSpace(name: clip.id)
        }.clipped()
            .onChange(of: draggingLine) { _, active in
                if !active { cancelLineDrag() }
            }
            .onDisappear { cancelLineDrag() }
            .background {
                if ProcessInfo.processInfo.arguments.contains("--smoke-test") { TimelineVolumeProbe(id: clip.id) }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Clip volume envelope")
            .accessibilityIdentifier("timeline-volume-\(clip.id)")
    }

    private func cancelLineDrag() {
        if movingClip == true { finishClipMove?() }
        movingClip = nil
        draftVolume = nil
    }

    private func curve(size: CGSize) -> Path {
        Path { path in
            let times = [clip.sourceIn] + (displayed.volumePoints ?? []).filter { $0.time > clip.sourceIn && $0.time < clip.sourceOut }.map(\.time).sorted() + [clip.sourceOut]
            for (index, time) in times.enumerated() {
                let position = location(time: time, gain: displayed.envelopeGain(at: time), size: size)
                if index == 0 { path.move(to: position) } else { path.addLine(to: position) }
            }
        }
    }

    private func pointHandle(_ point: VolumePoint, size: CGSize) -> some View {
        Circle().fill(draftPoint?.id == point.id ? Color.yellow : studioAccent)
            .frame(width: 10, height: 10)
            .position(location(time: point.time, gain: point.gain, size: size))
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named(clip.id)).onChanged { value in
                if draftPoint == nil { select(); editor.beginVolumeGesture() }
                let original = clip.volumePoints?.first(where: { $0.id == point.id }) ?? point
                let others = (clip.volumePoints ?? []).filter { $0.id != point.id }
                let lower = others.filter { $0.time < original.time }.map(\.time).max().map { $0 + 1.0 / 600 } ?? clip.sourceIn
                let upper = others.filter { $0.time > original.time }.map(\.time).min().map { $0 - 1.0 / 600 } ?? clip.sourceOut
                var changed = original
                changed.time = min(upper, max(lower, sourceTime(at: value.location.x, width: size.width)))
                changed.gain = gain(at: value.location.y, height: size.height)
                draftPoint = changed
            }.onEnded { _ in
                if let draftPoint {
                    if clip.volume == 0 { editor.setSelectedVolume(1) }
                    editor.setVolumePoint(draftPoint.id, time: draftPoint.time, gain: draftPoint.gain)
                }
                draftPoint = nil
            })
            .contextMenu {
                Button("Delete Volume Point", systemImage: "trash", role: .destructive) { select(); editor.removeVolumePoint(point.id) }
            }
            .help("Drag to adjust time and volume. Right-click to delete this point.")
            .accessibilityLabel(Text("Volume point, \(point.gain * clip.volume * 100, specifier: "%.0f") percent"))
    }

    private func add(at position: CGPoint, size: CGSize) {
        select()
        if clip.volume == 0 { editor.setSelectedVolume(1) }
        editor.setVolumePoint(time: sourceTime(at: position.x, width: size.width), gain: gain(at: position.y, height: size.height))
    }

    private func sourceTime(at horizontal: Double, width: Double) -> Double {
        let progress = min(1, max(0, (horizontal - 6) / max(1, width - 12)))
        return isReversed ? clip.sourceOut - progress * clip.duration : clip.sourceIn + progress * clip.duration
    }

    private func gain(at vertical: Double, height: Double) -> Double {
        min(2, max(0, (1 - (vertical - 6) / max(1, height - 12)) * maximum / (clip.volume == 0 ? 1 : clip.volume)))
    }

    private func location(time: Double, gain: Double, size: CGSize) -> CGPoint {
        let progress = isReversed ? (clip.sourceOut - time) / max(0.0001, clip.duration) : (time - clip.sourceIn) / max(0.0001, clip.duration)
        return CGPoint(x: 6 + progress * max(1, size.width - 12),
                y: 6 + (1 - displayed.volume * gain / maximum) * max(1, size.height - 12))
    }
}

private struct TimelineVolumeProbe: NSViewRepresentable {
    let id: UUID

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        NativeSmoke.volumeViews[id] = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { NativeSmoke.volumeViews[id] = view }
}

struct TimelineClipMenu: View {
    @ObservedObject var editor: EditorStore
    let id: UUID
    let video: Bool
    let settings: () -> Void

    private var isPicture: Bool {
        guard let clip = editor.project.clips.first(where: { $0.id == id }) else { return false }
        return editor.media(clip.mediaID)?.kind == .image
    }

    private func select() {
        let position = editor.playhead
        let timeline = editor.sourceName == nil
        if video { editor.selectClip(id) } else { editor.selectAudio(id) }
        let start = video ? editor.project.start(of: id) : (editor.selectedAudio?.start ?? 0)
        let duration = video ? (editor.selectedClip?.duration ?? 0) : (editor.selectedAudio?.duration ?? 0)
        if timeline && position >= start && position < start + duration { editor.seek(position) }
    }

    var body: some View {
        Button("Clip Settings...", systemImage: "slider.horizontal.3") { select(); settings() }
        if video {
            Button("Edit Pan, Zoom & Rotation…", systemImage: "viewfinder") { select(); editor.openFramingEditor() }
        }
        if !isPicture { Button("Lyrics...", systemImage: "text.quote") { select(); editor.openLyrics(for: id) } }
        Button("Split at Playhead", systemImage: "scissors") { select(); editor.split() }
        if !isPicture {
            Menu("Volume", systemImage: "speaker.wave.2") {
                ForEach([0.0, 0.5, 1, 1.5, 2], id: \.self) { level in
                    Button(level == 0 ? "Mute" : "\(Int(level * 100))%") { select(); editor.setSelectedVolume(level) }
                }
            }
            Button("Add Volume Point at Playhead", systemImage: "plus.circle") {
                select()
                guard let envelope = editor.selectedEnvelope else { return }
                let start = video ? editor.project.start(of: id) : (editor.selectedAudio?.start ?? 0)
                let time: Double
                if video, let clip = editor.selectedClip {
                    time = clip.sourceTime(atClipTime: editor.playhead - start)
                } else {
                    time = envelope.sourceIn + (editor.playhead - start)
                }
                let boundedTime = min(envelope.sourceOut, max(envelope.sourceIn, time))
                editor.setVolumePoint(time: boundedTime, gain: envelope.envelopeGain(at: boundedTime))
            }
            Button("Reset Volume Points", systemImage: "arrow.counterclockwise") { select(); editor.clearVolumePoints() }
        }
        Menu("Fades", systemImage: "circle.lefthalf.filled") {
            Button(video ? "Fade In from Black (0.5 s)" : "Fade In (0.5 s)") { fade(incoming: true, value: 0.5) }
            Button(video ? "Fade Out to Black (0.5 s)" : "Fade Out (0.5 s)") { fade(incoming: false, value: 0.5) }
            Button("Remove Fades") { fade(incoming: true, value: 0); fade(incoming: false, value: 0) }
        }
        if video, editor.nextClip(after: id) != nil {
            Menu("Transition to Next Clip", systemImage: "rectangle.on.rectangle") {
                ForEach(TransitionStyle.allCases, id: \.self) { style in
                    Button(style.name) { editor.selectBoundary(after: id); editor.setTransition(style) }
                }
                Button("None (Cut)") { editor.selectBoundary(after: id); editor.setTransition(nil) }
                Button("Transition Settings...") { editor.selectBoundary(after: id); settings() }
            }
        }
        Divider()
        Button("Duplicate", systemImage: "plus.square.on.square") { select(); editor.duplicate() }
        Button("Delete Clip", systemImage: "trash", role: .destructive) { select(); editor.deleteSelection() }
    }

    private func fade(incoming: Bool, value: Double) {
        select()
        if video {
            editor.updateClip(incoming ? \.fadeIn : \.fadeOut, min(value, (editor.selectedClip?.duration ?? 0) / 2), label: "Clip fade")
        } else {
            editor.updateAudio(incoming ? \.fadeIn : \.fadeOut, min(value, (editor.selectedAudio?.duration ?? 0) / 2), label: "Music fade")
        }
    }
}