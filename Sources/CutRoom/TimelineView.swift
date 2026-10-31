import SwiftUI
import CutRoomCore

struct TimelineView: View {
    @ObservedObject var editor: EditorStore
    @State private var pixelsPerSecond = 65.0
    @State private var audioDragStart: Double?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("TIMELINE").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                ToolButton(title: "Undo", symbol: "arrow.uturn.backward", action: editor.undo).disabled(!editor.canUndo)
                ToolButton(title: "Redo", symbol: "arrow.uturn.forward", action: editor.redo).disabled(!editor.canRedo)
                Divider().frame(height: 18)
                ToolButton(title: "Split at playhead", symbol: "scissors", action: editor.split).disabled(editor.sourceName != nil || editor.project.clips.isEmpty)
                ToolButton(title: "Duplicate selection", symbol: "plus.square.on.square", action: editor.duplicate).disabled(editor.selectedClip == nil && editor.selectedAudio == nil)
                ToolButton(title: "Transition after selected clip", symbol: "rectangle.on.rectangle") {
                    if let id = editor.selectedClipID { editor.selectBoundary(after: id) }
                }.disabled(editor.selectedClipID.flatMap { editor.nextClip(after: $0) } == nil)
                ToolButton(title: "Delete selection", symbol: "trash", action: editor.deleteSelection).disabled(!hasSelection)
                ToolButton(title: "Move clip earlier", symbol: "arrow.left") { editor.moveSelection(-1) }.disabled(editor.selectedClip == nil)
                ToolButton(title: "Move clip later", symbol: "arrow.right") { editor.moveSelection(1) }.disabled(editor.selectedClip == nil)
                Spacer()
                Image(systemName: "minus.magnifyingglass").foregroundStyle(.secondary)
                Slider(value: $pixelsPerSecond, in: 12...160).frame(width: 110).accessibilityLabel("Timeline zoom")
                Image(systemName: "plus.magnifyingglass").foregroundStyle(.secondary)
                Text(timecode(editor.project.duration)).font(.system(size: 11, design: .monospaced)).frame(width: 70)
            }.padding(.horizontal, 16).frame(height: 44)
            Divider()
            GeometryReader { geometry in
                ScrollView([.horizontal, .vertical]) {
                    let width = max(geometry.size.width - 90, editor.project.duration * pixelsPerSecond + 120)
                    HStack(alignment: .top, spacing: 0) {
                        VStack(alignment: .leading, spacing: 0) {
                            Color.clear.frame(height: 30)
                            Label("Video", systemImage: "film").frame(height: 76)
                            ForEach(editor.project.audio) { _ in Label("Audio", systemImage: "waveform").frame(height: 40) }
                            if editor.project.audio.isEmpty { Label("Audio", systemImage: "waveform").frame(height: 40) }
                        }.font(.system(size: 10)).foregroundStyle(.secondary).padding(.leading, 14).frame(width: 84, alignment: .leading)
                        ZStack(alignment: .topLeading) {
                            VStack(alignment: .leading, spacing: 0) {
                                ruler(width: width)
                                ZStack(alignment: .leading) {
                                    ForEach(editor.project.clips) { clip in
                                        ClipStrip(editor: editor, clip: clip, pixelsPerSecond: pixelsPerSecond)
                                            .frame(width: max(1, clip.duration * pixelsPerSecond), height: 68)
                                            .draggable("clip:\(clip.id.uuidString)")
                                            .dropDestination(for: String.self) { values, _ in
                                                guard let value = values.first else { return false }
                                                return acceptDrop(value, before: clip.id)
                                            }
                                            .offset(x: editor.project.start(of: clip.id) * pixelsPerSecond)
                                    }
                                    ForEach(Array(editor.project.clips.dropLast())) { clip in boundaryControl(after: clip) }
                                }.frame(width: width, height: 76, alignment: .leading)
                                    .background(Color.white.opacity(0.025))
                                ForEach(editor.project.audio) { clip in audioStrip(clip, width: width) }
                                if editor.project.audio.isEmpty { Color.white.opacity(0.015).frame(height: 40) }
                                Color.clear.frame(height: 28)
                            }
                            if editor.sourceName == nil && !editor.project.clips.isEmpty {
                                Rectangle().fill(Color.white.opacity(0.85)).frame(width: 1, height: CGFloat(114 + max(1, editor.project.audio.count) * 40))
                                    .overlay(alignment: .top) { Image(systemName: "arrowtriangle.down.fill").font(.system(size: 10)).offset(y: -2) }
                                    .offset(x: min(editor.playhead, editor.project.duration) * pixelsPerSecond)
                                    .allowsHitTesting(false)
                            }
                        }
                        .frame(width: width)
                        .coordinateSpace(name: "timeline")
                        .dropDestination(for: String.self) { values, _ in
                            guard let value = values.first else { return false }
                            return acceptDrop(value, before: nil)
                        }
                    }
                }
            }
        }.disabled(editor.locked)
    }

    private var hasSelection: Bool { editor.selectedClip != nil || editor.selectedAudio != nil || editor.selectedTransition != nil }

    private func boundaryControl(after clip: Clip) -> some View {
        let transition = editor.project.transitions.first { $0.from == clip.id }
        let duration = transition?.duration ?? 0
        let start = editor.project.start(of: clip.id) + clip.duration - duration
        let width = max(22, duration * pixelsPerSecond)
        return Button { editor.selectBoundary(after: clip.id) } label: {
            VStack(spacing: 4) {
                Image(systemName: transition == nil ? "plus" : "rectangle.on.rectangle")
                if width > 45, let transition { Text("\(transition.durationFrames)f").font(.system(size: 9, design: .monospaced)) }
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(transition == nil ? Color.white : studioAccent)
            .frame(width: width, height: transition == nil ? 24 : 64)
            .background(Color.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(editor.selectedBoundaryFrom == clip.id ? Color.yellow : studioAccent.opacity(0.7)))
        }
        .buttonStyle(.plain)
        .help(transition?.style.name ?? "Add transition")
        .accessibilityLabel(transition?.style.name ?? "Add transition")
        .accessibilityIdentifier("transition-\(clip.id)")
        .offset(x: start * pixelsPerSecond + (duration * pixelsPerSecond - width) / 2)
    }

    private func ruler(width: Double) -> some View {
        let step = pixelsPerSecond < 35 ? 5 : 1
        return ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(Array(stride(from: 0, through: Int(width / pixelsPerSecond), by: step)), id: \.self) { second in
                VStack(alignment: .leading, spacing: 4) {
                    Text(timecode(Double(second))).font(.system(size: 9, design: .monospaced)).foregroundStyle(.secondary)
                    Rectangle().fill(Color.white.opacity(0.16)).frame(width: 1, height: 5)
                }.offset(x: Double(second) * pixelsPerSecond, y: 5)
            }
        }.frame(height: 30).clipped().contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                guard editor.sourceName == nil else { return }
                editor.seek(value.location.x / pixelsPerSecond)
            })
    }

    private func audioStrip(_ clip: AudioClip, width: Double) -> some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: min(clip.start * pixelsPerSecond, width - 24))
            HStack(spacing: 6) {
                Image(systemName: "waveform")
                Text(editor.media(clip.mediaID)?.name ?? "Audio").lineLimit(1)
                Spacer(minLength: 0)
            }.font(.system(size: 10)).padding(.horizontal, 8)
                .frame(width: max(24, min(clip.duration, max(0, editor.project.duration - clip.start)) * pixelsPerSecond), height: 28)
                .background(studioAccent.opacity(0.25), in: RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(editor.selectedAudioID == clip.id ? Color.white : studioAccent.opacity(0.6), lineWidth: 1))
                .contentShape(Rectangle())
                .onTapGesture { editor.selectAudio(clip.id) }
                .gesture(DragGesture(minimumDistance: 5, coordinateSpace: .named("timeline"))
                    .onChanged { value in
                        if audioDragStart == nil { audioDragStart = clip.start; editor.selectAudio(clip.id) }
                        editor.updateAudio(\.start, max(0, min(editor.project.duration, (audioDragStart ?? 0) + value.translation.width / pixelsPerSecond)), label: "Move audio")
                    }.onEnded { _ in audioDragStart = nil })
            Spacer(minLength: 0)
        }.frame(height: 40).frame(width: width, alignment: .leading).clipped()
    }

    private func acceptDrop(_ value: String, before destination: UUID?) -> Bool {
        let parts = value.split(separator: ":", maxSplits: 1)
        guard parts.count == 2, let id = UUID(uuidString: String(parts[1])) else { return false }
        if parts[0] == "media", let media = editor.media(id) { editor.add(media); return true }
        if parts[0] == "clip" {
            if let destination { editor.move(id, before: destination) }
            else {
                editor.edit("Reorder") { project in
                    guard let index = project.clips.firstIndex(where: { $0.id == id }) else { return }
                    project.clips.append(project.clips.remove(at: index))
                }
            }
            return true
        }
        return false
    }
}

