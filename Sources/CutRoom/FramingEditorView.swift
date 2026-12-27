import AppKit
import AVFoundation
import CoreImage
import SwiftUI
import CutRoomCore

struct FramingEditorView: View {
    @ObservedObject var editor: EditorStore
    let clipID: UUID
    @State private var image: CGImage?
    @State private var imageError: String?
    @State private var cursor = 0.0
    @State private var draft: FramingTransform?
    @State private var playing = false
    @State private var animatedGIF: AnimatedGIF?
    private static let imageContext = CIContext()

    private var clip: Clip? { editor.visualClip(clipID) }
    private var points: [FramingKeyframe] {
        guard let clip else { return [] }
        return clip.visibleFramingKeyframes
    }
    private var selected: FramingKeyframe? { points.first { $0.id == editor.selectedFramingID } }
    private var sourceTime: Double { selected?.time ?? clip?.sourceTime(atClipTime: cursor) ?? 0 }
    private var pose: FramingTransform { draft ?? selected?.transform ?? clip?.framingTransform(at: sourceTime) ?? FramingTransform() }
    private var textClip: TextClip? { editor.project.textClips.first { $0.id == clipID } }
    private var previewAspect: Double {
        if textClip != nil, let image { return Double(image.width) / Double(image.height) }
        return editor.framingAspect(clipID)
    }
    private var imageKey: String {
        if let text = textClip {
            return "\(text.id):\(text.text):\(text.fontName):\(text.size):\(text.color):\(editor.project.format)"
        }
        if let clip, editor.media(clip.mediaID)?.kind == .image { return clip.mediaID.uuidString }
        return "\(clip?.mediaID.uuidString ?? "")-\(playing ? "playing" : String(sourceTime))"
    }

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
                        HStack(alignment: .top, spacing: 12) {
                            cameraCanvas
                            if let image {
                                VStack(spacing: 8) {
                                    Text("Live framing preview").font(.caption).foregroundStyle(.secondary)
                                    FramingPreview(image: image, pose: pose, aspect: previewAspect, fill: editor.framingFill(clipID),
                                                   background: textClip == nil ? .black : CIColor(red: 0.3, green: 0.3, blue: 0.3))
                                    Text("Scrub or drag a control to see the result before releasing.").font(.caption2).foregroundStyle(.secondary)
                                }.frame(width: 160)
                            }
                        }
                        Text("Drag the frame to pan, a corner to zoom, or the round handle above it to rotate. Areas outside the image show the background.")
                            .font(.caption).foregroundStyle(.secondary)
                        HStack {
                            Button(action: togglePlayback) {
                                Image(systemName: playing ? "pause.fill" : "play.fill")
                            }
                            .accessibilityLabel(playing ? "Pause framing preview" : "Play framing preview")
                            .help(playing ? "Pause framing preview" : "Play framing preview")
                            .background {
                                if ProcessInfo.processInfo.arguments.contains("--smoke-test") {
                                    FramingControlProbe {
                                        NativeSmoke.framingPlayButton = $0
                                        NativeSmoke.framingPlaybackTime = cursor
                                        NativeSmoke.framingPlaybackPlaying = playing
                                        NativeSmoke.framingSourceImage = image
                                    }.allowsHitTesting(false)
                                }
                            }
                            Text(timecode(cursor)).monospacedDigit().frame(width: 72)
                            FramingTimeRail(editor: editor, clip: clip, cursor: cursor, select: { point in
                                stopPlayback()
                                editor.selectedFramingID = point.id
                                cursor = clip.clipTime(atSourceTime: point.time)
                                editor.seekFraming(clipID, sourceTime: point.time)
                            }, seek: { seconds in
                                stopPlayback()
                                cursor = seconds
                                editor.selectedFramingID = nil
                                editor.seekFraming(clipID, sourceTime: clip.sourceTime(atClipTime: seconds))
                            }, beginDragging: stopPlayback)
                            Text(timecode(clip.duration)).monospacedDigit()
                        }.font(.caption)
                        HStack {
                            Button("Start") { selectBoundary(at: clip.isReversed ? clip.sourceOut : clip.sourceIn) }
                            Button("End") { selectBoundary(at: clip.isReversed ? clip.sourceIn : clip.sourceOut) }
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
            if let selected { cursor = clip.clipTime(atSourceTime: selected.time) }
        }
        .onChange(of: selected?.id) { _, _ in draft = nil }
        .onChange(of: selected?.transform) { _, _ in draft = nil }
        .onChange(of: selected?.time) { _, time in
            guard let time, let clip else { return }
            cursor = clip.clipTime(atSourceTime: time)
            editor.seekFraming(clipID, sourceTime: time)
        }
        .onChange(of: sourceTime) { _, time in
            if let animatedGIF { showGIFFrame(animatedGIF, at: time) }
        }
        .onDisappear { stopPlayback() }
        .task(id: playing) {
            guard playing else { return }
            let startTime = ProcessInfo.processInfo.systemUptime
            let startCursor = cursor
            while !Task.isCancelled, playing, let clip {
                cursor = min(clip.duration, startCursor + ProcessInfo.processInfo.systemUptime - startTime)
                if cursor >= clip.duration {
                    stopPlayback()
                    break
                }
                do { try await Task.sleep(for: .milliseconds(33)) }
                catch is CancellationError { break }
                catch { imageError = error.localizedDescription; stopPlayback(); break }
            }
        }
        .task(id: imageKey) { await loadImage() }
    }

    private var cameraCanvas: some View {
        GeometryReader { geometry in
            ZStack {
                (textClip == nil ? Color.black.opacity(0.7) : Color(white: 0.3))
                if let image {
                    let aspect = previewAspect
                    let fill = editor.framingFill(clipID)
                    let source = CGSize(width: image.width, height: image.height)
                    let unitScale = fill ? max(aspect / source.width, 1 / source.height) : min(aspect / source.width, 1 / source.height)
                    let cameraSize = CGSize(width: aspect / unitScale, height: 1 / unitScale)
                    let scale = min((geometry.size.width - 64) / max(source.width, cameraSize.width),
                                    (geometry.size.height - 64) / max(source.height, cameraSize.height))
                    let size = CGSize(width: source.width * scale, height: source.height * scale)
                    let origin = CGPoint(x: (geometry.size.width - size.width) / 2, y: (geometry.size.height - size.height) / 2)
                    Image(decorative: image, scale: 1).resizable().frame(width: size.width, height: size.height)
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
                        stopPlayback()
                        editor.selectedFramingID = point.id
                        if let clip { cursor = clip.clipTime(atSourceTime: point.time) }
                        editor.seekFraming(clipID, sourceTime: point.time)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: editor.project.framingLinkPeerCount(clipID: clipID, keyframeID: point.id) > 0 ? "link" : "diamond.fill")
                            Text(timecode(clip?.clipTime(atSourceTime: point.time) ?? 0))
                            if let clip, let label = editor.framingLinkLabel(clip, point: point) {
                                Text(label).font(.caption2)
                            }
                        }.padding(8).background(selected?.id == point.id ? studioAccent.opacity(0.25) : Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 5))
                    }                    .buttonStyle(.plain).accessibilityLabel("Select framing keyframe at \(timecode(clip?.clipTime(atSourceTime: point.time) ?? 0))")
                        .accessibilityValue(clip.flatMap { editor.framingLinkLabel($0, point: point) } ?? "Not linked")
                }
            }
        }.frame(height: 44)
    }

    @ViewBuilder
    private func controls(_ clip: Clip) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(textClip.map { $0.text.isEmpty ? "Untitled text" : $0.text } ?? editor.media(clip.mediaID)?.name ?? "Clip")
                .font(.headline).lineLimit(2)
            if let point = selected {
                Text(abs(point.time - (clip.isReversed ? clip.sourceOut : clip.sourceIn)) < 0.000001 ? "Start frame" : (abs(point.time - (clip.isReversed ? clip.sourceIn : clip.sourceOut)) < 0.000001 ? "End frame" : "Intermediate frame"))
                    .font(.subheadline).foregroundStyle(studioAccent)
                FramingNumberControl(title: "Time (s)", value: clip.clipTime(atSourceTime: point.time), range: 0...clip.duration, slider: false) { seconds in
                    editor.setFramingKeyframe(clipID, id: point.id, time: clip.sourceTime(atClipTime: seconds), transform: point.transform)
                }.disabled(abs(point.time - clip.sourceIn) < 0.000001 || abs(point.time - clip.sourceOut) < 0.000001)
                transformControl("Horizontal (%)", keyPath: \.centerX, range: 0...100, scale: 100)
                transformControl("Vertical (%)", keyPath: \.centerY, range: 0...100, scale: 100)
                transformControl("Zoom (×)", keyPath: \.zoom, range: 1...8)
                transformControl("Rotation (°)", keyPath: \.rotation, range: -180...180)
                Picker("Into frame", selection: Binding(get: { point.incomingEasing }, set: {
                    editor.setFramingEasing(clipID, point: point, incoming: $0, outgoing: point.outgoingEasing)
                })) { ForEach(FramingEasing.allCases, id: \.self) { Text($0.title).tag($0) } }
                    .disabled(point.id == points.first?.id)
                Picker("Out of frame", selection: Binding(get: { point.outgoingEasing }, set: {
                    editor.setFramingEasing(clipID, point: point, incoming: point.incomingEasing, outgoing: $0)
                })) { ForEach(FramingEasing.allCases, id: \.self) { Text($0.title).tag($0) } }
                    .disabled(point.id == points.last?.id)
                Button("Remove Frame", role: .destructive) {
                    editor.removeFramingKeyframe(clipID, id: point.id)
                    editor.selectedFramingID = nil
                }.disabled(abs(point.time - clip.sourceIn) < 0.000001 || abs(point.time - clip.sourceOut) < 0.000001)
            } else {
                Text("Select a frame below, or add one at the current time to adjust the camera.").foregroundStyle(.secondary)
            }
            Divider()
            FramingLinkView(editor: editor, clipID: clipID)
            Button("Reset Framing") {
                editor.resetFraming(clipID)
                editor.showFramingEditor = false
            }
            Text("Play previews content framing only. Close this panel to play the full movie. Undo restores edits, including linked frames.").font(.caption).foregroundStyle(.secondary)
        }.id(selected?.id)
    }

    private func transformControl(_ title: String, keyPath: WritableKeyPath<FramingTransform, Double>, range: ClosedRange<Double>, scale: Double = 1) -> some View {
        FramingNumberControl(title: title, value: pose[keyPath: keyPath] * scale, range: range, preview: { value in
            var changed = pose
            changed[keyPath: keyPath] = value / scale
            draft = changed
        }) { value in
            var changed = pose
            changed[keyPath: keyPath] = value / scale
            apply(changed)
            draft = nil
        }
    }

    private func apply(_ transform: FramingTransform) {
        guard let point = selected else { return }
        editor.setFramingKeyframe(clipID, id: point.id, time: point.time, transform: transform)
    }

    private func addFrame() {
        stopPlayback()
        guard let clip else { return }
        let time = clip.sourceTime(atClipTime: cursor)
        editor.selectedFramingID = editor.setFramingKeyframe(clipID, time: time, transform: clip.framingTransform(at: time))
    }

    private func selectBoundary(at time: Double) {
        stopPlayback()
        guard let clip else { return }
        editor.selectedFramingID = editor.setFramingKeyframe(clipID, time: time, transform: clip.framingTransform(at: time))
        cursor = clip.clipTime(atSourceTime: time)
        editor.seekFraming(clipID, sourceTime: time)
    }

    private func togglePlayback() {
        guard let clip else { return }
        if playing {
            stopPlayback()
        } else {
            if cursor >= clip.duration { cursor = 0 }
            draft = nil
            editor.selectedFramingID = nil
            playing = true
        }
    }

    private func stopPlayback() {
        guard playing else { return }
        playing = false
        if let clip { editor.seekFraming(clipID, sourceTime: clip.sourceTime(atClipTime: cursor)) }
    }

    private func showGIFFrame(_ gif: AnimatedGIF, at time: Double) {
        let frame = gif.frame(at: time)
        if let rendered = Self.imageContext.createCGImage(frame, from: frame.extent) {
            image = rendered
            imageError = nil
        } else {
            image = nil
            imageError = "Cannot render the GIF frame."
        }
    }

    private func loadImage() async {
        guard let clip else { return }
        imageError = nil
        animatedGIF = nil
        do {
            let cgImage: CGImage
            if let text = textClip {
                let canvas = CGSize(width: editor.project.format.width, height: editor.project.format.height)
                let content = try TextLayerRenderer().contentImage(for: text, canvas: canvas)
                guard let rendered = Self.imageContext.createCGImage(content, from: content.extent) else {
                    throw ProjectError.invalid("Cannot render text for content framing.")
                }
                cgImage = rendered
            } else if let media = editor.media(clip.mediaID), media.kind == .image {
                if editor.project.overlays.contains(where: { $0.id == clipID && $0.gifAnimation != nil }),
                   StillImage.isGIF(URL(fileURLWithPath: media.path)) {
                    let gif = try await Task.detached { try AnimatedGIF(url: URL(fileURLWithPath: media.path)) }.value
                    try Task.checkCancellation()
                    animatedGIF = gif
                    showGIFFrame(gif, at: sourceTime)
                    return
                }
                cgImage = try await Task.detached { try StillImage.load(from: URL(fileURLWithPath: media.path), maximumDimension: 1600) }.value
            } else if let media = editor.media(clip.mediaID) {
                let generator = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: media.path)))
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 1600, height: 1600)
                generator.requestedTimeToleranceBefore = .zero
                generator.requestedTimeToleranceAfter = .zero
                repeat {
                    let time = min(max(0, media.duration - 1.0 / 600), max(0, sourceTime))
                    let frame = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
                    try Task.checkCancellation()
                    image = frame
                    if !playing { return }
                    try await Task.sleep(for: .milliseconds(33))
                } while !Task.isCancelled
                return
            } else {
                throw ProjectError.invalid("The framing source is no longer available.")
            }
            try Task.checkCancellation()
            image = cgImage
        } catch is CancellationError {} catch {
            guard !Task.isCancelled else { return }
            image = nil; imageError = error.localizedDescription
        }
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
            Rectangle().fill(Color.yellow).frame(width: 2, height: 18)
                .position(x: width / 2, y: -9).allowsHitTesting(false)
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 10, weight: .bold)).foregroundStyle(.black)
                .frame(width: 20, height: 20).background(.yellow, in: Circle())
                .frame(width: 28, height: 28).contentShape(Circle())
                .position(x: width / 2, y: -18)
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("camera-editor"))
                    .onChanged { value in
                        if initial == nil { initial = transform }
                        guard var changed = initial else { return }
                        let fixed = CGPoint(x: origin.x + sourceSize.width * changed.centerX, y: origin.y + sourceSize.height * changed.centerY)
                        let start = atan2(value.startLocation.y - fixed.y, value.startLocation.x - fixed.x)
                        let end = atan2(value.location.y - fixed.y, value.location.x - fixed.x)
                        let angle = changed.rotation * .pi / 180 + end - start
                        changed.rotation = atan2(sin(angle), cos(angle)) * 180 / .pi
                        latest = changed; onDraft(changed)
                    }.onEnded { _ in finish() })
                .help("Drag around the center to rotate the camera frame.")
                .accessibilityLabel("Rotate camera frame")
                .accessibilityValue("\(Int(transform.rotation)) degrees")
                .accessibilityAdjustableAction { direction in
                    var changed = transform
                    changed.rotation = min(180, max(-180, changed.rotation + (direction == .increment ? 1 : -1)))
                    onCommit(changed)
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

struct FramingNumberControl: View {
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    var slider = true
    var preview: ((Double) -> Void)?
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
                GeometryReader { geometry in
                    let width = max(1, geometry.size.width - 16)
                    let current = min(range.upperBound, max(range.lowerBound, sliding ?? value))
                    let fraction = (current - range.lowerBound) / (range.upperBound - range.lowerBound)
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.6)).frame(height: 4)
                        Capsule().fill(studioAccent).frame(width: 8 + width * fraction, height: 4)
                        Circle().fill(.white).frame(width: 16, height: 16).offset(x: width * fraction)
                    }
                    .frame(height: 16).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { event in
                            let fraction = min(1, max(0, (event.location.x - 8) / width))
                            let changed = range.lowerBound + fraction * (range.upperBound - range.lowerBound)
                            sliding = changed
                            text = String(format: "%.3f", changed)
                            preview?(changed)
                        }
                        .onEnded { _ in
                            if let sliding { commit(sliding); self.sliding = nil }
                        })
                }
                .frame(height: 16)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(title)
                .accessibilityValue(String(format: "%.3f", sliding ?? value))
                .accessibilityAdjustableAction { adjust($0 == .increment ? 1 : -1) }
                .focusable()
                .onKeyPress(.rightArrow) { adjust(1); return .handled }
                .onKeyPress(.leftArrow) { adjust(-1); return .handled }
                    .background {
                        if ProcessInfo.processInfo.arguments.contains("--smoke-test") {
                            FramingControlProbe { NativeSmoke.framingSliderViews[title] = $0 }
                        }
                    }
            }
        }
        .onAppear { text = String(format: "%.3f", value) }
        .onChange(of: value) { _, newValue in if sliding == nil { text = String(format: "%.3f", newValue) } }
        .help("Enter a value and press Return, or use the slider.")
    }

    private func adjust(_ direction: Double) {
        commit(min(range.upperBound, max(range.lowerBound, value + direction * (range.upperBound - range.lowerBound) / 100)))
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
        FramingTimeRail(editor: editor, clip: clip, select: { point in
            if editor.project.overlays.contains(where: { $0.id == clip.id }) { editor.selectOverlay(clip.id) }
            else { editor.selectClip(clip.id) }
            editor.openFramingEditor(keyframeID: point.id)
        }, selectBoundary: { time in
            if editor.project.overlays.contains(where: { $0.id == clip.id }) { editor.selectOverlay(clip.id) }
            else { editor.selectClip(clip.id) }
            editor.openFramingEditor()
            if let point = editor.visualClip(clip.id)?.framingKeyframes?.first(where: { abs($0.time - time) < 0.000001 }) {
                editor.selectedFramingID = point.id
                editor.seekFraming(clip.id, sourceTime: point.time)
            }
        })
    }
}
