import AppKit
import AVKit
import SwiftUI
import CutRoomCore

let studioAccent = Color(red: 0.43, green: 0.84, blue: 0.70)

enum TimelinePalette {
    static let art = Color(red: 0.39, green: 0.62, blue: 0.65)
    static let text = Color(red: 0.63, green: 0.53, blue: 0.70)
    static let audio = Color(red: 0.45, green: 0.68, blue: 0.56)
    static let overlay = Color.cyan

    static func lane(_ color: Color) -> Color { color.opacity(0.06) }
    static func clip(_ color: Color) -> Color { color.opacity(0.27) }
    static func inspector(_ color: Color) -> Color { color.opacity(0.10) }
}

func timecode(_ seconds: Double) -> String {
    guard seconds.isFinite else { return "00:00.00" }
    let value = max(0, seconds)
    return String(format: "%02d:%05.2f", Int(value) / 60, value.truncatingRemainder(dividingBy: 60))
}

struct ToolButton: View {
    let title: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 24, height: 24) }
            .buttonStyle(.borderless)
            .help(title)
            .accessibilityLabel(title)
    }
}

struct EditorView: View {
    @ObservedObject var editor: EditorStore
    @State private var search = ""
    @State private var mediaFilter = "All"
    @State private var isDropTarget = false
    @State private var insertionMedia: MediaItem?
    @State private var insertionPosition = 0.0

    var filteredMedia: [MediaItem] {
        editor.project.media.filter {
            (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)) &&
            (mediaFilter == "All" || (mediaFilter == "Video" && $0.kind == .video)
             || (mediaFilter == "Audio" && $0.kind == .audio) || (mediaFilter == "Pictures" && $0.kind == .image)
             || (mediaFilter == "Text" && $0.kind == .richText))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HSplitView {
                library.frame(minWidth: 235, idealWidth: 290, maxWidth: 420)
                viewer.frame(minWidth: 360, maxWidth: .infinity)
                InspectorView(editor: editor).frame(minWidth: 260, idealWidth: 280, maxWidth: 340)
            }
            .frame(minHeight: 300, maxHeight: .infinity)
            Divider()
            TimelineView(editor: editor).frame(height: 270)
            Divider()
            footer
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .tint(studioAccent)
        .preferredColorScheme(.dark)
        .background(WindowGuard(editor: editor))
        .sheet(isPresented: Binding(get: { editor.lyricEditorID != nil }, set: { if !$0 && !editor.locked { editor.lyricEditorID = nil } })) {
            if let id = editor.lyricEditorID { LyricsEditorView(editor: editor, clipID: id) }
        }
        .sheet(isPresented: $editor.showExportSettings) { ExportSettingsView(editor: editor) }
        .sheet(isPresented: $editor.showFramingEditor) {
            if let clip = editor.framingClip { FramingEditorView(editor: editor, clipID: clip.id) }
        }
        .sheet(item: $insertionMedia) { media in
            VideoRangeInsertionView(editor: editor, media: media, position: insertionPosition)
        }
        .sheet(item: $editor.richTextSession) { session in
            RichTextEditorView(editor: editor, session: session)
        }
        .overlay {
            if let progress = editor.exportProgress {
                busyPanel("Exporting movie") {
                    ProgressView(value: progress).frame(width: 260)
                    HStack {
                        Text("\(Int(progress * 100))%").monospacedDigit().foregroundStyle(.secondary)
                        Spacer()
                        Button("Cancel", action: editor.cancelExport)
                    }
                }
            } else if let busy = editor.busy {
                busyPanel(busy) { ProgressView().controlSize(.small) }
            }
        }
        .alert("Unable to complete operation", isPresented: Binding(get: { editor.error != nil }, set: { if !$0 { editor.error = nil } })) {
            Button("OK") { editor.error = nil }
        } message: { Text(editor.error ?? "") }
    }

    private var header: some View {
        HStack(spacing: 16) {
            HStack(spacing: 8) {
                Image(systemName: "film.stack.fill").foregroundStyle(studioAccent)
                Text("CutRoom").font(.system(size: 17, weight: .semibold, design: .rounded))
            }
            Divider().frame(height: 20)
            Text(editor.project.name).fontWeight(.medium).lineLimit(1)
            if editor.dirty { Circle().fill(studioAccent).frame(width: 5, height: 5).help("Unsaved changes") }
            Spacer()
            ToolButton(title: "New project", symbol: "doc.badge.plus", action: editor.newProject)
            ToolButton(title: "Open project", symbol: "folder", action: editor.openProject)
            ToolButton(title: "Save project", symbol: "square.and.arrow.down") { Task { await editor.save() } }
            Divider().frame(height: 20)
            Button(action: editor.importMedia) { Label("Import", systemImage: "plus") }
            Button(action: editor.importAndInsertMedia) { Label("Insert Media…", systemImage: "plus.square.on.square") }
                .help("Choose a video, picture or music file and insert it at the playhead.")
            Button(action: editor.exportMovie) { Label("Export", systemImage: "square.and.arrow.up") }
                .buttonStyle(.plain).padding(.horizontal, 12).padding(.vertical, 6)
                .background(studioAccent, in: RoundedRectangle(cornerRadius: 5)).foregroundStyle(.black)
                .opacity(editor.project.duration <= 0 ? 0.4 : 1)
                .disabled(editor.project.duration <= 0)
        }
        .padding(.horizontal, 18).frame(height: 52)
        .disabled(editor.locked)
    }

