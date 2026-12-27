import AppKit
import SwiftUI
import CutRoomCore

private struct TextFontChoice {
    let family: String
    let postScriptName: String

    static let all: [TextFontChoice] = {
        let choices = [
            TextFontChoice(family: "Helvetica Neue", postScriptName: TextClip.defaultFontName),
            TextFontChoice(family: "Avenir Next", postScriptName: "AvenirNext-Bold"),
            TextFontChoice(family: "Arial", postScriptName: "Arial-BoldMT"),
            TextFontChoice(family: "Baskerville", postScriptName: "Baskerville-Bold"),
            TextFontChoice(family: "Courier New", postScriptName: "CourierNewPS-BoldMT"),
            TextFontChoice(family: "Futura", postScriptName: "Futura-Bold"),
            TextFontChoice(family: "Georgia", postScriptName: "Georgia-Bold"),
            TextFontChoice(family: "Kaiti SC (简体中文)", postScriptName: "STKaitiSC-Bold"),
            TextFontChoice(family: "Kaiti TC (繁體中文)", postScriptName: "STKaitiTC-Bold"),
            TextFontChoice(family: "Menlo", postScriptName: "Menlo-Bold"),
            TextFontChoice(family: "Palatino", postScriptName: "Palatino-Bold"),
            TextFontChoice(family: "Times New Roman", postScriptName: "TimesNewRomanPS-BoldMT")
        ].filter { NSFont(name: $0.postScriptName, size: 12) != nil }
        return choices.isEmpty ? [TextFontChoice(family: "Helvetica Neue", postScriptName: TextClip.defaultFontName)] : choices
    }()

    static func options(current: String) -> [TextFontChoice] {
        guard !all.contains(where: { $0.postScriptName == current }) else { return all }
        return [TextFontChoice(family: current, postScriptName: current)] + all
    }
}

