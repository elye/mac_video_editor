import AppKit
import AVFoundation
import SwiftUI
import CutRoomCore

struct FramingEditorView: View {
    @ObservedObject var editor: EditorStore
    let clipID: UUID
    @State private var image: NSImage?
    @State private var imageError: String?
    @State private var cursor = 0.0
    @State private var draft: FramingTransform?
    @State private var showLink = false
    @State private var showMotion = false

    private var clip: Clip? { editor.visualClip(clipID) }
    private var points: [FramingKeyframe] {
        guard let clip else { return [] }
        return (clip.framingKeyframes ?? []).filter { $0.time >= clip.sourceIn - 0.000001 && $0.time <= clip.sourceOut + 0.000001 }.sorted { $0.time < $1.time }
    }
    private var selected: FramingKeyframe? { points.first { $0.id == editor.selectedFramingID } }
    private var sourceTime: Double { selected?.time ?? ((clip?.sourceIn ?? 0) + cursor * (clip?.speed ?? 1)) }
    private var pose: FramingTransform { draft ?? selected?.transform ?? clip?.framingTransform(at: sourceTime) ?? FramingTransform() }
    private var imageKey: String { "\(clip?.mediaID.uuidString ?? "")-\(sourceTime)" }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("Pan, Zoom & Rotation").font(.title2)
                Spacer()
                Button("Undo", action: editor.undo).disabled(!editor.canUndo)
                Button("Redo", action: editor.redo).disabled(!editor.canRedo)
                Button("Done") { editor.showFramingEditor = false }.keyboardShortcut(.cancelAction)
            }
            if let clip {
                HStack(alignment: .top, spacing: 18) {
                    VStack(spacing: 10) {
                        cameraCanvas
                        Text("Drag the frame to pan. Drag a corner to zoom. Rotation turns the camera; areas outside the image show the background.")
                            .font(.caption).foregroundStyle(.secondary)
                        HStack {
                            Text(timecode(cursor)).monospacedDigit().frame(width: 72)
                            FramingTimeRail(editor: editor, clip: clip, cursor: cursor, select: { point in
                                editor.selectedFramingID = point.id
                                cursor = (point.time - clip.sourceIn) / clip.speed
                                editor.seekFraming(clipID, sourceTime: point.time)
                            }, seek: { seconds in
                                cursor = seconds
                                editor.selectedFramingID = nil
                                editor.seekFraming(clipID, sourceTime: clip.sourceIn + seconds * clip.speed)
                            })
                            Text(timecode(clip.duration)).monospacedDigit()
                        }.font(.caption)
                        HStack {
                            Button("Start") { selectBoundary(at: clip.sourceIn) }
                            Button("End") { selectBoundary(at: clip.sourceOut) }
                            Spacer()
                            Button { addFrame() } label: { Label("Add Frame Here", systemImage: "plus.diamond") }
                        }
                        frameList
                    }.frame(maxWidth: .infinity)
                    ScrollView { controls(clip) }.frame(width: 225)
                }
            } else {
                Text("The selected clip is no longer in the project.").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(20).frame(width: 880, height: 620).preferredColorScheme(.dark).tint(studioAccent)
        .disabled(editor.locked)
        .onAppear {
            guard let clip else { return }
            cursor = min(clip.duration, max(0, (editor.playhead - editor.visualStart(clipID))))
            if let selected { cursor = (selected.time - clip.sourceIn) / clip.speed }
        }
        .onChange(of: selected?.id) { _, _ in draft = nil }
        .onChange(of: selected?.time) { _, time in
            guard let time, let clip else { return }
            cursor = (time - clip.sourceIn) / clip.speed
            editor.seekFraming(clipID, sourceTime: time)
        }
        .task(id: imageKey) { await loadImage() }
        .sheet(isPresented: $showLink) {
            if let selected { FramingLinkView(editor: editor, clipID: clipID, keyframeID: selected.id) }
        }
        .sheet(isPresented: $showMotion) {
            if let selected { FramingMotionView(editor: editor, clipID: clipID, initialID: selected.id) }
        }
    }

    private var cameraCanvas: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black.opacity(0.7)
                if let image, image.size.width > 0, image.size.height > 0 {
                    let aspect = editor.framingAspect(clipID)
                    let fill = editor.framingFill(clipID)
                    let source = image.size
                    let unitScale = fill ? max(aspect / source.width, 1 / source.height) : min(aspect / source.width, 1 / source.height)
                    let cameraSize = CGSize(width: aspect / unitScale, height: 1 / unitScale)
                    let scale = min((geometry.size.width - 64) / max(source.width, cameraSize.width),
                                    (geometry.size.height - 64) / max(source.height, cameraSize.height))
                    let size = CGSize(width: source.width * scale, height: source.height * scale)
                    let origin = CGPoint(x: (geometry.size.width - size.width) / 2, y: (geometry.size.height - size.height) / 2)
                    Image(nsImage: image).resizable().frame(width: size.width, height: size.height)
                        .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
                    CameraRectangle(transform: pose, sourceSize: size,
                                    cameraSize: CGSize(width: cameraSize.width * scale, height: cameraSize.height * scale),
                                    origin: origin, enabled: selected != nil,
                                    onDraft: { draft = $0 }, onCommit: { value in apply(value); draft = nil })
                } else if let imageError {
                    Text(imageError).font(.caption).foregroundStyle(.orange).padding()
                } else { ProgressView() }
            }
            .clipped().clipShape(RoundedRectangle(cornerRadius: 8))
        }.frame(minHeight: 300, maxHeight: .infinity)
    }

    private var frameList: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(points) { point in
                    Button {
                        editor.selectedFramingID = point.id
                        if let clip { cursor = (point.time - clip.sourceIn) / clip.speed }
                        editor.seekFraming(clipID, sourceTime: point.time)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: editor.project.framingLinkPeerCount(clipID: clipID, keyframeID: point.id) > 0 ? "link" : "diamond.fill")
                            Text(timecode((point.time - (clip?.sourceIn ?? 0)) / (clip?.speed ?? 1)))
                        }.padding(8).background(selected?.id == point.id ? studioAccent.opacity(0.25) : Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 5))
                    }.buttonStyle(.plain).accessibilityLabel("Select framing keyframe at \(timecode((point.time - (clip?.sourceIn ?? 0)) / (clip?.speed ?? 1)))")
                }
            }
        }.frame(height: 44)
    }

    @ViewBuilder
    private func controls(_ clip: Clip) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(editor.media(clip.mediaID)?.name ?? "Clip").font(.headline).lineLimit(2)
            if let point = selected {
                Text(point.time == clip.sourceIn ? "Start frame" : (point.time == clip.sourceOut ? "End frame" : "Intermediate frame"))
                    .font(.subheadline).foregroundStyle(studioAccent)
                FramingNumberControl(title: "Time (s)", value: (point.time - clip.sourceIn) / clip.speed, range: 0...clip.duration, slider: false) { seconds in
                    editor.setFramingKeyframe(clipID, id: point.id, time: clip.sourceIn + seconds * clip.speed, transform: point.transform)
                }.disabled(abs(point.time - clip.sourceIn) < 0.000001 || abs(point.time - clip.sourceOut) < 0.000001)
                FramingNumberControl(title: "Horizontal (%)", value: pose.centerX * 100, range: 0...100) { value in
                    var changed = pose; changed.centerX = value / 100; apply(changed)
                }
                FramingNumberControl(title: "Vertical (%)", value: pose.centerY * 100, range: 0...100) { value in
                    var changed = pose; changed.centerY = value / 100; apply(changed)
                }
                FramingNumberControl(title: "Zoom (×)", value: pose.zoom, range: 1...8) { value in
                    var changed = pose; changed.zoom = value; apply(changed)
                }
                FramingNumberControl(title: "Rotation (°)", value: pose.rotation, range: -180...180) { value in
                    var changed = pose; changed.rotation = value; apply(changed)
                }
                Picker("Into frame", selection: Binding(get: { point.incomingEasing }, set: {
                    editor.setFramingEasing(clipID, point: point, incoming: $0, outgoing: point.outgoingEasing)
                })) { ForEach(FramingEasing.allCases, id: \.self) { Text($0.title).tag($0) } }
                    .disabled(point.id == points.first?.id)
                Picker("Out of frame", selection: Binding(get: { point.outgoingEasing }, set: {
                    editor.setFramingEasing(clipID, point: point, incoming: point.incomingEasing, outgoing: $0)
                })) { ForEach(FramingEasing.allCases, id: \.self) { Text($0.title).tag($0) } }
                    .disabled(point.id == points.last?.id)
                Button("Advanced Motion Curve…") { showMotion = true }
                Button("Link to Previous / Next…") { showLink = true }
                    .disabled(editor.adjacentFramingClips(clipID).isEmpty)
                if editor.project.framingLinkPeerCount(clipID: clipID, keyframeID: point.id) > 0 {
                    Label("Linked camera pose", systemImage: "link").font(.caption).foregroundStyle(studioAccent)
                    Button("Unlink This Frame") { editor.unlinkFramingKeyframe(clipID, id: point.id) }
                    Text("Pose changes update all linked frames. Timing and motion curves stay independent.").font(.caption).foregroundStyle(.secondary)
                }
                Button("Remove Frame", role: .destructive) {
                    editor.removeFramingKeyframe(clipID, id: point.id)
                    editor.selectedFramingID = nil
                }.disabled(abs(point.time - clip.sourceIn) < 0.000001 || abs(point.time - clip.sourceOut) < 0.000001)
            } else {
                Text("Select a frame below, or add one at the current time to adjust the camera.").foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button("Reset Framing") {
                editor.resetFraming(clipID)
                editor.showFramingEditor = false
            }
            Text("Changes apply immediately. Close this panel to play the movie. Undo restores edits, including linked frames.").font(.caption).foregroundStyle(.secondary)
        }.id(selected?.id)
    }

    private func apply(_ transform: FramingTransform) {
        guard let point = selected else { return }
        editor.setFramingKeyframe(clipID, id: point.id, time: point.time, transform: transform)
    }

    private func addFrame() {
        guard let clip else { return }
        let time = clip.sourceIn + cursor * clip.speed
        editor.selectedFramingID = editor.setFramingKeyframe(clipID, time: time, transform: clip.framingTransform(at: time))
    }

    private func selectBoundary(at time: Double) {
        guard let clip else { return }
        editor.selectedFramingID = editor.setFramingKeyframe(clipID, time: time, transform: clip.framingTransform(at: time))
        cursor = (time - clip.sourceIn) / clip.speed
        editor.seekFraming(clipID, sourceTime: time)
    }

    private func loadImage() async {
        guard let clip, let media = editor.media(clip.mediaID) else { return }
        imageError = nil
        do {
            let cgImage: CGImage
            if media.kind == .image {
                cgImage = try await Task.detached { try StillImage.load(from: URL(fileURLWithPath: media.path), maximumDimension: 1600) }.value
            } else {
                let generator = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: media.path)))
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 1600, height: 1600)
                let time = min(max(0, media.duration - 1.0 / 600), max(0, sourceTime))
                cgImage = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
            }
            try Task.checkCancellation()
            image = NSImage(cgImage: cgImage, size: CGSize(width: cgImage.width, height: cgImage.height))
        } catch is CancellationError {} catch { image = nil; imageError = error.localizedDescription }
    }
}