    private var library: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("MEDIA").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                Text("\(editor.project.media.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                ToolButton(title: "Create rich text", symbol: "text.badge.plus", action: editor.newRichText)
                ToolButton(title: "Import media", symbol: "plus", action: editor.importMedia)
            }
            Picker("Media type", selection: $mediaFilter) {
                ForEach(["All", "Video", "Audio", "Pictures", "Text"], id: \.self) { Text($0) }
            }.pickerStyle(.segmented).labelsHidden()
            TextField("Search media", text: $search).textFieldStyle(.roundedBorder)
            if editor.project.media.isEmpty {
                Spacer()
                VStack(spacing: 16) {
                    Image(systemName: "rectangle.stack.badge.plus").font(.system(size: 32, weight: .light)).foregroundStyle(.secondary)
                    Text("Your media").font(.headline)
                    Button("Import Media", action: editor.importMedia)
                    Button("Create Rich Text", action: editor.newRichText)
                    Button("Create Sample Film", action: editor.createDemo).buttonStyle(.link)
                }.frame(maxWidth: .infinity)
                Spacer()
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 10)], spacing: 16) {
                        ForEach(filteredMedia) { media in mediaTile(media) }
                    }
                }
                if filteredMedia.isEmpty { Text("No matching media").foregroundStyle(.secondary).frame(maxWidth: .infinity) }
            }
        }
        .padding(16)
        .background(isDropTarget ? studioAccent.opacity(0.08) : Color(nsColor: .controlBackgroundColor).opacity(0.3))
        .dropDestination(for: URL.self) { urls, _ in
            guard !editor.locked else { return false }
            Task { await editor.importURLs(urls) }
            return true
        } isTargeted: { isDropTarget = $0 }
        .disabled(editor.locked)
    }

    func mediaTile(_ media: MediaItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomTrailing) {
                GeometryReader { geometry in
                    if let image = editor.thumbnails[media.id] {
                        Image(nsImage: image).resizable().scaledToFill().frame(width: geometry.size.width, height: geometry.size.height).clipped()
                    } else {
                        Rectangle().fill(Color(nsColor: .separatorColor).opacity(0.3))
                        Image(systemName: media.kind == .audio ? "waveform" : (media.kind == .image ? "photo" : (media.kind == .richText ? "doc.richtext" : "film")))
                            .font(.title2).foregroundStyle(media.kind == .audio ? studioAccent : .secondary)
                            .frame(width: geometry.size.width, height: geometry.size.height)
                    }
                }
                if media.kind != .richText {
                    Text(timecode(media.duration)).font(.system(size: 9, weight: .medium, design: .monospaced))
                        .padding(4).background(.black.opacity(0.7)).padding(4)
                }
            }
            .aspectRatio(16.0 / 9, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 5))
            .overlay {
                RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(editor.selectedMediaID == media.id ? Color.yellow : Color.clear, lineWidth: 2)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle()).onTapGesture { editor.preview(media) }
            HStack(spacing: 4) {
                Text(media.name).font(.system(size: 11, weight: .medium)).lineLimit(1)
                Spacer(minLength: 0)
                ToolButton(title: "Add \(media.name) to timeline", symbol: "plus.circle.fill") { editor.add(media) }
                    .foregroundStyle(studioAccent)
                if media.kind == .video || media.kind == .image {
                    ToolButton(title: "Add \(media.name) as visual overlay", symbol: "rectangle.on.rectangle") { editor.addOverlay(media) }
                        .disabled(editor.project.duration <= 0 || editor.project.overlays.count >= 8)
                }
            }
        }
        .draggable("media:\(media.id.uuidString)")
        .contextMenu {
            Button(media.kind == .richText ? "Edit Rich Text" : "Preview") { editor.preview(media) }
            Button("Add to Timeline") { editor.add(media) }
            if media.kind == .video || media.kind == .audio {
                Button { if editor.add(media), let id = editor.selectedAudioID ?? editor.selectedClipID { editor.openLyrics(for: id) } } label: { Label("Add with Lyrics...", systemImage: "text.quote") }
            }
            if media.kind == .image {
                Button { editor.addArt(media) } label: { Label("Add to Art Track", systemImage: "photo.badge.plus") }
                    .disabled(editor.project.overlays.count >= 8)
                Button { editor.addOverlay(media) } label: { Label("Add as Picture Overlay", systemImage: "rectangle.on.rectangle") }
                    .disabled(editor.project.duration <= 0 || editor.project.overlays.count >= 8)
            }
            if media.kind == .video {
                Button { editor.addAsAudio(media) } label: { Label("Add as Audio", systemImage: "waveform") }
                    .disabled(editor.locked)
                Button("Insert Range at Playhead…") {
                    editor.player.pause()
                    editor.isPlaying = false
                    insertionPosition = editor.project.clips.isEmpty ? 0 : editor.playhead
                    insertionMedia = media
                }
                .disabled(editor.locked || editor.sourceName != nil)
                Button { editor.addOverlay(media) } label: { Label("Add as Video Overlay", systemImage: "rectangle.on.rectangle") }
                    .disabled(editor.project.duration <= 0 || editor.project.overlays.count >= 8)
            }
            Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: media.path)]) }
            Divider()
            Button("Remove from Media", systemImage: "trash", role: .destructive) { editor.removeMedia(media.id) }
        }
    }

    private var viewer: some View {
        VStack(spacing: 0) {
            HStack {
                Text(editor.sourceName == nil ? "VIEWER" : "SOURCE").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                if let name = editor.sourceName {
                    Text(name).font(.caption).lineLimit(1)
                    Button("Timeline") { editor.rebuild() }.controlSize(.small)
                } else {
                    Text(editor.project.format.rawValue).font(.caption.monospaced()).foregroundStyle(.secondary)
                    if editor.project.duration > 0 {
                        Button("Reload Preview") { editor.rebuild(reload: true) }
                            .controlSize(.small).disabled(editor.isBuilding || editor.locked)
                    }
                }
            }.padding(.horizontal, 18).frame(height: 42)
            ZStack {
                Color.black
                MoviePreviewSurface(editor: editor)
                if editor.project.duration <= 0 && editor.sourceName == nil {
                    VStack(spacing: 12) {
                        Image(systemName: "play.rectangle").font(.system(size: 42, weight: .ultraLight))
                        Text("No pictures, video or music in timeline").font(.system(size: 13))
                    }.foregroundStyle(.white.opacity(0.35))
                }
                if editor.isBuilding { ProgressView().controlSize(.small).padding(14).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 6)) }
            }.padding(.horizontal, 18).padding(.bottom, 12)
            HStack(spacing: 12) {
                ToolButton(title: "Go to beginning", symbol: "backward.end.fill") { editor.seek(0) }
                ToolButton(title: editor.isPlaying ? "Pause" : "Play", symbol: editor.isPlaying ? "pause.fill" : "play.fill", action: editor.togglePlayback)
                Slider(value: Binding(get: { min(editor.playhead, max(0.001, editor.previewDuration)) }, set: editor.seek), in: 0...max(0.001, editor.previewDuration))
                    .accessibilityLabel("Playhead")
                Text(timecode(editor.playhead)).font(.system(size: 11, design: .monospaced)).frame(width: 68)
                Text("/ " + timecode(editor.previewDuration)).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
            }.padding(.horizontal, 18).padding(.bottom, 16)
                .disabled(editor.isBuilding || editor.player.currentItem == nil || editor.locked)
        }
    }

    private var footer: some View {
        HStack {
            Circle().fill(editor.dirty ? Color.orange : studioAccent).frame(width: 5, height: 5)
            Text(editor.dirty ? "Unsaved changes" : "Saved").font(.system(size: 10))
            if let notice = editor.notice {
                Text(notice).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                ToolButton(title: "Dismiss status", symbol: "xmark") { editor.notice = nil }
            }
            Spacer()
            Text("\(editor.project.clips.count) clips").font(.system(size: 10)).foregroundStyle(.secondary)
            Text("\(editor.project.format.width) x \(editor.project.format.height)  |  30 fps").font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
        }.padding(.horizontal, 16).frame(height: 28)
    }

    private func busyPanel<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea()
            VStack(spacing: 20) {
                Text(title).font(.headline)
                content()
            }.padding(28).frame(minWidth: 330).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        }
    }
}

struct WindowGuard: NSViewRepresentable {
    let editor: EditorStore
    func makeCoordinator() -> Coordinator { Coordinator(editor: editor) }
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async { view.window?.delegate = context.coordinator }
    }

    final class Coordinator: NSObject, NSWindowDelegate {
        let editor: EditorStore
        init(editor: EditorStore) { self.editor = editor }
        func windowShouldClose(_ sender: NSWindow) -> Bool {
            guard !editor.locked else { NSSound.beep(); return false }
            guard editor.dirty else { return true }
            Task { @MainActor in if await editor.confirmDiscard() { sender.close() } }
            return false
        }
    }
}