struct InspectorView: View {
    @ObservedObject var editor: EditorStore

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("INSPECTOR").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                if editor.selectedClip != nil || editor.selectedAudio != nil || editor.selectedOverlay != nil || editor.selectedBoundaryFrom != nil || editor.selectedText != nil {
                    ToolButton(title: "Project settings", symbol: "slider.horizontal.3") {
                        editor.selectedClipID = nil
                        editor.selectedAudioID = nil
                        editor.selectedBoundaryFrom = nil
                        editor.selectedOverlayID = nil
                        editor.selectedTextID = nil
                    }
                }
            }.padding(.horizontal, 16).frame(height: 42)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let id = editor.selectedAudioID ?? editor.selectedClipID ?? editor.selectedOverlayID,
                       editor.framingClip.flatMap({ editor.media($0.mediaID)?.kind }) != .image {
                        Button { editor.openLyrics(for: id) } label: { Label("Lyrics...", systemImage: "text.quote") }
                    }
                    if let from = editor.selectedBoundaryFrom { transitionSettings(after: from) }
                    else if let clip = editor.selectedClip { videoSettings(clip) }
                    else if let audio = editor.selectedAudio { audioSettings(audio) }
                    else if let overlay = editor.selectedOverlay { overlaySettings(overlay) }
                    else if let text = editor.selectedText { textSettings(text) }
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
                LabeledContent("Video overlays", value: "\(editor.project.overlays.count) / 8")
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
        if editor.media(clip.mediaID)?.kind != .image {
            section("Source audio") {
                numeric("Volume", value: clipBinding(\.volume, "Volume"), range: 0...2, suffix: "x")
                Toggle("Mute", isOn: Binding(get: { clip.volume == 0 }, set: { editor.updateClip(\.volume, $0 ? 0 : 1, label: "Mute") }))
                DisclosureGroup("Volume points") { VolumeEnvelopeView(editor: editor, clip: clip.audioEnvelope).id(clip.id) }
            }
        }
        section("Start & end transitions") {
            numeric("Fade in from black", value: clipBinding(\.fadeIn, "Fade in"), range: 0...max(0.01, min(3, clip.duration / 2)), suffix: "s")
            numeric("Fade out to black", value: clipBinding(\.fadeOut, "Fade out"), range: 0...max(0.01, min(3, clip.duration / 2)), suffix: "s")
        }
        section("Timing") {
            if editor.media(clip.mediaID)?.kind == .image {
                PictureDurationInput(editor: editor, clip: clip).id(clip.id)
            } else {
                Toggle("Reverse video and audio", isOn: clipBinding(\.isReversed, "Reverse clip"))
                numeric("In", value: clipBinding(\.sourceIn, "Trim start"), range: 0...max(0, clip.sourceOut - 0.05), suffix: "s")
                numeric("Out", value: clipBinding(\.sourceOut, "Trim end"), range: min(clip.sourceIn + 0.05, clip.sourceOut)...max(clip.sourceOut, editor.media(clip.mediaID)?.duration ?? 0), suffix: "s")
                ClipSpeedInput(speed: clipBinding(\.speed, "Speed")).id(clip.id)
                LabeledContent("Duration", value: timecode(clip.duration))
            }
        }
        framingSettings(clip)
        section("Color & framing") {
            Picker("Look", selection: clipBinding(\.look, "Look")) {
                ForEach(Look.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            numeric("Exposure", value: clipBinding(\.exposure, "Exposure"), range: -2...2, suffix: "EV")
            numeric("Saturation", value: clipBinding(\.saturation, "Saturation"), range: 0...2, suffix: "x")
            if (clip.framingKeyframes ?? []).isEmpty {
                numeric("Zoom", value: clipBinding(\.zoom, "Zoom"), range: 1...3, suffix: "x")
            }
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
    private func textSettings(_ clip: TextClip) -> some View {
        Text("Timeline text").font(.headline)
        TextField("Text", text: textBinding(clip, \.text, "Edit text"), axis: .vertical)
            .lineLimit(2...5).textFieldStyle(.roundedBorder)
        if clip.clipAnimation == nil && clip.hasLegacyTextEffects {
            section("Animation") {
                Text("This title uses legacy per-frame effects. Playback is unchanged until you replace them.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Replace with clip animation") {
                    editor.setTextClipAnimation(.noEffects, label: "Replace legacy text effects")
                }
            }
        } else {
            animationSettings(current: { editor.selectedText?.clipAnimation ?? .noEffects }, duration: clip.duration, prefix: "Text") {
                guard editor.selectedTextID == clip.id else { return }
                editor.setTextClipAnimation($0, label: $1)
            }
        }
        section("Appearance") {
            Picker("Font", selection: textBinding(clip, \.fontName, "Text font")) {
                ForEach(TextFontChoice.options(current: clip.fontName), id: \.postScriptName) { choice in
                    Text(choice.family).tag(choice.postScriptName)
                }
            }
            TextFrameControls(editor: editor, clip: clip).id(clip.id)
            Picker("Color", selection: textBinding(clip, \.color, "Text color")) {
                ForEach(TextColor.allCases, id: \.self) { color in Text(color.rawValue.capitalized).tag(color) }
            }
        }
        FramingLinkView(editor: editor, clipID: clip.id, text: true).id(clip.id)
        section("Movie timing") {
            LabeledContent("Start (s)") {
                TextField("Start seconds", value: textBinding(clip, \.start, "Text start"), format: .number)
                    .frame(width: 84)
            }
            LabeledContent("Duration (s)") {
                TextField("Duration seconds", value: Binding(get: { clip.duration }, set: { editor.resizeText(clip.id, duration: $0) }), format: .number)
                    .frame(width: 84)
            }
            if !editor.project.clips.isEmpty && clip.start + clip.duration > editor.project.duration {
                Label("Text outside the movie range is not played or exported.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
        }
    }

    private func textBinding<Value>(_ clip: TextClip, _ key: WritableKeyPath<TextClip, Value>, _ label: String) -> Binding<Value> {
        Binding(get: { clip[keyPath: key] }, set: { editor.updateText(clip.id, key, $0, label: label) })
    }

    @ViewBuilder
    private func audioSettings(_ clip: AudioClip) -> some View {
        Text(editor.media(clip.mediaID)?.name ?? "Audio clip").font(.headline).lineLimit(2)
        Button(action: editor.split) { Label("Split at Playhead", systemImage: "scissors") }
            .disabled(editor.sourceName != nil || editor.playhead <= clip.start + 0.05 || editor.playhead >= clip.start + clip.duration - 0.05)
        section("Volume envelope") {
            let visible = clip.timelineEnvelope(projectDuration: editor.project.duration)
            if visible.duration >= 1.0 / 600 {
                VolumeEnvelopeView(editor: editor, clip: visible).id(clip.id)
            } else {
                Text("No playable music in the current timeline range.").font(.caption).foregroundStyle(.secondary)
            }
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

    @ViewBuilder
    private func overlaySettings(_ overlay: OverlayClip) -> some View {
        Text(editor.media(overlay.clip.mediaID)?.name ?? "Overlay").font(.headline).lineLimit(2)
        HStack {
            Menu { ForEach(OverlayPreset.allCases, id: \.self) { preset in Button(preset.rawValue) { editor.setOverlayPreset(preset) } } } label: {
                Label("Layout", systemImage: "rectangle.inset.topright.filled")
            }
            let index = editor.project.overlays.firstIndex(where: { $0.id == overlay.id }) ?? 0
            ToolButton(title: "Move layer backward", symbol: "square.3.layers.3d.bottom.filled") { editor.moveOverlay(-1) }.disabled(index == 0)
            ToolButton(title: "Move layer forward", symbol: "square.3.layers.3d.top.filled") { editor.moveOverlay(1) }.disabled(index == editor.project.overlays.count - 1)
        }
        Button(action: editor.split) { Label("Split at Playhead", systemImage: "scissors") }
            .disabled(editor.sourceName != nil || editor.playhead <= overlay.start + 0.05 || editor.playhead >= overlay.start + overlay.duration - 0.05)
        if let animation = overlay.gifAnimation {
            animationSettings(current: { editor.selectedOverlay?.gifAnimation ?? animation }, duration: overlay.duration, prefix: "GIF") {
                guard editor.selectedOverlayID == overlay.id, editor.selectedOverlay?.gifAnimation != nil else { return }
                editor.updateOverlay(\.gifAnimation, Optional($0), label: $1)
            }
        }
        section("Placement") {
            numeric("Start", value: overlayBinding(\.start, "Overlay start"), range: 0...max(0.01, editor.project.duration), suffix: "s")
            if overlay.start >= editor.project.duration { Label("Outside video duration", systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            if overlay.gifAnimation != nil {
                ArtFrameControls(editor: editor, overlay: overlay)
            } else {
                numeric("Horizontal", value: overlayBinding(\.x, "Overlay horizontal"), range: 0...1, suffix: "x")
                numeric("Vertical", value: overlayBinding(\.y, "Overlay vertical"), range: 0...1, suffix: "x")
                numeric("Width", value: overlayBinding(\.width, "Overlay width"), range: 0.05...1, suffix: "x")
                numeric("Height", value: overlayBinding(\.height, "Overlay height"), range: 0.05...1, suffix: "x")
                numeric("Rotation", value: overlayBinding(\.rotation, "Overlay rotation"), range: -180...180, suffix: "deg")
            }
            Toggle("Fill frame", isOn: overlayBinding(\.fill, "Overlay fill"))
            if overlay.split != .none {
                Button("Restore Full-Frame Background") { editor.updateOverlay(\.split, .none, label: "Overlay background") }
            }
        }
        section("Composite") {
            numeric("Opacity", value: overlayBinding(\.opacity, "Overlay opacity"), range: 0...1, suffix: "x")
            Picker("Blend", selection: overlayBinding(\.blend, "Overlay blend")) {
                ForEach(OverlayBlend.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            numeric("Fade in", value: overlayBinding(\.clip.fadeIn, "Overlay fade in"), range: 0...max(0.01, min(5, overlay.duration / 2)), suffix: "s")
            numeric("Fade out", value: overlayBinding(\.clip.fadeOut, "Overlay fade out"), range: 0...max(0.01, min(5, overlay.duration / 2)), suffix: "s")
        }
        framingSettings(overlay.clip)
        section("Source") {
            if overlay.gifAnimation != nil {
                numeric("Art duration", value: Binding(get: { overlay.duration }, set: {
                    editor.updateOverlay(\.clip.sourceOut, overlay.clip.sourceIn + $0 * overlay.clip.speed, label: "Art duration")
                }), range: 0.05...max(60, overlay.duration), suffix: "s")
                Text("GIFs loop; pictures stay visible for the item’s duration. Content beyond the main video is not exported.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if editor.media(overlay.clip.mediaID)?.kind == .image {
                PictureDurationInput(editor: editor, clip: overlay.clip).id(overlay.id)
            } else {
                Toggle("Reverse video and audio", isOn: overlayBinding(\.clip.isReversed, "Reverse overlay"))
                numeric("In", value: overlayBinding(\.clip.sourceIn, "Overlay trim start"), range: 0...max(0, overlay.clip.sourceOut - 0.05), suffix: "s")
                numeric("Out", value: overlayBinding(\.clip.sourceOut, "Overlay trim end"), range: (overlay.clip.sourceIn + 0.05)...max(overlay.clip.sourceOut, editor.media(overlay.clip.mediaID)?.duration ?? 0), suffix: "s")
                ClipSpeedInput(speed: overlayBinding(\.clip.speed, "Overlay speed")).id(overlay.id)
            }
            Picker("Look", selection: overlayBinding(\.clip.look, "Overlay look")) {
                ForEach(Look.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            numeric("Exposure", value: overlayBinding(\.clip.exposure, "Overlay exposure"), range: -2...2, suffix: "EV")
            numeric("Saturation", value: overlayBinding(\.clip.saturation, "Overlay saturation"), range: 0...2, suffix: "x")
            if (overlay.clip.framingKeyframes ?? []).isEmpty {
                numeric("Zoom", value: overlayBinding(\.clip.zoom, "Overlay zoom"), range: 1...3, suffix: "x")
            }
        }
        if editor.media(overlay.clip.mediaID)?.kind != .image {
            section("Source audio") {
                numeric("Volume", value: overlayBinding(\.clip.volume, "Overlay volume"), range: 0...2, suffix: "x")
                Toggle("Mute", isOn: Binding(get: { overlay.clip.volume == 0 }, set: { editor.updateOverlay(\.clip.volume, $0 ? 0 : 1, label: "Mute overlay") }))
                DisclosureGroup("Volume points") { VolumeEnvelopeView(editor: editor, clip: overlay.clip.audioEnvelope).id(overlay.id) }
            }
        }
    }

    private func animationSettings(current: @escaping () -> GIFAnimation, duration: Double, prefix: String,
                                   update: @escaping (GIFAnimation, String) -> Void) -> some View {
        func binding<Value>(_ key: WritableKeyPath<GIFAnimation, Value>, _ name: String) -> Binding<Value> {
            Binding(get: { current()[keyPath: key] }, set: {
                var changed = current()
                changed[keyPath: key] = $0
                update(changed, "\(prefix) \(name)")
            })
        }
        return Group {
            section("Entrance") {
                Picker("Animation", selection: binding(\.entrance, "entrance")) {
                    ForEach(GIFEdgeAnimation.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                numeric("Duration", value: binding(\.entranceDuration, "entrance duration"), range: 0...60, suffix: "s")
                Text("Fly directions choose the edge the item enters from.").font(.caption).foregroundStyle(.secondary)
            }
            section("Spotlight / Emphasis") {
                Picker("Animation", selection: binding(\.emphasis, "emphasis")) {
                    ForEach(GIFEmphasisAnimation.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                numeric("Start after", value: binding(\.emphasisStart, "emphasis start"), range: 0...max(60, duration), suffix: "s")
                numeric("Duration", value: binding(\.emphasisDuration, "emphasis duration"), range: 0.02...60, suffix: "s")
            }
            section("Exit") {
                Picker("Animation", selection: binding(\.exit, "exit")) {
                    ForEach(GIFEdgeAnimation.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                numeric("Duration", value: binding(\.exitDuration, "exit duration"), range: 0...60, suffix: "s")
                Text("Fly directions choose the exit edge. Entrance and exit shorten to fit; emphasis runs between them when there is time.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func framingSettings(_ clip: Clip) -> some View {
        section("Animated framing") {
            Button { editor.openFramingEditor() } label: { Label("Edit Pan, Zoom & Rotation…", systemImage: "viewfinder") }
            Text("Set start, end and intermediate frames. Split boundaries stay linked until you unlink them.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func overlayBinding<Value>(_ key: WritableKeyPath<OverlayClip, Value>, _ label: String) -> Binding<Value> {
        let original = editor.selectedOverlay!
        return Binding(get: { (editor.selectedOverlay ?? original)[keyPath: key] }, set: { editor.updateOverlay(key, $0, label: label) })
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
                Text(suffix).foregroundStyle(.secondary).font(.system(size: 10)).lineLimit(1).frame(width: 22, alignment: .leading)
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