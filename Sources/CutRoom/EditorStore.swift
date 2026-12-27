import AppKit
import AVFoundation
import Combine
import CutRoomCore
import UniformTypeIdentifiers

extension UTType {
    static let cutroomProject = UTType(exportedAs: "dev.cutroom.project", conformingTo: .package)
}

enum TimelineClipSelection: Hashable {
    case video(UUID)
    case overlay(UUID)
    case text(UUID)
    case audio(UUID)
}

struct TimelineNavigationItem: Equatable {
    let selection: TimelineClipSelection
    let start: Double
    let end: Double

    func distance(to other: TimelineNavigationItem) -> Double {
        max(0, other.start - end, start - other.end)
    }
}

private func askVideoInsertionPlacement(_ name: String) -> VideoInsertionPlacement? {
    let alert = NSAlert()
    alert.messageText = "Insert \(name)"
    alert.informativeText = "The insertion point is inside a clip. Where would you like to insert the new clip?"
    alert.addButton(withTitle: "Before")
    alert.addButton(withTitle: "Split and Insert")
    alert.addButton(withTitle: "After")
    alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
    switch alert.runModal() {
    case .alertFirstButtonReturn: return .before
    case .alertSecondButtonReturn: return .split
    case .alertThirdButtonReturn: return .after
    default: return nil
    }
}

@MainActor
final class EditorStore: ObservableObject {
    @Published private(set) var project = Project()
    @Published private(set) var selectedMediaID: UUID?
    @Published var selectedClipID: UUID?
    @Published var selectedAudioID: UUID?
    @Published var selectedOverlayID: UUID? {
        didSet {
            if selectedOverlayID != oldValue {
                if let oldValue { setPreviewArtPose(nil, for: oldValue) }
                selectedArtKeyID = nil
                artPoseDraft = nil
                inspectingArtFrame = false
                elementInspectorTab = .specific
            }
        }
    }
    @Published var selectedArtKeyID: UUID?
    @Published var artPoseDraft: ArtPose?
    @Published var inspectingArtFrame = false
    @Published var selectedTextID: UUID? {
        didSet {
            if selectedTextID != oldValue {
                selectedTextKeyID = nil; textPoseDraft = nil; inspectingTextFrame = false
                elementInspectorTab = .specific
            }
        }
    }
    @Published var elementInspectorTab: ElementInspectorTab = .specific
    @Published var selectedTextKeyID: UUID?
    @Published var textPoseDraft: TextPose?
    @Published var inspectingTextFrame = false
    @Published var applyToAllFrames: [TimelineClipSelection: Bool] = [:]
    @Published var lyricEditorID: UUID?
    @Published var lyricProgress: Double?
    @Published var selectedBoundaryFrom: UUID?
    @Published var thumbnails: [UUID: NSImage] = [:]
    @Published var playhead = 0.0
    @Published var isPlaying = false
    @Published var isBuilding = false
    @Published var busy: String?
    @Published var error: String?
    @Published var notice: String?
    @Published var dirty = false
    @Published var exportProgress: Double?
    @Published var showExportSettings = false
    @Published var showFramingEditor = false
    @Published var richTextSession: RichTextSession?
    @Published var selectedFramingID: UUID?
    @Published var exportSettings = ExportSettings()
    @Published var sourceName: String?
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    let player = AVPlayer()
    private(set) var projectURL: URL?
    private var undoStack: [Project] = []
    private var redoStack: [Project] = []
    private var previewTask: Task<Void, Never>?
    private var previewGeneration = UUID()
    private var previewBundle: RenderBundle?
    private var pendingPreview: Project?
    private var readyItem: AVPlayerItem?
    private var readySourceName: String?
    private var readyMediaID: UUID?
    private var readyProjectGeneration: UUID?
    private var readyTimelineProject: Project?
    private var previewError: String?
    private(set) var seekRevision = 0
    private var exportTask: Task<Void, Never>?
    private var lyricTask: Task<Void, Never>?
    private let lyricTranscriber = OfflineLyricTranscriber()
    private var timeObserver: Any?
    private var itemObserver: NSKeyValueObservation?
    private var projectGeneration = UUID()
    private var lastEdit = ""
    private var lastEditTime = Date.distantPast
    private let recoveryURL: URL
    private var timelinePlayheadBeforeSource = 0.0
    var chooseVideoInsertionPlacement: (String) -> VideoInsertionPlacement? = askVideoInsertionPlacement

    private var insertionPlayhead: Double {
        sourceName == nil ? playhead : timelinePlayheadBeforeSource
    }

    struct Recovery: Codable {
        var project: Project
        var savedURL: URL?
    }

    var selectedClip: Clip? { project.clips.first { $0.id == selectedClipID } }
    var selectedAudio: AudioClip? { project.audio.first { $0.id == selectedAudioID } }
    var selectedOverlay: OverlayClip? { project.overlays.first { $0.id == selectedOverlayID } }
    var selectedText: TextClip? { project.textClips.first { $0.id == selectedTextID } }
    var selectedTransition: ClipTransition? { project.transitions.first { $0.from == selectedBoundaryFrom } }

    func setPreviewArtPose(_ pose: ArtPose?, for id: UUID) {
        previewBundle?.setOverlayPosePreview(pose, for: id)
        guard !isPlaying, sourceName == nil, let item = player.currentItem, previewBundle != nil else { return }
        guard let composition = item.videoComposition?.mutableCopy() as? AVMutableVideoComposition else {
            error = "Cannot refresh the art preview."
            return
        }
        // A same-time seek reuses the paused frame; replacing the composition invalidates it.
        item.videoComposition = composition
    }

    var previewPresentationTime: Double {
        guard sourceName == nil, !isPlaying, project.duration > 0 else { return playhead }
        if let selection = navigableTimelineSelection,
           let item = timelineNavigationRows.joined().first(where: { $0.selection == selection }),
           abs(playhead - item.end) < 1e-6, item.end <= project.duration,
           item.end > item.start {
            return max(item.start, item.end - 1.0 / 30)
        }
        return playhead >= project.duration ? max(0, project.duration - 1.0 / 30) : playhead
    }

    private func previewTime(_ seconds: Double) -> CMTime {
        // Match composition boundaries instead of truncating to the preceding tick.
        CMTime(value: Int64((seconds * 600).rounded()), timescale: 600)
    }

    private func clearTimelineSelection() {
        selectedClipID = nil
        selectedAudioID = nil
        selectedOverlayID = nil
        selectedTextID = nil
        selectedBoundaryFrom = nil
    }

    func setTimelineSelection(_ selection: TimelineClipSelection, at time: Double? = nil) {
        let ids: (video: UUID?, overlay: UUID?, text: UUID?, audio: UUID?)
        switch selection {
        case .video(let id): ids = (id, nil, nil, nil)
        case .overlay(let id): ids = (nil, id, nil, nil)
        case .text(let id): ids = (nil, nil, id, nil)
        case .audio(let id): ids = (nil, nil, nil, id)
        }
        selectedClipID = ids.video
        selectedOverlayID = ids.overlay
        selectedTextID = ids.text
        selectedAudioID = ids.audio
        selectedBoundaryFrom = nil
        selectedMediaID = nil
        if let clip = selectedText, !clip.editableFrames.contains(where: { $0.id == selectedTextKeyID }) {
            let position = (time ?? playhead) - clip.start
            selectedTextKeyID = clip.editableFrames.min { abs($0.time - position) < abs($1.time - position) }?.id
        }
        if let overlay = selectedOverlay, overlay.gifAnimation != nil,
           !overlay.editableArtFrames.contains(where: { $0.id == selectedArtKeyID }) {
            let position = ((time ?? playhead) - overlay.start) / overlay.duration
            selectedArtKeyID = overlay.editableArtFrames.min { abs($0.time - position) < abs($1.time - position) }?.id
        }
    }

