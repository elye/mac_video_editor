import SwiftUI
import CutRoomCore

struct LyricsEditorView: View {
    @ObservedObject var editor: EditorStore
    let clipID: UUID
    @State private var language = "en-US"
    @State private var offlineAvailable = OfflineLyricTranscriber.supports("en-US")
    @State private var pendingReplacement: String?

    private var track: LyricTrack? { editor.project.lyrics.first { $0.clipID == clipID } }
    private var source: LyricSource? { editor.project.lyricSources.first { $0.clipID == clipID } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("Lyrics", systemImage: "text.quote").font(.title2)
                Text(source.flatMap { editor.media($0.mediaID)?.name } ?? "Clip").lineLimit(1).foregroundStyle(.secondary)
                Spacer()
                Button("Done") { editor.lyricEditorID = nil }.keyboardShortcut(.cancelAction).disabled(editor.locked)
            }
            HStack {
                Picker("Language", selection: $language) {
                    ForEach(OfflineLyricTranscriber.languages, id: \.identifier) { locale in
                        Text(Locale.current.localizedString(forIdentifier: locale.identifier) ?? locale.identifier).tag(locale.identifier)
                    }
                }.frame(maxWidth: 340)
                Label(offlineAvailable ? "Offline model ready" : "Offline model unavailable", systemImage: offlineAvailable ? "checkmark.circle" : "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.secondary)
            }.disabled(editor.locked)
            HStack {
                Button { replace("generate") } label: { Label("Generate Lyrics (Offline)", systemImage: "waveform") }
                    .disabled(editor.locked || !offlineAvailable)
                Button { replace("import") } label: { Label("Import LRC", systemImage: "square.and.arrow.down") }.disabled(editor.locked)
                Button { editor.addLyric(at: editor.playhead, for: clipID) } label: { Label("Add at Playhead", systemImage: "plus") }.disabled(editor.locked)
                Spacer()
                ToolButton(title: "Undo", symbol: "arrow.uturn.backward", action: editor.undo).disabled(editor.locked || !editor.canUndo)
                ToolButton(title: "Redo", symbol: "arrow.uturn.forward", action: editor.redo).disabled(editor.locked || !editor.canRedo)
            }
            if let progress = editor.lyricProgress {
                HStack {
                    ProgressView(value: progress)
                    Text("\(Int(progress * 100))%").monospacedDigit()
                    Button("Cancel", action: editor.cancelLyrics)
                }
            }
            if let track {
                HStack {
                    Toggle("Show lyrics", isOn: Binding(get: { track.enabled }, set: { editor.updateLyricTrack(clipID, \.enabled, $0) }))
                    Picker("Position", selection: Binding(get: { track.position }, set: { editor.updateLyricTrack(clipID, \.position, $0) })) {
                        ForEach(LyricPosition.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.frame(width: 220)
                    Text("Size").font(.caption)
                    Slider(value: Binding(get: { track.fontScale }, set: { editor.updateLyricTrack(clipID, \.fontScale, $0) }), in: 0.02...0.1).frame(width: 100).accessibilityLabel("Lyric text size")
                    Spacer()
                    Text("\(track.cues.count) lines").foregroundStyle(.secondary)
                }.disabled(editor.locked)
            }
            Divider()
            HStack {
                Text("SOURCE IN").frame(width: 80)
                Text("SOURCE OUT").frame(width: 80)
                Text("LYRIC")
                Spacer()
            }.font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach((track?.cues ?? []).sorted { $0.start < $1.start }) { cue in
                        LyricLineRow(editor: editor, clipID: clipID, cue: cue)
                        Divider()
                    }
                    if track?.cues.isEmpty != false { Text("No lyric lines").foregroundStyle(.secondary).padding(40) }
                }
            }.disabled(editor.locked)
            HStack {
                ToolButton(title: editor.isPlaying ? "Pause" : "Play", symbol: editor.isPlaying ? "pause.fill" : "play.fill", action: editor.togglePlayback)
                Slider(value: Binding(get: { min(editor.playhead, max(0.001, editor.project.duration)) }, set: editor.seek), in: 0...max(0.001, editor.project.duration)).accessibilityLabel("Lyric playhead")
                Text(timecode(editor.playhead)).monospacedDigit()
            }.disabled(editor.locked || editor.isBuilding)
        }.padding(20).frame(minWidth: 740, idealWidth: 820, minHeight: 480, idealHeight: 590)
            .background(Color(nsColor: .windowBackgroundColor)).preferredColorScheme(.dark).tint(studioAccent)
            .onChange(of: language) { _, value in offlineAvailable = OfflineLyricTranscriber.supports(value) }
            .confirmationDialog("Replace this clip's existing lyrics?", isPresented: Binding(get: { pendingReplacement != nil }, set: { if !$0 { pendingReplacement = nil } })) {
                Button("Replace Lyrics") { if let action = pendingReplacement { perform(action) }; pendingReplacement = nil }
                Button("Cancel", role: .cancel) { pendingReplacement = nil }
            }
            .interactiveDismissDisabled(editor.locked)
            .alert("Lyrics", isPresented: Binding(get: { editor.error != nil }, set: { if !$0 { editor.error = nil } })) {
                Button("OK") { editor.error = nil }
            } message: { Text(editor.error ?? "") }
    }

    private func replace(_ action: String) {
        if track?.cues.isEmpty == false { pendingReplacement = action } else { perform(action) }
    }

    private func perform(_ action: String) {
        if action == "generate" { editor.generateLyrics(for: clipID, language: language) }
        else { editor.importLyrics(for: clipID) }
    }
}

private struct LyricLineRow: View {
    @ObservedObject var editor: EditorStore
    let clipID: UUID
    let cue: LyricCue
    @State private var draft: LyricCue

    init(editor: EditorStore, clipID: UUID, cue: LyricCue) {
        self.editor = editor
        self.clipID = clipID
        self.cue = cue
        _draft = State(initialValue: cue)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            TextField("Source in", value: $draft.start, format: .number.precision(.fractionLength(2))).frame(width: 80)
            TextField("Source out", value: $draft.end, format: .number.precision(.fractionLength(2))).frame(width: 80)
            TextField("Lyric text", text: $draft.text, axis: .vertical).lineLimit(1...4)
            ToolButton(title: "Apply line changes", symbol: "checkmark") { editor.updateLyricCue(draft, for: clipID) }.disabled(draft == cue)
            ToolButton(title: "Seek to line", symbol: "play.fill") {
                if let source = editor.project.lyricSources.first(where: { $0.clipID == clipID }) {
                    let mapping = TimeMapping(sourceIn: source.sourceIn, speed: source.speed, start: source.start,
                                              sourceOut: source.sourceOut, reversed: source.reversed)
                    editor.seek(mapping.projectTime(atSourceTime: source.reversed ? cue.end : cue.start))
                }
            }
            ToolButton(title: "Delete lyric line", symbol: "trash") {
                editor.edit("Delete lyric line") { project in
                    guard let index = project.lyrics.firstIndex(where: { $0.clipID == clipID }) else { return }
                    project.lyrics[index].cues.removeAll { $0.id == cue.id }
                }
            }
        }.textFieldStyle(.roundedBorder)
            .onSubmit { editor.updateLyricCue(draft, for: clipID) }
            .onChange(of: cue) { _, value in draft = value }
    }
}