private struct CameraRectangle: View {
    let transform: FramingTransform
    let sourceSize: CGSize
    let cameraSize: CGSize
    let origin: CGPoint
    let enabled: Bool
    let onDraft: (FramingTransform) -> Void
    let onCommit: (FramingTransform) -> Void
    @State private var initial: FramingTransform?
    @State private var latest: FramingTransform?

    var body: some View {
        let center = CGPoint(x: origin.x + sourceSize.width * transform.centerX, y: origin.y + sourceSize.height * transform.centerY)
        let width = cameraSize.width / transform.zoom
        let height = cameraSize.height / transform.zoom
        ZStack {
            Rectangle().fill(Color.yellow.opacity(0.08)).overlay(Rectangle().stroke(Color.yellow, lineWidth: 2))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("camera-editor"))
                    .onChanged { value in
                        if initial == nil { initial = transform }
                        guard var changed = initial else { return }
                        changed.centerX = min(1, max(0, changed.centerX + value.translation.width / sourceSize.width))
                        changed.centerY = min(1, max(0, changed.centerY + value.translation.height / sourceSize.height))
                        latest = changed; onDraft(changed)
                    }.onEnded { _ in finish() })
                .accessibilityLabel("Camera frame; drag to pan")
            ForEach(0..<4, id: \.self) { index in
                Circle().fill(Color.yellow).frame(width: 14, height: 14)
                    .position(x: index % 2 == 0 ? 0 : width, y: index < 2 ? 0 : height)
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("camera-editor"))
                        .onChanged { value in
                            if initial == nil { initial = transform }
                            guard var changed = initial else { return }
                            let fixed = CGPoint(x: origin.x + sourceSize.width * changed.centerX, y: origin.y + sourceSize.height * changed.centerY)
                            let start = hypot(value.startLocation.x - fixed.x, value.startLocation.y - fixed.y)
                            let end = max(1, hypot(value.location.x - fixed.x, value.location.y - fixed.y))
                            changed.zoom = min(8, max(1, changed.zoom * start / end))
                            latest = changed; onDraft(changed)
                        }.onEnded { _ in finish() })
                    .accessibilityLabel("Resize framing corner \(index + 1)")
            }
        }
        .frame(width: width, height: height).rotationEffect(.degrees(transform.rotation)).position(center)
        .allowsHitTesting(enabled)
        .background {
            if ProcessInfo.processInfo.arguments.contains("--smoke-test") { CameraFrameProbe() }
        }
        .coordinateSpace(name: "camera-editor")
    }

    private func finish() {
        if let latest { onCommit(latest) }
        initial = nil; latest = nil
    }
}