    func selectTimelineClip(_ selection: TimelineClipSelection) {
        switch selection {
        case .video(let id): selectClip(id, preservingPlayhead: true)
        case .overlay(let id): selectOverlay(id)
        case .text(let id): selectText(id)
        case .audio(let id): selectAudio(id)
        }
    }

    var hasTimelineSelection: Bool { navigableTimelineSelection != nil || selectedTransition != nil }

    private func selectDisplayedTimelineItem() {
        let time = min(max(0, playhead), max(0, project.duration - 1.0 / 600))
        if let clip = project.clip(at: time) {
            selectedClipID = clip.id
        } else if let overlay = project.overlays.reversed().first(where: { $0.start <= time && time < $0.start + $0.duration }) {
            selectedOverlayID = overlay.id
        } else if let text = project.textClips.first(where: { $0.start <= time && time < $0.end }) {
            selectedTextID = text.id
        } else if let audio = project.audio.first(where: { $0.start <= time && time < $0.start + $0.duration }) {
            selectedAudioID = audio.id
        }
    }

    func nextClip(after id: UUID) -> Clip? {
        guard let index = project.clips.firstIndex(where: { $0.id == id }), index + 1 < project.clips.count else { return nil }
        return project.clips[index + 1]
    }

    func selectBoundary(after id: UUID) {
        guard let next = nextClip(after: id) else { return }
        selectedBoundaryFrom = id
        selectedTextID = nil
        selectedOverlayID = nil
        selectedClipID = nil
        selectedAudioID = nil
        lastEdit = ""
        player.pause()
        let midpoint = project.start(of: next.id) + (selectedTransition?.duration ?? 0) / 2
        if sourceName != nil { playhead = midpoint; rebuild() }
        else { seek(midpoint) }
    }

    func setTransition(_ style: TransitionStyle?) {
        guard let from = selectedBoundaryFrom, let next = nextClip(after: from) else { return }
        let limit = project.maximumTransitionFrames(after: from)
        guard style == nil || limit > 0 else { error = "These clips are too short for a transition."; return }
        lastEdit = ""
        edit("Transition style") { project in
            if let style {
                if let index = project.transitions.firstIndex(where: { $0.from == from }) {
                    project.transitions[index].style = style
                } else {
                    project.transitions.append(ClipTransition(from: from, to: next.id, style: style, durationFrames: min(15, limit)))
                }
            } else { project.transitions.removeAll { $0.from == from } }
        }
    }

    func updateTransition<Value>(_ key: WritableKeyPath<ClipTransition, Value>, _ value: Value, label: String) {
        guard let from = selectedBoundaryFrom else { return }
        edit(label) { project in
            guard let index = project.transitions.firstIndex(where: { $0.from == from }) else { return }
            project.transitions[index][keyPath: key] = value
        }
    }

    func previewBoundary() {
        guard !isBuilding, let from = selectedBoundaryFrom, let next = nextClip(after: from) else { return }
        seek(max(0, project.start(of: next.id) - 0.4))
        player.play()
        isPlaying = true
    }
    var locked: Bool { busy != nil || exportProgress != nil }
    var previewDuration: Double {
        sourceName == nil ? project.duration : (player.currentItem?.duration.seconds.isFinite == true ? player.currentItem!.duration.seconds : 0)
    }