struct ClipStrip: View {
    @ObservedObject var editor: EditorStore
    let clip: Clip
    let pixelsPerSecond: Double
    @State private var trimOrigin: Double?

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            GeometryReader { geometry in
                if let image = editor.thumbnails[clip.mediaID] {
                    HStack(spacing: 1) {
                        ForEach(0..<min(100, max(1, Int(geometry.size.width / 95) + 1)), id: \.self) { _ in
                            Image(nsImage: image).resizable().scaledToFill().frame(width: 95, height: 68).clipped()
                        }
                    }
                } else { Color.blue.opacity(0.3) }
            }.clipped()
            HStack(spacing: 4) {
                if !clip.title.isEmpty { Image(systemName: "textformat") }
                if clip.volume == 0 { Image(systemName: "speaker.slash.fill") }
                Text(editor.media(clip.mediaID)?.name ?? "Clip").lineLimit(1)
                if clip.speed != 1 { Text("\(clip.speed, specifier: "%.2g")x") }
            }.font(.system(size: 10, weight: .medium)).padding(.horizontal, 10).frame(height: 22).frame(maxWidth: .infinity, alignment: .leading).background(.black.opacity(0.7))
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(editor.selectedClipID == clip.id ? Color.yellow : Color.blue.opacity(0.7), lineWidth: 2))
        .overlay(alignment: .leading) { if editor.selectedClipID == clip.id { trimHandle(leading: true) } }
        .overlay(alignment: .trailing) { if editor.selectedClipID == clip.id { trimHandle(leading: false) } }
        .contentShape(Rectangle()).onTapGesture { editor.selectClip(clip.id) }
        .help("\(editor.media(clip.mediaID)?.name ?? "Clip") - \(timecode(clip.duration))")
    }

    private func trimHandle(leading: Bool) -> some View {
        RoundedRectangle(cornerRadius: 2).fill(Color.yellow).frame(width: 7)
            .overlay(Rectangle().fill(.black.opacity(0.5)).frame(width: 1, height: 20))
            .help(leading ? "Trim start" : "Trim end")
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("timeline"))
                .onChanged { value in
                    if trimOrigin == nil { trimOrigin = leading ? clip.sourceIn : clip.sourceOut }
                    let position = (trimOrigin ?? 0) + value.translation.width / pixelsPerSecond * clip.speed
                    if leading {
                        editor.updateClip(\.sourceIn, max(0, min(position, clip.sourceOut - 0.05)), label: "Trim start")
                    } else {
                        editor.updateClip(\.sourceOut, max(clip.sourceIn + 0.05, min(position, editor.media(clip.mediaID)?.duration ?? clip.sourceOut)), label: "Trim end")
                    }
                }.onEnded { _ in trimOrigin = nil })
    }
}