private struct FramingNumberControl: View {
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    var slider = true
    let commit: (Double) -> Void
    @State private var text = ""
    @State private var sliding: Double?

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text(title).font(.caption)
                Spacer()
                TextField(title, text: $text).multilineTextAlignment(.trailing).frame(width: 70)
                    .textFieldStyle(.roundedBorder).accessibilityLabel(title).onSubmit {
                        guard let number = Double(text), number.isFinite, range.contains(number) else { text = String(value); return }
                        commit(number)
                    }
            }
            if slider {
                Slider(value: Binding(get: { sliding ?? min(range.upperBound, max(range.lowerBound, value)) }, set: { sliding = $0; text = String(format: "%.3f", $0) }), in: range, onEditingChanged: { active in
                    if !active, let sliding { commit(sliding); self.sliding = nil }
                }).controlSize(.small).accessibilityLabel(title)
            }
        }
        .onAppear { text = String(format: "%.3f", value) }
        .onChange(of: value) { _, newValue in if sliding == nil { text = String(format: "%.3f", newValue) } }
        .help("Enter a value and press Return, or use the slider.")
    }
}

private struct CameraFrameProbe: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) { NativeSmoke.cameraFrameView = view }
}

struct FramingTimelineView: View {
    @ObservedObject var editor: EditorStore
    let clip: Clip

    var body: some View {
        FramingTimeRail(editor: editor, clip: clip) { point in
            if editor.project.overlays.contains(where: { $0.id == clip.id }) { editor.selectOverlay(clip.id) }
            else { editor.selectClip(clip.id) }
            editor.openFramingEditor(keyframeID: point.id)
        }
        .overlay(alignment: .leading) {
            if (clip.framingKeyframes ?? []).isEmpty {
                Text("Picture · \(timecode(clip.duration))").font(.system(size: 10)).foregroundStyle(.secondary).allowsHitTesting(false)
            }
        }
    }
}