    init(recoveryDirectory: URL? = nil) {
        let support = recoveryDirectory ?? (ProcessInfo.processInfo.arguments.contains("--smoke-test")
            ? NativeSmoke.directory
            : FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("CutRoom"))
        recoveryURL = support.appendingPathComponent("recovery.json")
        do {
            try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
            if recoveryDirectory == nil, !ProcessInfo.processInfo.arguments.contains("--smoke-test"), FileManager.default.fileExists(atPath: recoveryURL.path) {
                let recovery = try JSONDecoder().decode(Recovery.self, from: Data(contentsOf: recoveryURL))
                var recovered = recovery.project
                recovered.simplifyFraming()
                try recovered.validate()
                project = recovered
                projectURL = recovery.savedURL
                dirty = true
                notice = "Recovered unsaved project"
            } else if recoveryDirectory == nil, !ProcessInfo.processInfo.arguments.contains("--smoke-test"), let last = UserDefaults.standard.url(forKey: "lastProject") {
                project = try ProjectStorage.load(from: last)
                projectURL = last
            }
        } catch { self.error = error.localizedDescription }
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 1.0 / 30, preferredTimescale: 600), queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                guard !self.isBuilding, self.player.currentItem != nil else { return }
                let current = self.player.currentTime()
                // While paused the editor owns the exact scrub position, even between
                // player ticks. A pending seek may still report the preceding frame.
                if current.seconds.isFinite, self.isPlaying || self.player.rate != 0 { self.playhead = current.seconds }
                self.isPlaying = self.player.rate != 0
            }
        }
        selectDisplayedTimelineItem()
        if project.duration > 0 { rebuild() }
        Task { await refreshThumbnails() }
    }

    func media(_ id: UUID) -> MediaItem? { project.media.first { $0.id == id } }

    func removeMedia(_ id: UUID) {
        atomicEdit("Remove media") { try $0.removeMedia(id) }
    }

    func openLyrics(for clipID: UUID) {
        guard !locked, project.lyricSources.contains(where: { $0.clipID == clipID }) else { return }
        lyricEditorID = clipID
        if sourceName != nil { rebuild() }
    }

    func setLyrics(_ cues: [LyricCue], for clipID: UUID) {
        lastEdit = ""
        edit("Replace lyrics") { project in
            if let index = project.lyrics.firstIndex(where: { $0.clipID == clipID }) { project.lyrics[index].cues = cues }
            else {
                var track = LyricTrack(clipID: clipID, cues: cues)
                track.position = project.clips.isEmpty ? .center : .bottom
                project.lyrics.append(track)
            }
        }
    }

    func updateLyricTrack<Value>(_ clipID: UUID, _ key: WritableKeyPath<LyricTrack, Value>, _ value: Value) {
        edit("Lyric display") { project in
            guard let index = project.lyrics.firstIndex(where: { $0.clipID == clipID }) else { return }
            project.lyrics[index][keyPath: key] = value
        }
    }

    func updateLyricCue(_ cue: LyricCue, for clipID: UUID) {
        lastEdit = ""
        edit("Edit lyric line") { project in
            guard let track = project.lyrics.firstIndex(where: { $0.clipID == clipID }), let line = project.lyrics[track].cues.firstIndex(where: { $0.id == cue.id }) else { return }
            project.lyrics[track].cues[line] = cue
        }
    }

    func addLyric(at position: Double, for clipID: UUID) {
        guard let source = project.lyricSources.first(where: { $0.clipID == clipID }) else { return }
        let mapping = TimeMapping(sourceIn: source.sourceIn, speed: source.speed, start: source.start,
                                  sourceOut: source.sourceOut, reversed: source.reversed)
        let anchor = mapping.sourceTime(atProjectTime: position)
        var cues = project.lyrics.first(where: { $0.clipID == clipID })?.cues ?? []
        let start: Double
        let end: Double
        if source.reversed {
            end = min(source.sourceOut, max(source.sourceIn + 0.05, anchor))
            let previousBoundary = cues.filter { $0.end <= end }.map(\.end).max() ?? source.sourceIn
            start = max(source.sourceIn, max(previousBoundary, end - 3 * source.speed))
        } else {
            start = min(source.sourceOut - 0.05, max(source.sourceIn, anchor))
            end = min(source.sourceOut, start + 3 * source.speed, cues.filter { $0.start > start }.map(\.start).min() ?? source.sourceOut)
        }
        guard end > start,
              !cues.contains(where: { start < $0.end && end > $0.start }) else {
            error = "There is already a lyric at this position. Edit that line or move the playhead into a gap."
            return
        }
        cues.append(LyricCue(start: start, end: end, text: "New lyric"))
        setLyrics(cues, for: clipID)
    }

    func generateLyrics(for clipID: UUID, language: String) {
        guard !locked, let source = project.lyricSources.first(where: { $0.clipID == clipID }), let item = media(source.mediaID) else { return }
        player.pause()
        isPlaying = false
        busy = "Generating lyrics on this Mac"
        lyricProgress = 0
        lyricTask = Task {
            defer { busy = nil; lyricProgress = nil; lyricTask = nil }
            do {
                let cues = try await lyricTranscriber.transcribe(url: URL(fileURLWithPath: item.path), source: source, language: language) { lyricProgress = $0 }
                try Task.checkCancellation()
                busy = nil
                setLyrics(cues, for: clipID)
                notice = "Generated \(cues.count) lyric lines locally. Review words and timing before exporting."
            } catch is CancellationError { notice = "Lyric generation cancelled; existing lyrics kept." }
            catch { self.error = error.localizedDescription }
        }
    }

    func cancelLyrics() { lyricTask?.cancel(); lyricTranscriber.cancel() }

    func importLyrics(for clipID: UUID) {
        guard !locked, let source = project.lyricSources.first(where: { $0.clipID == clipID }), let media = media(source.mediaID) else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "lrc") ?? .plainText, .plainText]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= 1_000_000 else { throw ProjectError.invalid("Use a lyric file smaller than 1 MB.") }
            setLyrics(try LyricText.parseLRC(String(contentsOf: url, encoding: .utf8), duration: media.duration), for: clipID)
        } catch { self.error = error.localizedDescription }
    }

    func edit(_ label: String, _ operation: (inout Project) -> Void) {
        guard !locked else { return }
        var candidate = project
        operation(&candidate)
        candidate.removeOrphanedTransitions()
        candidate.removeOrphanedLyrics()
        candidate.normalizeFramingLinks()
        candidate.normalizeTextBoundaryLinks()
        candidate.normalizeArtBoundaryLinks()
        guard candidate != project else { return }
        do { try candidate.validate() } catch { self.error = error.localizedDescription; return }
        if lastEdit != label || Date().timeIntervalSince(lastEditTime) > 0.5 {
            undoStack.append(project)
            if undoStack.count > 100 { undoStack.removeFirst() }
        }
        lastEdit = label
        lastEditTime = Date()
        redoStack.removeAll()
        let timingChanged = !project.transitions.isEmpty || !candidate.transitions.isEmpty
        let previous = project
        let oldDuration = previous.duration
        project = candidate
        if timingChanged && abs(project.duration - oldDuration) > 0.001 {
            notice = "Timeline duration changed; music remains at its existing start time."
        }
        changed(from: previous)
    }

    @discardableResult
    func atomicEdit(_ label: String, _ operation: (inout Project) throws -> Void) -> Bool {
        guard !locked else { return false }
        var candidate = project
        do {
            try operation(&candidate)
            candidate.normalizeFramingLinks()
            candidate.normalizeTextBoundaryLinks()
            candidate.normalizeArtBoundaryLinks()
            try candidate.validate()
            lastEdit = ""
            edit(label) { $0 = candidate }
            return project == candidate
        } catch { self.error = error.localizedDescription; return false }
    }

    func updateClip<Value>(_ key: WritableKeyPath<Clip, Value>, _ value: Value, label: String) {
        guard let id = selectedClipID else { return }
        edit(label) { project in
            guard let index = project.clips.firstIndex(where: { $0.id == id }) else { return }
            project.clips[index][keyPath: key] = value
        }
    }

    func updateAudio<Value>(_ key: WritableKeyPath<AudioClip, Value>, _ value: Value, label: String) {
        guard let id = selectedAudioID else { return }
        edit(label) { project in
            guard let index = project.audio.firstIndex(where: { $0.id == id }) else { return }
            project.audio[index][keyPath: key] = value
        }
    }

    func selectOverlay(_ id: UUID) {
        guard let overlay = project.overlays.first(where: { $0.id == id }) else { return }
        setTimelineSelection(.overlay(id))
        if sourceName != nil {
            playhead = overlay.start
            rebuild()
        } else if playhead < overlay.start || playhead >= overlay.start + overlay.duration {
            seek(overlay.start)
        } else if !isPlaying {
            seek(playhead)
        }
    }

    func addOverlay(_ media: MediaItem) {
        guard (media.kind == .video || media.kind == .image), project.duration > 0 else { error = "Add a picture, video or music to the timeline first."; return }
        var overlay = OverlayClip(mediaID: media.id, sourceOut: media.kind == .image ? 5 : media.duration)
        overlay.start = sourceName == nil ? min(playhead, max(0, project.duration - 1.0 / 30)) : 0
        lastEdit = ""
        edit("Add overlay") { $0.overlays.append(overlay) }
        if project.overlays.contains(where: { $0.id == overlay.id }) { selectOverlay(overlay.id) }
    }

    func importArt() {
        guard !locked else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await importArtURL(url) }
    }

    func addArt(_ media: MediaItem) {
        Task { await importArtURL(URL(fileURLWithPath: media.path)) }
    }

    @discardableResult
    func importArtURL(_ url: URL, at requestedTime: Double? = nil) async -> Bool {
        guard !locked else { return false }
        let position = requestedTime ?? insertionPlayhead
        guard position.isFinite else {
            error = "Choose a valid timeline position."
            return false
        }
        guard project.overlays.count < 8 else {
            error = "Use at most eight visual overlay layers, including GIFs and pictures."
            return false
        }
        let start = project.clips.isEmpty ? max(0, position) : min(max(0, position), max(0, project.duration - 1.0 / 30))
        busy = "Importing GIF or picture"
        do {
            let item = try await Task.detached(priority: .userInitiated) {
                guard StillImage.isSupported(url) else {
                    throw ProjectError.invalid("Drop a supported GIF or picture onto the Art track.")
                }
                return try StillImage.isGIF(url) ? GIFAnimation.importMedia(from: url) : StillImage.importMedia(from: url)
            }.value
            let media = project.media.first(where: { URL(fileURLWithPath: $0.path).standardizedFileURL == url.standardizedFileURL }) ?? item
            var overlay = OverlayClip(mediaID: media.id, sourceOut: project.clips.isEmpty ? 5 : min(5, project.duration - start))
            overlay.start = start
            overlay.x = 0.35
            overlay.y = 0.35
            overlay.gifAnimation = GIFAnimation()
            busy = nil
            let inserted = atomicEdit("Add art", { project in
                if !project.media.contains(where: { $0.id == media.id }) { project.media.append(media) }
                project.overlays.append(overlay)
            })
            if inserted { selectOverlay(overlay.id) }
            await refreshThumbnails()
            return inserted
        } catch {
            busy = nil
            self.error = error.localizedDescription
            return false
        }
    }

    func importArtURLs(_ urls: [URL], at position: Double) async {
        for url in urls {
            guard await importArtURL(url, at: position) else { break }
        }
    }

    func updateGIF<Value>(_ key: WritableKeyPath<GIFAnimation, Value>, _ value: Value, label: String) {
        guard let id = selectedOverlayID else { return }
        edit(label) { project in
            guard let index = project.overlays.firstIndex(where: { $0.id == id }),
                  var animation = project.overlays[index].gifAnimation else { return }
            animation[keyPath: key] = value
            project.overlays[index].gifAnimation = animation
        }
    }

    func updateOverlay<Value>(_ key: WritableKeyPath<OverlayClip, Value>, _ value: Value, label: String) {
        guard let id = selectedOverlayID else { return }
        edit(label) { project in
            guard let index = project.overlays.firstIndex(where: { $0.id == id }) else { return }
            project.overlays[index][keyPath: key] = value
        }
    }

    func setOverlayPreset(_ preset: OverlayPreset) {
        guard let id = selectedOverlayID else { return }
        if var overlay = selectedOverlay, overlay.gifAnimation != nil, selectedArtKeyID != nil {
            overlay.apply(preset)
            applyArtPreset(overlay)
            return
        }
        lastEdit = ""
        edit("Overlay preset") { project in
            guard let index = project.overlays.firstIndex(where: { $0.id == id }) else { return }
            project.overlays[index].apply(preset)
        }
    }

    func moveOverlay(_ offset: Int) {
        guard let index = project.overlays.firstIndex(where: { $0.id == selectedOverlayID }), project.overlays.indices.contains(index + offset) else { return }
        lastEdit = ""
        edit("Overlay layer order") { $0.overlays.swapAt(index, index + offset) }
    }

    func undo() {
        guard !locked, let previous = undoStack.popLast() else { return }
        let replaced = project
        redoStack.append(replaced)
        project = previous
        lastEdit = ""
        changed(from: replaced)
    }

    func redo() {
        guard !locked, let next = redoStack.popLast() else { return }
        let replaced = project
        undoStack.append(replaced)
        project = next
        lastEdit = ""
        changed(from: replaced)
    }

    private func changed(from previous: Project) {
        dirty = true
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
        if !project.media.contains(where: { $0.id == selectedMediaID }) { selectedMediaID = nil }
        if !project.clips.contains(where: { $0.id == selectedClipID }) { selectedClipID = nil }
        if !project.audio.contains(where: { $0.id == selectedAudioID }) { selectedAudioID = nil }
        if !project.overlays.contains(where: { $0.id == selectedOverlayID }) { selectedOverlayID = nil }
        if selectedTextID != nil && selectedText == nil { selectedTextID = nil }
        if let clip = selectedText, !clip.editableFrames.contains(where: { $0.id == selectedTextKeyID }) {
            selectedTextKeyID = clip.editableFrames.min { abs($0.time - (playhead - clip.start)) < abs($1.time - (playhead - clip.start)) }?.id
        }
        if let overlay = selectedOverlay, overlay.gifAnimation != nil,
           !overlay.editableArtFrames.contains(where: { $0.id == selectedArtKeyID }) {
            selectedArtKeyID = overlay.editableArtFrames.min {
                abs($0.time - (playhead - overlay.start) / overlay.duration) < abs($1.time - (playhead - overlay.start) / overlay.duration)
            }?.id
        }
        if framingClip == nil { showFramingEditor = false; selectedFramingID = nil }
        if let from = selectedBoundaryFrom, nextClip(after: from) == nil { selectedBoundaryFrom = nil }
        do {
            try JSONEncoder().encode(Recovery(project: project, savedURL: projectURL)).write(to: recoveryURL, options: .atomic)
        } catch { self.error = "Recovery save failed: \(error.localizedDescription)" }
        if sourceName == nil, previewError == nil, previous.hasSamePlaybackBase(as: project) { return }
        rebuild()
    }

    func selectClip(_ id: UUID, preservingPlayhead: Bool = false) {
        let start = project.start(of: id)
        let position: Double
        if preservingPlayhead, sourceName == nil,
           let item = project.schedule.first(where: { $0.clip.id == id }),
           playhead >= item.start, playhead <= item.end {
            position = playhead
        } else {
            position = start
        }
        setTimelineSelection(.video(id))
        if sourceName != nil {
            playhead = position
            rebuild()
        } else { seek(position) }
    }

    func selectAdjacentClip(_ direction: FramingLinkDirection) -> Bool {
        guard let id = selectedClipID,
              let neighbor = project.framingNeighbor(clipID: id, direction: direction) else { return false }
        selectClip(neighbor.id)
        return true
    }

    var navigableTimelineSelection: TimelineClipSelection? {
        if let clip = selectedClip { return .video(clip.id) }
        if let overlay = selectedOverlay { return .overlay(overlay.id) }
        if let text = selectedText { return .text(text.id) }
        if let audio = selectedAudio { return .audio(audio.id) }
        return nil
    }

    var timelineNavigationRows: [[TimelineNavigationItem]] {
        let video = project.schedule.map {
            TimelineNavigationItem(selection: .video($0.clip.id), start: $0.start, end: $0.end)
        }
        let overlays = project.overlayTimelineRows.map { row in
            row.map { TimelineNavigationItem(selection: .overlay($0.id), start: $0.start, end: $0.start + $0.duration) }
        }
        let text = TextClip.timelineRows(project.textClips).map { row in
            row.map { TimelineNavigationItem(selection: .text($0.id), start: $0.start, end: $0.end) }
        }
        let audio = AudioClip.timelineRows(project.audio).map { row in
            row.map { TimelineNavigationItem(selection: .audio($0.id), start: $0.start, end: $0.start + $0.duration) }
        }
        return ([video] + overlays + text + audio).filter { !$0.isEmpty }
    }

    func selectTimelineItem(_ item: TimelineNavigationItem, at time: Double) {
        let position = min(item.end, max(item.start, time))
        switch item.selection {
        case .video(let id):
            selectClip(id)
            seek(position)
        case .overlay(let id):
            selectOverlay(id)
            if sourceName != nil { playhead = position; rebuild() } else { seek(position) }
        case .text(let id):
            selectText(id, at: position)
        case .audio(let id):
            selectAudio(id)
            if sourceName != nil { playhead = position; rebuild() } else { seek(position) }
        }
    }

    func selectAdjacentTimelineClip(_ direction: FramingLinkDirection, atEnd: Bool) -> Bool {
        guard let selection = navigableTimelineSelection,
              let row = timelineNavigationRows.first(where: { $0.contains { $0.selection == selection } }),
              let index = row.firstIndex(where: { $0.selection == selection }) else { return false }
        let nextIndex = index + (direction == .previous ? -1 : 1)
        guard row.indices.contains(nextIndex) else { return false }
        let neighbor = row[nextIndex]
        selectTimelineItem(neighbor, at: atEnd ? neighbor.end : neighbor.start)
        return true
    }

    func selectAudio(_ id: UUID) {
        guard let clip = project.audio.first(where: { $0.id == id }) else { return }
        setTimelineSelection(.audio(id))
        if sourceName != nil {
            playhead = clip.start
            rebuild()
        } else if playhead < clip.start || playhead >= clip.start + clip.duration {
            seek(clip.start)
        } else if !isPlaying {
            seek(playhead)
        }
    }

    @discardableResult
    func add(_ media: MediaItem, at time: Double? = nil) -> Bool {
        guard !locked else { return false }
        guard time?.isFinite != false else { error = "Choose a valid timeline position."; return false }
        if media.kind == .richText { return addRichText(media, at: time ?? insertionPlayhead) }
        if media.kind != .audio {
            let end = project.schedule.last?.end ?? 0
            return insertVisual(media, sourceIn: 0, sourceOut: media.kind == .image ? 5 : media.duration,
                                at: min(max(0, time ?? insertionPlayhead), end), label: media.kind == .image ? "Add picture" : "Add video")
        } else {
            var clip = AudioClip(mediaID: media.id, sourceOut: media.duration)
            clip.start = min(max(0, time ?? (sourceName == nil ? playhead : 0)), project.duration)
            lastEdit = ""
            edit("Add audio") { $0.audio.append(clip) }
            guard project.audio.contains(where: { $0.id == clip.id }) else { return false }
            selectAudio(clip.id)
        }
        return true
    }

    @discardableResult
    func addAsAudio(_ media: MediaItem, at time: Double? = nil) -> Task<Bool, Never>? {
        guard !locked, self.media(media.id) == media else { return nil }
        guard media.kind == .video || media.kind == .audio else { error = "Choose video or audio media."; return nil }
        let position = time ?? (sourceName == nil ? playhead : 0)
        guard position.isFinite else { error = "Choose a valid audio start time."; return nil }
        let generation = projectGeneration
        return Task {
            do {
                let asset = AVURLAsset(url: URL(fileURLWithPath: media.path))
                guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
                    throw ProjectError.invalid("No audio track in \(media.name). Choose media that contains audio.")
                }
                let available = CMTimeRangeGetIntersection(
                    CMTimeRange(start: .zero, duration: CMTime(seconds: media.duration, preferredTimescale: 600)),
                    otherRange: try await track.load(.timeRange))
                guard available.duration.seconds.isFinite, available.duration.seconds > 0 else {
                    throw ProjectError.invalid("No usable audio track in \(media.name).")
                }
                try Task.checkCancellation()
                guard generation == projectGeneration, !locked, self.media(media.id) == media else { return false }
                var clip = AudioClip(mediaID: media.id, sourceOut: media.duration)
                clip.start = min(max(0, position), project.duration)
                lastEdit = ""
                edit("Add as audio") { $0.audio.append(clip) }
                guard project.audio.contains(where: { $0.id == clip.id }) else { return false }
                selectAudio(clip.id)
                return true
            } catch is CancellationError { return false }
            catch {
                if generation == projectGeneration, self.media(media.id) == media {
                    self.error = error.localizedDescription
                }
                return false
            }
        }
    }

    @discardableResult
    func insertVideoRange(_ media: MediaItem, sourceIn: Double, sourceOut: Double, at time: Double) -> Bool {
        guard !locked else { return false }
        guard sourceName == nil else {
            error = "Return to the timeline before inserting a video range."
            return false
        }
        return insertVisual(media, sourceIn: sourceIn, sourceOut: sourceOut, at: time, label: "Insert video range")
    }

    private func insertionPlacement(at time: Double, name: String) throws -> VideoInsertionPlacement? {
        guard try project.videoInsertionNeedsChoice(at: time) else { return .split }
        player.pause()
        isPlaying = false
        return chooseVideoInsertionPlacement(name)
    }

    private func insertVisual(_ media: MediaItem, sourceIn: Double, sourceOut: Double, at time: Double, label: String) -> Bool {
        do {
            guard let placement = try insertionPlacement(at: time, name: media.name) else { return false }
            var candidate = project
            let id = try candidate.insertVideoRange(mediaID: media.id, sourceIn: sourceIn, sourceOut: sourceOut, at: time, placement: placement)
            lastEdit = ""
            edit(label) { $0 = candidate }
            guard project.clips.contains(where: { $0.id == id }) else { return false }
            selectedTextID = nil
            selectedClipID = id
            selectedAudioID = nil
            selectedOverlayID = nil
            selectedBoundaryFrom = nil
            playhead = project.start(of: id)
            notice = "Video inserted; existing music and overlays keep their absolute start times."
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    @discardableResult
    func setVolumePoint(_ id: UUID? = nil, time: Double, gain: Double) -> UUID? {
        guard let clip = selectedEnvelope, time.isFinite, gain.isFinite, clip.duration >= 1.0 / 600 else { return nil }
        var points = clip.volumePoints ?? []
        if points.isEmpty {
            points = [VolumePoint(time: clip.sourceIn, gain: 1), VolumePoint(time: clip.sourceOut, gain: 1)]
        }
        var position = min(clip.sourceOut, max(clip.sourceIn, (time * 600).rounded() / 600))
        let target = id ?? points.first(where: { abs($0.time - position) < 1.0 / 600 })?.id
        if let target, let original = points.first(where: { $0.id == target }) {
            let lower = points.filter { $0.time < original.time }.map(\.time).max().map { $0 + 1.0 / 600 } ?? clip.sourceIn
            let upper = points.filter { $0.time > original.time }.map(\.time).min().map { $0 - 1.0 / 600 } ?? clip.sourceOut
            position = min(upper, max(lower, position))
        }
        let pointID: UUID
        if let target, let index = points.firstIndex(where: { $0.id == target }) {
            points[index].time = position
            points[index].gain = min(2, max(0, gain))
            pointID = target
        } else {
            let point = VolumePoint(time: position, gain: min(2, max(0, gain)))
            points.append(point)
            pointID = point.id
        }
        if id == nil { lastEdit = "" }
        updateEnvelopePoints(points.sorted { $0.time < $1.time }, label: id == nil ? "Add volume point" : "Adjust volume point")
        return selectedEnvelope?.volumePoints?.contains(where: { $0.id == pointID }) == true ? pointID : nil
    }

    var selectedEnvelope: AudioClip? { selectedAudio ?? selectedClip?.audioEnvelope ?? selectedOverlay?.clip.audioEnvelope }

    func beginVolumeGesture() { lastEdit = "" }

    func setVolumeEnvelope(_ points: [VolumePoint]) {
        beginVolumeGesture()
        updateEnvelopePoints(points, label: "Shift volume envelope")
    }

    func setSelectedVolume(_ value: Double) {
        if selectedAudio != nil { updateAudio(\.volume, value, label: "Audio volume") }
        else if selectedOverlay != nil { updateOverlay(\.clip.volume, value, label: "Overlay volume") }
        else { updateClip(\.volume, value, label: "Volume") }
    }

    private func updateEnvelopePoints(_ points: [VolumePoint]?, label: String) {
        if selectedAudio != nil { updateAudio(\.volumePoints, points, label: label) }
        else if selectedOverlay != nil { updateOverlay(\.clip.volumePoints, points, label: label) }
        else { updateClip(\.volumePoints, points, label: label) }
    }

    func removeVolumePoint(_ id: UUID) {
        lastEdit = ""
        updateEnvelopePoints(selectedEnvelope?.volumePoints?.filter { $0.id != id }, label: "Remove volume point")
    }

    func clearVolumePoints() {
        lastEdit = ""
        updateEnvelopePoints(nil, label: "Reset volume envelope")
    }

    func split() {
        guard sourceName == nil else { return }
        if let id = selectedTextID { splitText(id, at: playhead); return }
        var candidate = project
        do {
            if let overlay = selectedOverlay {
                try candidate.splitOverlay(overlay.id, at: playhead)
            }
            else if let selectedAudioID { try candidate.splitAudio(selectedAudioID, at: playhead) }
            else { try candidate.split(at: playhead) }
            lastEdit = ""
            edit("Split") { $0 = candidate }
            if selectedAudioID == nil && selectedOverlayID == nil { selectedClipID = project.clip(at: playhead)?.id }
            selectedBoundaryFrom = nil
        } catch { self.error = error.localizedDescription }
    }

    func deleteSelection() {
        if let from = selectedBoundaryFrom {
            guard selectedTransition != nil, let next = nextClip(after: from) else { return }
            setTransition(nil)
            if selectedTransition == nil { selectClip(next.id) }
            return
        }
        guard let selection = navigableTimelineSelection else { return }
        deleteTimelineClip(selection)
    }

    func deleteTimelineClip(_ selection: TimelineClipSelection) {
        lastEdit = ""
        edit("Delete") { project in
            switch selection {
            case .video(let id): project.clips.removeAll { $0.id == id }
            case .overlay(let id): project.overlays.removeAll { $0.id == id }
            case .text(let id): project.textClips.removeAll { $0.id == id }
            case .audio(let id): project.audio.removeAll { $0.id == id }
            }
        }
    }

    func duplicate() {
        if let id = selectedTextID {
            duplicateText(id)
        } else if let overlay = selectedOverlay {
            var copy = overlay
            copy.clip = overlay.clip.independentFramingCopy()
            copy.clip.id = UUID()
            copy.linkedNextArtID = nil
            lastEdit = ""
            edit("Duplicate overlay") { $0.overlays.append(copy); $0.copyLyrics(from: overlay.id, to: copy.id) }
            if project.overlays.contains(where: { $0.id == copy.id }) { selectOverlay(copy.id) }
        } else if let clip = selectedClip, let index = project.clips.firstIndex(where: { $0.id == clip.id }) {
            var copy = clip.independentFramingCopy()
            copy.id = UUID()
            lastEdit = ""
            edit("Duplicate") { $0.clips.insert(copy, at: index + 1); $0.copyLyrics(from: clip.id, to: copy.id) }
            selectedClipID = copy.id
        } else if let audio = selectedAudio {
            var copy = audio
            copy.id = UUID()
            copy.start += copy.duration
            edit("Duplicate audio") { $0.audio.append(copy); $0.copyLyrics(from: audio.id, to: copy.id) }
            selectedAudioID = copy.id
        }
    }

    func moveSelection(_ offset: Int) {
        guard let index = project.clips.firstIndex(where: { $0.id == selectedClipID }), project.clips.indices.contains(index + offset) else { return }
        edit("Reorder") { $0.clips.swapAt(index, index + offset) }
    }

    func move(_ source: UUID, before destination: UUID) {
        guard source != destination else { return }
        edit("Reorder") { project in
            guard let sourceIndex = project.clips.firstIndex(where: { $0.id == source }) else { return }
            let clip = project.clips.remove(at: sourceIndex)
            guard let destinationIndex = project.clips.firstIndex(where: { $0.id == destination }) else { return }
            project.clips.insert(clip, at: destinationIndex)
        }
    }

    func rebuild(reload: Bool = false) {
        if sourceName != nil {
            selectedMediaID = nil
            playhead = min(max(0, playhead), project.duration)
            if navigableTimelineSelection == nil && selectedBoundaryFrom == nil {
                selectDisplayedTimelineItem()
            }
        }
        if !reload, isBuilding, sourceName == nil, pendingPreview?.canReusePreview(for: project, includeTextLayers: false) == true { return }
        if !reload, previewError == nil, !isBuilding, sourceName == nil, let item = player.currentItem,
           item === readyItem, item.status == .readyToPlay, let previewBundle {
            do {
                if let mix = try previewBundle.updatedAudioMix(for: project) {
                    item.audioMix = mix
                    return
                }
            } catch { self.error = error.localizedDescription; return }
        }
        let generation = beginPreview(source: nil)
        guard project.duration > 0 else {
            itemObserver = nil
            player.replaceCurrentItem(with: nil)
            readyItem = nil
            previewBundle = nil
            finishPreview()
            playhead = 0
            return
        }
        let snapshot = project
        pendingPreview = snapshot
        previewTask = Task {
            do {
                try await Task.sleep(for: .milliseconds(150))
                let bundle = try await CompositionBuilder.build(snapshot, includeTextLayers: false)
                try checkPreview(generation)
                if let id = selectedOverlayID { bundle.setOverlayPosePreview(artPreviewPose, for: id) }
                let item = bundle.playerItem()
                try await installPreview(item, generation: generation, duration: snapshot.duration)
                // Mix-only edits during assembly/readiness do not invalidate the video build.
                guard let mix = try bundle.updatedAudioMix(for: project) else { throw ProjectError.invalid("Preview changed during preparation. Reload Preview to retry.") }
                item.audioMix = mix
                previewBundle = bundle
                finishPreview()
                refreshArtPosePreview()
            } catch is CancellationError {
            } catch { failPreview(error, generation: generation) }
        }
    }

    private func beginPreview(source: String?) -> UUID {
        previewTask?.cancel()
        pendingPreview = nil
        previewGeneration = UUID()
        player.currentItem?.cancelPendingSeeks()
        player.pause()
        isPlaying = false
        sourceName = source
        isBuilding = true
        return previewGeneration
    }

    private func checkPreview(_ generation: UUID) throws {
        try Task.checkCancellation()
        guard generation == previewGeneration else { throw CancellationError() }
    }

    @MainActor
    private final class SeekCompletion {
        var finished: Bool?
    }

    private func installPreview(_ item: AVPlayerItem, generation: UUID, duration: Double) async throws {
        try checkPreview(generation)
        setPlayerItem(item, generation: generation)
        let deadline = Date().addingTimeInterval(15)
        while item.status != .readyToPlay {
            try checkPreview(generation)
            if item.status == .failed { throw item.error ?? ProjectError.invalid("Preview failed.") }
            guard Date() < deadline else { throw ProjectError.invalid("Preview readiness timed out. Use Reload Preview or return to Timeline to retry.") }
            try await Task.sleep(for: .milliseconds(20))
        }
        while true {
            try checkPreview(generation)
            let revision = seekRevision
            let logicalPosition = min(max(0, playhead), max(0, duration))
            let presentationTime = sourceName == nil ? previewPresentationTime : logicalPosition
            let lastPosition = max(0, duration - (sourceName == nil ? 1.0 / 600 : 1.0 / 30))
            let position = min(max(0, presentationTime), lastPosition)
            let completion = SeekCompletion()
            item.seek(to: previewTime(position), toleranceBefore: .zero, toleranceAfter: .zero) { finished in
                Task { @MainActor in completion.finished = finished }
            }
            while completion.finished == nil {
                try checkPreview(generation)
                if item.status == .failed { throw item.error ?? ProjectError.invalid("Preview failed.") }
                guard Date() < deadline else { throw ProjectError.invalid("Preview seek timed out. Use Reload Preview or return to Timeline to retry.") }
                try await Task.sleep(for: .milliseconds(20))
            }
            try checkPreview(generation)
            guard player.currentItem === item else { throw CancellationError() }
            guard completion.finished == true else { throw ProjectError.invalid("Preview seek was interrupted. Use Reload Preview or return to Timeline to retry.") }
            if revision != seekRevision { continue }
            guard item.status == .readyToPlay else { throw item.error ?? ProjectError.invalid("Preview is no longer ready. Reload Preview to retry.") }
            playhead = sourceName == nil ? logicalPosition : position
            return
        }
    }

    private func finishPreview() {
        pendingPreview = nil
        readyItem = player.currentItem
        readySourceName = sourceName
        readyMediaID = selectedMediaID
        readyProjectGeneration = projectGeneration
        readyTimelineProject = sourceName == nil ? project : nil
        if error == previewError { error = nil }
        previewError = nil
        isBuilding = false
        previewTask = nil
    }

    private func failPreview(_ failure: Error, generation: UUID) {
        guard !Task.isCancelled, generation == previewGeneration else { return }
        pendingPreview = nil
        player.currentItem?.cancelPendingSeeks()
        previewError = failure.localizedDescription
        error = previewError
        isBuilding = false
        previewTask = nil
        // Keep the last usable picture if a replacement fails, without hiding the error.
        if readyProjectGeneration == projectGeneration, let readyItem, readyItem.status == .readyToPlay {
            sourceName = readySourceName
            let position = readyItem.currentTime().seconds
            if position.isFinite { playhead = position }
            clearTimelineSelection()
            if readySourceName == nil {
                selectedMediaID = nil
                if readyTimelineProject?.hasSamePlaybackBase(as: project) == true {
                    selectDisplayedTimelineItem()
                }
            } else {
                selectedMediaID = project.media.contains(where: { $0.id == readyMediaID }) ? readyMediaID : nil
            }
            setPlayerItem(readyItem, generation: generation)
        } else {
            selectedMediaID = nil
            clearTimelineSelection()
        }
    }

    private func setPlayerItem(_ item: AVPlayerItem, generation: UUID) {
        itemObserver = nil
        if player.currentItem !== item { player.replaceCurrentItem(with: item) }
        itemObserver = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            Task { @MainActor in
                guard let self, self.previewGeneration == generation, self.player.currentItem === item,
                      item.status == .failed else { return }
                self.previewError = item.error?.localizedDescription ?? "Preview failed. Use Reload Preview or return to Timeline to retry."
                self.error = self.previewError
            }
        }
    }

    func preview(_ item: MediaItem) {
        guard !locked else { return }
        if item.kind == .richText { openRichTextMedia(item); return }
        if sourceName == nil { timelinePlayheadBeforeSource = playhead }
        clearTimelineSelection()
        selectedMediaID = project.media.contains(where: { $0.id == item.id }) ? item.id : nil
        let generation = beginPreview(source: item.name)
        playhead = 0
        previewTask = Task {
            do {
                let playerItem: AVPlayerItem
                if item.kind == .image {
                    var source = Project()
                    source.media = [item]
                    source.clips = [Clip(mediaID: item.id, sourceOut: 5)]
                    playerItem = try await CompositionBuilder.build(source).playerItem()
                } else {
                    playerItem = AVPlayerItem(url: URL(fileURLWithPath: item.path))
                }
                try await installPreview(playerItem, generation: generation, duration: item.duration)
                previewBundle = nil
                finishPreview()
            } catch is CancellationError {
            } catch { failPreview(error, generation: generation) }
        }
    }

    func seekTimeline(_ seconds: Double) {
        guard !locked, seconds.isFinite, project.duration > 0 else { return }
        if sourceName != nil {
            playhead = min(project.duration, max(0, seconds))
            rebuild()
        } else {
            seek(seconds)
        }
    }

    func seek(_ seconds: Double) {
        guard seconds.isFinite else { return }
        if inspectingTextFrame { inspectingTextFrame = false }
        stopInspectingArtFrame()
        let position = max(0, min(seconds, previewDuration))
        playhead = position
        seekRevision += 1
        guard !isBuilding else { return }
        player.seek(to: previewTime(previewPresentationTime), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func togglePlayback() {
        guard !isBuilding, player.currentItem?.status == .readyToPlay else { return }
        if inspectingTextFrame { inspectingTextFrame = false }
        stopInspectingArtFrame()
        if player.rate != 0 { player.pause(); isPlaying = false }
        else {
            if playhead >= previewDuration - 0.04 { seek(0) }
            else if previewPresentationTime != playhead {
                seekRevision += 1
                player.seek(to: previewTime(playhead), toleranceBefore: .zero, toleranceAfter: .zero)
            }
            player.play()
            isPlaying = true
        }
    }

    func importMedia() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie, .audio, .image, .rtf]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK else { return }
        Task { await importURLs(panel.urls) }
    }

    func importAndInsertMedia() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie, .audio, .image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await importAndInsertURL(url) }
    }

    func importAndInsertAudio() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await importAndInsertURL(url) }
    }

    func importAndInsertURLs(_ urls: [URL], at position: Double) async {
        var nextPosition = position
        for url in urls {
            guard await importAndInsertURL(url, at: nextPosition) else { break }
            if let clip = selectedClip {
                nextPosition = project.start(of: clip.id) + clip.duration
            }
        }
    }

    @discardableResult
    func importAndInsertURL(_ url: URL, at requestedTime: Double? = nil) async -> Bool {
        guard !locked else { return false }
        guard requestedTime?.isFinite != false else { error = "Choose a valid timeline position."; return false }
        let capturedPlayhead = insertionPlayhead
        busy = "Importing and inserting media"
        do {
            let normalizedPath = url.standardizedFileURL.path
            let item: MediaItem
            if let existing = project.media.first(where: { URL(fileURLWithPath: $0.path).standardizedFileURL.path == normalizedPath }) {
                item = existing
            } else {
                item = try await loadMediaItem(from: url)
            }
            guard item.kind != .richText else {
                throw ProjectError.invalid("Import RTF into Media, then add it to the Text timeline.")
            }
            if item.kind == .audio {
                let asset = AVURLAsset(url: URL(fileURLWithPath: item.path))
                guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
                    throw ProjectError.invalid("No audio track in \(item.name). Choose media that contains audio.")
                }
                let available = CMTimeRangeGetIntersection(
                    CMTimeRange(start: .zero, duration: CMTime(seconds: item.duration, preferredTimescale: 600)),
                    otherRange: try await track.load(.timeRange))
                guard available.duration.seconds.isFinite, available.duration.seconds > 0 else {
                    throw ProjectError.invalid("No usable audio track in \(item.name).")
                }
            }

            let placement: VideoInsertionPlacement
            let visualEnd = project.schedule.last?.end ?? 0
            let requestedPosition = requestedTime ?? capturedPlayhead
            let position = min(max(0, requestedPosition), visualEnd)
            if item.kind != .audio {
                busy = nil
                guard let choice = try insertionPlacement(at: position, name: item.name) else { return false }
                placement = choice
            } else {
                placement = .split
            }
            var candidate = project
            if !candidate.media.contains(where: { $0.id == item.id }) { candidate.media.append(item) }
            let audioID: UUID?
            let clipID: UUID?
            if item.kind == .audio {
                var clip = AudioClip(mediaID: item.id, sourceOut: item.duration)
                let position = requestedTime ?? (sourceName == nil ? playhead : 0)
                clip.start = min(max(0, position), project.duration)
                candidate.audio.append(clip)
                audioID = clip.id
                clipID = nil
            } else {
                clipID = try candidate.insertVideoRange(mediaID: item.id, sourceIn: 0, sourceOut: item.duration, at: position, placement: placement)
                audioID = nil
            }

            busy = nil
            lastEdit = ""
            edit("Import and insert media") { $0 = candidate }
            if let audioID, project.audio.contains(where: { $0.id == audioID }) {
                selectAudio(audioID)
            } else if let clipID, project.clips.contains(where: { $0.id == clipID }) {
                selectedTextID = nil
                selectedOverlayID = nil
                selectedBoundaryFrom = nil
                selectedClipID = clipID
                selectedAudioID = nil
                playhead = project.start(of: clipID)
            } else {
                return false
            }
            await refreshThumbnails()
            return true
        } catch {
            busy = nil
            self.error = error.localizedDescription
            return false
        }
    }

    func importURLs(_ urls: [URL]) async {
        guard !locked else { return }
        busy = "Importing media"
        var imported: [MediaItem] = []
        var failures: [String] = []
        for url in urls {
            do { imported.append(try await loadMediaItem(from: url)) }
            catch { failures.append("\(url.lastPathComponent): \(error.localizedDescription)") }
        }
        busy = nil
        if !imported.isEmpty { edit("Import") { $0.media.append(contentsOf: imported) } }
        if !failures.isEmpty { error = failures.joined(separator: "\n") }
        await refreshThumbnails()
    }

    private func loadMediaItem(from url: URL) async throws -> MediaItem {
        if url.pathExtension.lowercased() == "rtf" {
            _ = try RichTextDocument.load(from: url)
            return MediaItem(name: url.deletingPathExtension().lastPathComponent, path: url.path, duration: 3, kind: .richText)
        }
        if UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true {
            _ = try await Task.detached(priority: .userInitiated) { try StillImage.load(from: url, maximumDimension: 512) }.value
            return MediaItem(name: url.deletingPathExtension().lastPathComponent, path: url.path, duration: 5, kind: .image)
        }
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        let videos = try await asset.loadTracks(withMediaType: .video)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        guard duration.isFinite, duration > 0, !videos.isEmpty || !audio.isEmpty,
              try await asset.load(.isPlayable) else { throw ProjectError.invalid("Unsupported or empty media") }
        return MediaItem(name: url.deletingPathExtension().lastPathComponent, path: url.path,
                         duration: duration, kind: videos.isEmpty ? .audio : .video)
    }

    func refreshThumbnails() async {
        for item in project.media where (item.kind == .image || item.kind == .video) && thumbnails[item.id] == nil {
            if item.kind == .image {
                if let cg = try? await Task.detached(priority: .userInitiated, operation: { try StillImage.load(from: URL(fileURLWithPath: item.path), maximumDimension: 512) }).value {
                    thumbnails[item.id] = NSImage(cgImage: cg, size: .zero)
                }

                continue
            }
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: item.path)))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 480, height: 270)
            if let result = try? await generator.image(at: CMTime(seconds: min(0.5, item.duration / 2), preferredTimescale: 600)) {
                thumbnails[item.id] = NSImage(cgImage: result.image, size: .zero)
            }
        }
    }

    func saveRichText(_ data: Data, name: String, target: RichTextSession.Target) throws {
        let content = try RichTextDocument.read(data)
        switch target {
        case .clip(let id):
            guard atomicEdit("Edit rich text", { project in
                guard let index = project.textClips.firstIndex(where: { $0.id == id }) else {
                    throw ProjectError.invalid("The text clip no longer exists.")
                }
                project.textClips[index].richText = data
                project.textClips[index].text = content.string
            }) else { throw ProjectError.invalid(error ?? "Cannot update the text clip.") }
        case .new, .media:
            let url = recoveryURL.deletingLastPathComponent().appendingPathComponent("RichText-\(UUID().uuidString).rtf")
            try data.write(to: url, options: .atomic)
            let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let item = MediaItem(name: title.isEmpty ? "Rich Text" : title, path: url.path, duration: 3, kind: .richText)
            let saved = atomicEdit("Save rich text") { project in
                switch target {
                case .new: project.media.append(item)
                case .media(let id):
                    guard let index = project.media.firstIndex(where: { $0.id == id && $0.kind == .richText }) else {
                        throw ProjectError.invalid("The rich-text media no longer exists.")
                    }
                    project.media[index].path = url.path
                    project.media[index].name = item.name
                case .clip: break
                }
            }
            if !saved {
                try FileManager.default.removeItem(at: url)
                throw ProjectError.invalid(error ?? "Cannot save rich text to Media.")
            }
        }
    }

    func createDemo() {
        guard !locked else { return }
        busy = "Creating original sample"
        Task {
            do {
                let url = recoveryURL.deletingLastPathComponent().appendingPathComponent("Landscape-\(UUID().uuidString).mov")
                try await DemoMedia.create(at: url)
                busy = nil
                await importURLs([url])
                if let item = project.media.last, item.path == url.path, add(item), let clip = selectedClip {
                    var title = TextClip(start: project.start(of: clip.id), duration: clip.duration)
                    title.text = "FIRST LIGHT"
                    title.resetAppearance()
                    title.keyframes = [
                        TextKeyframe(time: 0, pose: TextPose(y: 0.85)),
                        TextKeyframe(time: title.duration, pose: TextPose(y: 0.85))
                    ]
                    title.clipAnimation = .noEffects
                    edit("Sample title") { $0.textClips.append(title) }
                    edit("Sample name") { $0.name = "First light" }
                }
            } catch { self.error = error.localizedDescription; busy = nil }
        }
    }

    @discardableResult
    func save(asNew: Bool = false, to requestedURL: URL? = nil) async -> Bool {
        guard !locked else { return false }
        var destination = requestedURL ?? (asNew ? nil : projectURL)
        if destination == nil {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.cutroomProject]
            panel.nameFieldStringValue = project.name + ".cutroom"
            panel.canCreateDirectories = true
            guard panel.runModal() == .OK, let url = panel.url else { return false }
            destination = url.pathExtension == "cutroom" ? url : url.appendingPathExtension("cutroom")
        }
        guard let destination else { return false }
        busy = "Saving project and media"
        player.pause()
        let snapshot = project
        do {
            let loaded = try await Task.detached {
                try ProjectStorage.save(snapshot, to: destination)
                return try ProjectStorage.load(from: destination)
            }.value
            // Replacing a package deletes removed media copies, so older history entries
            // referring to those copies cannot be safely restored after saving.
            let savedIDs = Set(snapshot.media.map(\.id))
            let packageRoot = destination.resolvingSymlinksInPath().standardizedFileURL.path + "/"
            func referencesRemovedPackageMedia(_ state: Project) -> Bool {
                state.media.contains { item in
                    !savedIDs.contains(item.id) && URL(fileURLWithPath: item.path).resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(packageRoot)
                }
            }
            if undoStack.contains(where: referencesRemovedPackageMedia) || redoStack.contains(where: referencesRemovedPackageMedia) {
                undoStack.removeAll()
                redoStack.removeAll()
                canUndo = false
                canRedo = false
            }
            project = loaded
            projectURL = destination
            if !ProcessInfo.processInfo.arguments.contains("--smoke-test") { UserDefaults.standard.set(destination, forKey: "lastProject") }
            dirty = false
            try? FileManager.default.removeItem(at: recoveryURL)
            notice = "Project saved"
            busy = nil
            rebuild()
            return true
        } catch { self.error = error.localizedDescription; busy = nil; return false }
    }

    func confirmDiscard() async -> Bool {
        guard !locked else { return false }
        guard dirty else { return true }
        let alert = NSAlert()
        alert.messageText = "Save changes to \"\(project.name)\"?"
        alert.informativeText = "Save a portable project with its media before continuing."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Discard")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return await save()
        case .alertSecondButtonReturn:
            try? FileManager.default.removeItem(at: recoveryURL)
            dirty = false
            return true
        default: return false
        }
    }

    func newProject() {
        Task {
            guard await confirmDiscard() else { return }
            reset(Project(), url: nil)
            UserDefaults.standard.removeObject(forKey: "lastProject")
        }
    }

    func openProject() {
        Task {
            guard await confirmDiscard() else { return }
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.cutroomProject]
            panel.canChooseDirectories = true
            panel.treatsFilePackagesAsDirectories = false
            guard panel.runModal() == .OK, let url = panel.url else { return }
            do {
                try await loadProject(from: url)
            } catch { self.error = error.localizedDescription }
        }
    }

    func reset(_ value: Project, url: URL?) {
        applyToAllFrames = [:]
        selectedMediaID = nil
        selectedTextID = nil
        projectGeneration = UUID()
        lyricEditorID = nil
        showFramingEditor = false
        selectedFramingID = nil
        selectedBoundaryFrom = nil
        selectedOverlayID = nil
        project = value
        projectURL = url
        selectedClipID = nil
        selectedAudioID = nil
        undoStack = []
        redoStack = []
        canUndo = false
        canRedo = false
        dirty = false
        thumbnails = [:]
        playhead = 0
        timelinePlayheadBeforeSource = 0
        notice = nil
        selectDisplayedTimelineItem()
        rebuild()
    }

    func loadProject(from url: URL) async throws {
        reset(try ProjectStorage.load(from: url), url: url)
        if !ProcessInfo.processInfo.arguments.contains("--smoke-test") { UserDefaults.standard.set(url, forKey: "lastProject") }
        await refreshThumbnails()
    }

    func exportMovie() {
        guard !locked, project.duration > 0 else { return }
        guard lyricEditorID == nil else { return }
        showExportSettings = true
    }

    func chooseExportDestination() {
        guard !locked else { return }
        do { try exportSettings.validate() } catch { self.error = error.localizedDescription; return }
        let settings = exportSettings
        showExportSettings = false
        let panel = NSSavePanel()
        switch settings.format {
        case .mp4, .hevc: panel.allowedContentTypes = [.mpeg4Movie]
        case .mov, .proRes: panel.allowedContentTypes = [.quickTimeMovie]
        case .gif: panel.allowedContentTypes = [.gif]
        }
        panel.nameFieldStringValue = project.name + "." + settings.format.fileExtension
        panel.begin { [weak self] response in
            guard response == .OK, let destination = panel.url else { return }
            Task { @MainActor in self?.startExport(to: destination, settings: settings) }
        }
    }

    func startExport(to destination: URL, settings: ExportSettings, reveal: Bool = true) {
        guard !locked, project.duration > 0 else { return }
        do { try settings.validate() } catch { self.error = error.localizedDescription; return }
        player.pause()
        isPlaying = false
        exportProgress = 0
        let snapshot = project
        exportTask = Task {
            let temporary = destination.deletingLastPathComponent().appendingPathComponent(".cutroom-export-\(UUID().uuidString).\(settings.format.fileExtension)")
            defer { try? FileManager.default.removeItem(at: temporary); exportProgress = nil; exportTask = nil }
            do {
                let bundle = try await CompositionBuilder.build(snapshot, exportSettings: settings)
                try Task.checkCancellation()
                try await MovieExporter().write(bundle, to: temporary, settings: settings) { progress in
                    await MainActor.run { self.exportProgress = progress }
                }
                try Task.checkCancellation()
                if FileManager.default.fileExists(atPath: destination.path) {
                    _ = try FileManager.default.replaceItemAt(destination, withItemAt: temporary)
                } else { try FileManager.default.moveItem(at: temporary, to: destination) }
                let bytes = (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                notice = "Exported \(destination.lastPathComponent) (\(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)))"
                if reveal { NSWorkspace.shared.activateFileViewerSelecting([destination]) }
            } catch is CancellationError {
                notice = "Export cancelled"
            } catch { self.error = error.localizedDescription }
        }
    }

    func cancelExport() { exportTask?.cancel() }
}