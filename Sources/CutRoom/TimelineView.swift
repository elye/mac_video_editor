import AppKit
import SwiftUI
import CutRoomCore

struct TimelineView: View {
    @ObservedObject var editor: EditorStore
    @Environment(\.displayScale) private var displayScale
    @State private var pixelsPerSecond = 65.0
    @State private var isFileDropTarget = false
    @State private var isEmptyArtDropTarget = false
    @State private var isEmptyAudioDropTarget = false
    @State private var targetedArtLayers: Set<UUID> = []
    @State private var targetedAudioRows: Set<UUID> = []
    @State private var clipEdgeFrames: [ClipScrollTarget: CGRect] = [:]
    @State private var timelineFrame = CGRect.zero
    @State private var audioDragRows: [[UUID]]?
    @State private var textDragRows: [[UUID]]?
    @State private var overlayDragRows: [[UUID]]?

    enum ClipScrollTarget: Hashable {
        case clip(TimelineClipSelection)
        case leadingEdge(TimelineClipSelection)
        case trailingEdge(TimelineClipSelection)
        case playbackEdge(TimelineClipSelection)
    }

    enum ClipRevealMode {
        case ifInvisible, edge, selection
    }

    struct ClipEdgeFrameKey: PreferenceKey {
        static var defaultValue: [ClipScrollTarget: CGRect] = [:]

        static func reduce(value: inout [ClipScrollTarget: CGRect], nextValue: () -> [ClipScrollTarget: CGRect]) {
            value.merge(nextValue()) { _, new in new }
        }
    }

    private struct TimelineFrameKey: PreferenceKey {
        static var defaultValue = CGRect.zero
        static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
            let frame = nextValue()
            if frame != .zero { value = frame }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            GeometryReader { geometry in
                ScrollViewReader { proxy in
                    ScrollView([.horizontal, .vertical]) {
                        let textEnd = editor.project.textClips.map { $0.start + $0.duration }.max() ?? 0
                        let audioEnd = editor.project.audio.map { $0.start + $0.duration }.max() ?? 0
                        let overlayEnd = editor.project.overlays.map { $0.start + $0.duration }.max() ?? 0
                        let width = max(geometry.size.width - 90, max(textEnd, audioEnd, overlayEnd, editor.project.duration) * pixelsPerSecond + 120)
                        let rows = displayedTextRows
                        let overlayRows = displayedOverlayRows
                        let audioRows = displayedAudioRows
                        let textHeight = rows.isEmpty ? TimelineTrackHint.rowHeight : Double(rows.count) * TextTimelineTrack.rowHeight
                        HStack(alignment: .top, spacing: 0) {
                            laneLabels(overlayRows: overlayRows, textTrackHeight: textHeight, audioRowCount: audioRows.count)
                            timelineLanes(width: width, overlayRows: overlayRows, textRows: rows, textTrackHeight: textHeight, audioRows: audioRows)
                        }
                    }
                    .coordinateSpace(name: "timelineViewport")
                    .onPreferenceChange(ClipEdgeFrameKey.self) { clipEdgeFrames = $0 }
                    .onPreferenceChange(TimelineFrameKey.self) { timelineFrame = $0 }
                    .background(TimelineKeyboardShortcuts(editor: editor, timelineFrame: timelineFrame, clipFrames: clipEdgeFrames,
                                                          pixelsPerSecond: pixelsPerSecond) { target, mode in
                        // Scroll positions are rounded to the nearest display pixel.
                        let pixelRounding = 0.5 / max(displayScale, 1) + 1e-6
                        if mode == .selection {
                            let selection: TimelineClipSelection?
                            switch target {
                            case .leadingEdge(let item), .trailingEdge(let item): selection = item
                            case .clip, .playbackEdge: selection = nil
                            }
                            if let selection, let frame = clipEdgeFrames[.clip(selection)] {
                                let clipped = frame.minX < -pixelRounding || frame.maxX > geometry.size.width + pixelRounding
                                if clipped && frame.width <= geometry.size.width + pixelRounding {
                                    proxy.scrollTo(ClipScrollTarget.clip(selection), anchor: .leading)
                                    return true
                                }
                                if case .leadingEdge = target, frame.maxX > geometry.size.width + pixelRounding {
                                    proxy.scrollTo(ClipScrollTarget.clip(selection), anchor: .leading)
                                    return true
                                }
                                if case .trailingEdge = target, frame.minX < -pixelRounding {
                                    proxy.scrollTo(ClipScrollTarget.clip(selection), anchor: .trailing)
                                    return true
                                }
                            }
                        }
                        if let frame = clipEdgeFrames[target] {
                            if mode == .ifInvisible {
                                if frame.maxX > 0, frame.minX < geometry.size.width,
                                   frame.maxY > 0, frame.minY < geometry.size.height { return false }
                            } else {
                                switch target {
                                case .clip: break
                                case .leadingEdge, .trailingEdge, .playbackEdge:
                                    if frame.minX >= -pixelRounding, frame.maxX <= geometry.size.width + pixelRounding,
                                       frame.maxY > 0, frame.minY < geometry.size.height { return false }
                                }
                            }
                        }
                        proxy.scrollTo(target)
                        return true
                    })
                }
            }
        }.disabled(editor.locked)
    }

    struct TimelineKeyboardShortcuts: NSViewRepresentable {
        let editor: EditorStore
        let timelineFrame: CGRect
        var clipFrames: [ClipScrollTarget: CGRect] = [:]
        let pixelsPerSecond: Double
        let revealClip: (ClipScrollTarget, ClipRevealMode) -> Bool

        func makeNSView(context: Context) -> Surface {
            let view = Surface()
            view.editor = editor
            view.timelineFrame = timelineFrame
            view.clipFrames = clipFrames
            view.pixelsPerSecond = pixelsPerSecond
            view.revealClip = revealClip
            return view
        }

        func updateNSView(_ view: Surface, context: Context) {
            view.editor = editor
            view.timelineFrame = timelineFrame
            view.clipFrames = clipFrames
            view.pixelsPerSecond = pixelsPerSecond
            view.revealClip = revealClip
        }

        final class Surface: NSView {
            weak var editor: EditorStore?
            var timelineFrame = CGRect.zero
            var clipFrames: [ClipScrollTarget: CGRect] = [:]
            var pixelsPerSecond = 65.0
            var revealClip: ((ClipScrollTarget, ClipRevealMode) -> Bool)?
            var boundaryAlert = { NSSound.beep() }
            private var monitor: Any?
            private var timelineActive = false
            private var verticalRows: [[TimelineNavigationItem]]?
            private var verticalSelections: [Int: TimelineClipSelection] = [:]
            private var lastVerticalSelection: TimelineClipSelection?
            private var pendingClick: (location: NSPoint, time: Double, seekRevision: Int)?

            private func resetVerticalNavigation() {
                verticalRows = nil
                verticalSelections.removeAll()
                lastVerticalSelection = nil
            }

            private func navigateVertically(_ direction: Int, editor: EditorStore, selection: TimelineClipSelection) {
                let rows = editor.timelineNavigationRows
                if lastVerticalSelection != selection || verticalRows != rows { resetVerticalNavigation() }
                guard let row = rows.firstIndex(where: { $0.contains { $0.selection == selection } }),
                      let current = rows[row].first(where: { $0.selection == selection }) else { return }
                let nextRow = row + direction
                guard rows.indices.contains(nextRow) else { boundaryAlert(); return }

                let candidates = rows[nextRow]
                let remembered = verticalSelections[nextRow].flatMap { selected in
                    candidates.first { $0.selection == selected }
                }
                guard let target = remembered ?? candidates.min(by: {
                    let leftDistance = current.distance(to: $0), rightDistance = current.distance(to: $1)
                    if leftDistance != rightDistance { return leftDistance < rightDistance }
                    let leftTime = max(0, $0.start - editor.playhead, editor.playhead - $0.end)
                    let rightTime = max(0, $1.start - editor.playhead, editor.playhead - $1.end)
                    if leftTime != rightTime { return leftTime < rightTime }
                    let leftCenter = abs(($0.start + $0.end) / 2 - editor.playhead)
                    let rightCenter = abs(($1.start + $1.end) / 2 - editor.playhead)
                    return leftCenter == rightCenter ? $0.start < $1.start : leftCenter < rightCenter
                }) else { return }
                verticalRows = rows
                verticalSelections[row] = selection
                verticalSelections[nextRow] = target.selection
                lastVerticalSelection = target.selection
                editor.selectTimelineItem(target, at: editor.playhead)
                _ = revealClip?(.clip(target.selection), .ifInvisible)
            }

            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                if let monitor {
                    NSEvent.removeMonitor(monitor)
                    self.monitor = nil
                }
                guard window != nil else { return }
                monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .keyDown]) { [weak self] event in
                    guard let self else { return event }
                    return self.handle(event)
                }
            }

            deinit {
                if let monitor { NSEvent.removeMonitor(monitor) }
            }

            func handle(_ event: NSEvent) -> NSEvent? {
                guard let window, event.window === window, window.attachedSheet == nil,
                      NSApp.modalWindow == nil, let editor, !editor.locked else { return event }

                if event.type == .leftMouseDown {
                    resetVerticalNavigation()
                    let location = convert(event.locationInWindow, from: nil)
                    timelineActive = bounds.contains(location)
                    let viewportPoint = NSPoint(x: location.x, y: isFlipped ? location.y : bounds.height - location.y)
                    pendingClick = nil
                    if timelineActive, timelineFrame.contains(viewportPoint),
                       event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty {
                        pendingClick = (location, (viewportPoint.x - timelineFrame.minX) / pixelsPerSecond, editor.seekRevision)
                    }
                    if timelineActive,
                       window.firstResponder is NSTextView || window.firstResponder is NSTextField {
                        window.makeFirstResponder(nil)
                    }
                    if let pending = pendingClick,
                       let hit = clipFrames.first(where: { target, frame in
                           if case .clip = target { return frame.contains(viewportPoint) }
                           return false
                       }), case .clip(let selection) = hit.key {
                        if editor.sourceName != nil,
                           let item = editor.timelineNavigationRows.joined().first(where: { $0.selection == selection }) {
                            editor.selectTimelineItem(item, at: pending.time)
                        } else {
                            editor.setTimelineSelection(selection, at: pending.time)
                        }
                    }
                    return event
                }

                if event.type == .leftMouseDragged || event.type == .leftMouseUp {
                    guard let pending = pendingClick else { return event }
                    let location = convert(event.locationInWindow, from: nil)
                    if hypot(location.x - pending.location.x, location.y - pending.location.y) >= 3 {
                        pendingClick = nil
                    } else if event.type == .leftMouseUp {
                        pendingClick = nil
                        DispatchQueue.main.async { [weak editor] in
                            guard let editor else { return }
                            if editor.seekRevision != pending.seekRevision,
                               editor.inspectingArtFrame || editor.inspectingTextFrame { return }
                            editor.seekTimeline(pending.time)
                        }
                    }
                    return event
                }

                guard !(window.firstResponder is NSTextView), !(window.firstResponder is NSTextField),
                      event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return event }
                switch event.keyCode {
                case 49:
                    guard !editor.isBuilding, editor.player.currentItem != nil else { return event }
                    if !event.isARepeat { editor.togglePlayback() }
                    return nil
                case 51, 117:
                    guard editor.hasTimelineSelection else { return event }
                    if !event.isARepeat { editor.deleteSelection() }
                    return nil
                case 123, 124:
                    guard timelineActive, let selection = editor.navigableTimelineSelection,
                          let current = editor.timelineNavigationRows.joined().first(where: { $0.selection == selection }) else { return event }
                    let previous = event.keyCode == 123
                    let atStart = abs(editor.playhead - min(editor.project.duration, current.start)) <= 1.0 / 600
                    let atEnd = abs(editor.playhead - min(editor.project.duration, current.end)) <= 1.0 / 600
                    let selectEnd = atStart == atEnd ? previous : atEnd
                    if editor.selectAdjacentTimelineClip(previous ? .previous : .next, atEnd: selectEnd) {
                        resetVerticalNavigation()
                        if let selected = editor.navigableTimelineSelection,
                           let item = editor.timelineNavigationRows.joined().first(where: { $0.selection == selected }) {
                            let target = edgeTarget(for: item, previous: !selectEnd, duration: editor.project.duration)
                            _ = revealClip?(target, .selection)
                        }
                    } else {
                        let time = min(editor.project.duration, max(0, previous ? current.start : current.end))
                        let moved = abs(editor.playhead - time) > 1e-6
                        if moved {
                            editor.seekTimeline(time)
                            resetVerticalNavigation()
                        }
                        let target = edgeTarget(for: current, previous: previous, duration: editor.project.duration)
                        if revealClip?(target, .edge) == false && !moved { boundaryAlert() }
                    }
                    return nil
                case 125, 126:
                    guard timelineActive, let selection = editor.navigableTimelineSelection else { return event }
                    navigateVertically(event.keyCode == 126 ? -1 : 1, editor: editor, selection: selection)
                    return nil
                default:
                    return event
                }
            }

            private func edgeTarget(for item: TimelineNavigationItem, previous: Bool, duration: Double) -> ClipScrollTarget {
                if (previous ? item.start : item.end) > duration {
                    return .playbackEdge(item.selection)
                }
                return previous ? .leadingEdge(item.selection) : .trailingEdge(item.selection)
            }
        }
    }

    private var toolbar: some View {
            HStack(spacing: 12) {
                Text("TIMELINE").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                ToolButton(title: "Undo", symbol: "arrow.uturn.backward", action: editor.undo).disabled(!editor.canUndo)
                ToolButton(title: "Redo", symbol: "arrow.uturn.forward", action: editor.redo).disabled(!editor.canRedo)
                Divider().frame(height: 18)
                ToolButton(title: "Split at playhead", symbol: "scissors", action: editor.split).disabled(!editor.canSplitTextSelection || editor.sourceName != nil || editor.project.duration <= 0)
                ToolButton(title: "Duplicate selection", symbol: "plus.square.on.square", action: editor.duplicate).disabled(editor.selectedClip == nil && editor.selectedAudio == nil && editor.selectedOverlay == nil && editor.selectedText == nil)
                ToolButton(title: "Add text at playhead", symbol: "text.badge.plus", action: editor.addText)
                ToolButton(title: "Add GIF or picture at playhead", symbol: "photo.badge.plus", action: editor.importArt)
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
    }

    private func overlayLaneHeight(_ overlay: OverlayClip) -> Double {
        editor.media(overlay.clip.mediaID)?.kind != .image ? 108 : 80
    }

    private var mainVideoLaneHeight: Double {
        editor.project.clips.isEmpty ? TimelineTrackHint.rowHeight : 110
    }

    private var emptyArtHeight: Double {
        editor.project.overlays.contains(where: { $0.gifAnimation != nil }) ? 0 : TimelineTrackHint.rowHeight
    }

    private func isArtLane(at y: Double, rows: [[OverlayClip]]) -> Bool {
        var top = 30 + mainVideoLaneHeight
        for row in rows {
            guard let overlay = row.first else { continue }
            let end = top + overlayLaneHeight(overlay)
            if y >= top, y < end { return overlay.gifAnimation != nil }
            top = end
        }
        return y >= top && y < top + emptyArtHeight
    }

    private var displayedOverlayRows: [[OverlayClip]] {
        guard let frozen = overlayDragRows else { return editor.project.overlayTimelineRows }
        let clips = Dictionary(uniqueKeysWithValues: editor.project.overlays.map { ($0.id, $0) })
        let assigned = Set(frozen.flatMap { $0 })
        var remaining = editor.project
        remaining.overlays.removeAll { assigned.contains($0.id) }
        return frozen.map { $0.compactMap { clips[$0] } }.filter { !$0.isEmpty }
            + remaining.overlayTimelineRows
    }

    private var displayedAudioRows: [[AudioClip]] {
        guard let frozen = audioDragRows else { return AudioClip.timelineRows(editor.project.audio) }
        let clips = Dictionary(uniqueKeysWithValues: editor.project.audio.map { ($0.id, $0) })
        let assigned = Set(frozen.flatMap { $0 })
        return frozen.map { $0.compactMap { clips[$0] } }
            + AudioClip.timelineRows(editor.project.audio.filter { !assigned.contains($0.id) })
    }

    private var displayedTextRows: [[TextClip]] {
        guard let frozen = textDragRows else { return TextClip.timelineRows(editor.project.textClips) }
        let clips = Dictionary(uniqueKeysWithValues: editor.project.textClips.map { ($0.id, $0) })
        return frozen.map { $0.compactMap { clips[$0] } }
    }

    private func laneLabels(overlayRows: [[OverlayClip]], textTrackHeight: Double, audioRowCount: Int) -> some View {
                        VStack(alignment: .leading, spacing: 0) {
                            Color.clear.frame(height: 30)
                            Label(editor.project.clips.isEmpty ? "Canvas" : "Video", systemImage: "film").frame(height: mainVideoLaneHeight)
                            ForEach(overlayRows.indices, id: \.self) { index in
                                let overlay = overlayRows[index][0]
                                Label(overlay.gifAnimation != nil ? "Art" : "Layer \((editor.project.overlays.firstIndex(where: { $0.id == overlay.id }) ?? 0) + 1)", systemImage: overlay.gifAnimation != nil ? "photo" : "rectangle.on.rectangle").frame(height: overlayLaneHeight(overlay))
                            }
                            if !editor.project.overlays.contains(where: { $0.gifAnimation != nil }) {
                                Label("Art", systemImage: "photo").frame(height: emptyArtHeight)
                            }
                            Label("Text", systemImage: "textformat").frame(height: textTrackHeight)
                            ForEach(0..<audioRowCount, id: \.self) { _ in Label("Audio", systemImage: "waveform").frame(height: 80) }
                            if audioRowCount == 0 { Label("Audio", systemImage: "waveform").frame(height: TimelineTrackHint.rowHeight) }
                            ForEach(editor.project.lyrics) { _ in Label("Lyrics", systemImage: "text.quote").frame(height: 32) }
                        }.font(.system(size: 10)).foregroundStyle(.secondary).padding(.leading, 14).frame(width: 84, alignment: .leading)
    }

    private func timelineLanes(width: Double, overlayRows: [[OverlayClip]], textRows: [[TextClip]], textTrackHeight: Double, audioRows: [[AudioClip]]) -> some View {
        let overlayHeight = overlayRows.reduce(emptyArtHeight) { $0 + overlayLaneHeight($1[0]) }
        let audioHeight = audioRows.isEmpty ? TimelineTrackHint.rowHeight : Double(audioRows.count) * 80
        let videoBottom = 30 + mainVideoLaneHeight
        let laneHeight = videoBottom + overlayHeight + textTrackHeight + audioHeight + Double(editor.project.lyrics.count * 32)
        return ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 0) {
                ruler(width: width)
                mainVideoLane(width: width)
                ForEach(overlayRows.indices, id: \.self) { index in
                    overlayStrip(overlayRows[index], width: width)
                }
                if emptyArtHeight > 0 {
                    TimelineTrackHint(title: "Add GIF or Picture at Playhead", width: width, color: TimelinePalette.art, action: editor.importArt)
                        .timelineDropHighlight(isEmptyArtDropTarget)
                        .contentShape(Rectangle())
                        .dropDestination(for: TimelineDropItem.self) { items, location in
                            acceptArtDrop(items, at: location.x / pixelsPerSecond)
                        } isTargeted: { isEmptyArtDropTarget = $0 }
                }
                TextTimelineTrack(editor: editor, rows: textRows, pixelsPerSecond: pixelsPerSecond, width: width,
                                  resizeStarted: { textDragRows = textRows.map { $0.map(\.id) } },
                                  resizeEnded: { textDragRows = nil })
                ForEach(audioRows.indices, id: \.self) { index in audioRow(audioRows[index], width: width) }
                if audioRows.isEmpty {
                    TimelineTrackHint(title: "Add Audio at Playhead", width: width, color: TimelinePalette.audio, action: editor.importAndInsertAudio)
                        .timelineDropHighlight(isEmptyAudioDropTarget)
                        .contentShape(Rectangle())
                        .dropDestination(for: TimelineDropItem.self) { items, location in
                            acceptLaneDrop(items, at: location.x / pixelsPerSecond, audio: true)
                        } isTargeted: { isEmptyAudioDropTarget = $0 }
                }
                ForEach(editor.project.lyrics) { track in lyricStrip(track, width: width) }
                Color.clear.frame(height: 28)
            }
            if editor.sourceName == nil && editor.project.duration > 0 {
                Rectangle().fill(Color.white.opacity(0.85)).frame(width: 1, height: CGFloat(laneHeight))
                    .overlay(alignment: .top) { Image(systemName: "arrowtriangle.down.fill").font(.system(size: 10)).offset(y: -2) }
                    .offset(x: min(editor.playhead, editor.project.duration) * pixelsPerSecond)
                    .allowsHitTesting(false)
            }
        }.frame(width: width).contentShape(Rectangle()).coordinateSpace(name: "timeline")
            .background {
                GeometryReader { geometry in
                    Color.clear.preference(key: TimelineFrameKey.self, value: geometry.frame(in: .named("timelineViewport")))
                }
            }
            .dropDestination(for: String.self) { values, location in
                guard !editor.locked, let value = values.first else { return false }
                if isArtLane(at: location.y, rows: overlayRows) { return acceptArtDrop([.token(value)], at: location.x / pixelsPerSecond) }
                let audioTop = videoBottom + overlayHeight + textTrackHeight
                if location.y >= audioTop - textTrackHeight && location.y < audioTop {
                    if value.hasPrefix("media:"), let id = UUID(uuidString: String(value.dropFirst(6))),
                       let media = editor.media(id), media.kind == .richText {
                        return editor.addRichText(media, at: location.x / pixelsPerSecond)
                    }
                    return false
                }
                if location.y >= audioTop && location.y < audioTop + audioHeight {
                    if value.hasPrefix("media:"), let id = UUID(uuidString: String(value.dropFirst(6))),
                       let media = editor.media(id) { editor.addAsAudio(media, at: location.x / pixelsPerSecond) }
                    return true
                }
                let position = location.x / pixelsPerSecond
                let destination = location.y >= 30 && location.y < videoBottom
                    ? editor.project.schedule.first { position >= $0.start && position < $0.end }?.clip.id : nil
                return acceptDrop(value, at: position, before: destination)
            }
    }

    private func mainVideoLane(width: Double) -> some View {
                                ZStack(alignment: .leading) {
                                    if editor.project.clips.isEmpty {
                                        TimelineTrackHint(title: "Add Video or Picture at Playhead", width: width, action: editor.importAndInsertMedia)
                                    }
                                    ForEach(editor.project.clips) { clip in
                                        HStack(spacing: 0) {
                                            Color.clear.frame(width: editor.project.start(of: clip.id) * pixelsPerSecond)
                                                .allowsHitTesting(false)
                                            ClipStrip(editor: editor, clip: clip, pixelsPerSecond: pixelsPerSecond)
                                                .frame(width: max(1, clip.duration * pixelsPerSecond), height: 102)
                                                .overlay(alignment: .leading) {
                                                    ClipEdge(target: .leadingEdge(.video(clip.id)), selected: editor.selectedClipID == clip.id)
                                                }
                                                .overlay(alignment: .trailing) {
                                                    ClipEdge(target: .trailingEdge(.video(clip.id)), selected: editor.selectedClipID == clip.id)
                                                }
                                                .background { ClipFrame(selection: .video(clip.id)) }
                                                .id(ClipScrollTarget.clip(.video(clip.id)))
                                            Spacer(minLength: 0).allowsHitTesting(false)
                                        }.frame(width: width, height: 102, alignment: .leading)
                                    }
                                    ForEach(Array(editor.project.clips.dropLast())) { clip in boundaryControl(after: clip) }
                                }.frame(width: width, height: mainVideoLaneHeight, alignment: .leading)
                                    .background(editor.project.clips.isEmpty ? Color.clear : TimelineTrackHint.background)
                                    .timelineDropHighlight(isFileDropTarget)
                                    .contentShape(Rectangle())
                                    .dropDestination(for: TimelineDropItem.self) { items, location in
                                        acceptLaneDrop(items, at: location.x / pixelsPerSecond, audio: false)
                                    } isTargeted: { isFileDropTarget = $0 }
    }

    struct ClipEdge: View {
        let target: ClipScrollTarget
        let selected: Bool

        var body: some View {
            Color.clear.frame(width: 1)
            .background {
                if selected {
                    GeometryReader { geometry in
                        Color.clear.preference(key: ClipEdgeFrameKey.self,
                                               value: [target: geometry.frame(in: .named("timelineViewport"))])
                    }
                }
            }
            .id(target)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    struct ClipFrame: View {
        let selection: TimelineClipSelection

        var body: some View {
            GeometryReader { geometry in
                Color.clear.preference(key: ClipEdgeFrameKey.self,
                                       value: [.clip(selection): geometry.frame(in: .named("timelineViewport"))])
            }.allowsHitTesting(false)
        }
    }

    private func overlayStrip(_ row: [OverlayClip], width: Double) -> some View {
        let overlay = row[0]
        return ZStack(alignment: .leading) {
            ForEach(Array(row.enumerated()), id: \.element.id) { index, overlay in
                let nextStart = index + 1 < row.count ? row[index + 1].start : nil
                let availableWidth = overlayDragRows == nil
                    ? (nextStart.map { max(0.01, ($0 - overlay.start) * pixelsPerSecond) } ?? width)
                    : width
                HStack(spacing: 0) {
                    Color.clear.frame(width: overlay.start * pixelsPerSecond).allowsHitTesting(false)
                    OverlayTimelineStrip(editor: editor, overlay: overlay, pixelsPerSecond: pixelsPerSecond,
                                         dragStarted: { overlayDragRows = displayedOverlayRows.map { $0.map(\.id) } },
                                         dragEnded: { overlayDragRows = nil })
                        .frame(width: min(availableWidth, max(24, overlay.duration * pixelsPerSecond)), height: overlayLaneHeight(overlay) - 8)
                        .overlay(alignment: .leading) {
                            ClipEdge(target: .leadingEdge(.overlay(overlay.id)), selected: editor.selectedOverlayID == overlay.id)
                        }
                        .overlay(alignment: .trailing) {
                            ClipEdge(target: .trailingEdge(.overlay(overlay.id)), selected: editor.selectedOverlayID == overlay.id)
                        }
                        .overlay(alignment: .leading) {
                            ClipEdge(target: .playbackEdge(.overlay(overlay.id)), selected: editor.selectedOverlayID == overlay.id)
                                .offset(x: (min(editor.project.duration, overlay.start + overlay.duration) - overlay.start) * pixelsPerSecond)
                        }
                        .background { ClipFrame(selection: .overlay(overlay.id)) }
                        .id(ClipScrollTarget.clip(.overlay(overlay.id)))
                    Spacer(minLength: 0).allowsHitTesting(false)
                }.frame(width: width, height: overlayLaneHeight(overlay), alignment: .leading)
            }
        }.frame(width: width, height: overlayLaneHeight(overlay), alignment: .leading)
            .background(overlay.gifAnimation == nil ? TimelineTrackHint.background : TimelinePalette.lane(TimelinePalette.art)).clipped()
            .timelineDropHighlight(row.contains { targetedArtLayers.contains($0.id) })
            .contentShape(Rectangle())
            .dropDestination(for: TimelineDropItem.self) { items, location in
                guard overlay.gifAnimation != nil else { return false }
                return acceptArtDrop(items, at: location.x / pixelsPerSecond)
            } isTargeted: { targeted in
                guard overlay.gifAnimation != nil else { return }
                if targeted { targetedArtLayers.insert(overlay.id) }
                else { targetedArtLayers.remove(overlay.id) }
            }
    }

    private var hasSelection: Bool { editor.hasTimelineSelection }

    private func lyricStrip(_ track: LyricTrack, width: Double) -> some View {
        let lyrics = editor.project.timedLyrics.filter { $0.trackID == track.id }
        return ZStack(alignment: .leading) {
            if lyrics.isEmpty {
                TimelineTrackHint(title: "Add Lyrics", width: width) { editor.openLyrics(for: track.clipID) }
            }
            ForEach(lyrics, id: \.cue.id) { lyric in
                Button { editor.seek(lyric.start); editor.openLyrics(for: track.clipID) } label: {
                    Text(lyric.cue.text).font(.system(size: 10)).lineLimit(1).padding(.horizontal, 4)
                        .frame(width: max(2, (lyric.end - lyric.start) * pixelsPerSecond), height: 24)
                        .background(Color.yellow.opacity(0.18), in: RoundedRectangle(cornerRadius: 3)).clipped()
                }.buttonStyle(.plain).help(lyric.cue.text).offset(x: lyric.start * pixelsPerSecond)
            }
        }.frame(width: width, height: 32, alignment: .leading)
            .background(lyrics.isEmpty ? Color.clear : TimelineTrackHint.background)
    }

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
            .frame(width: width, height: 30)
            .background(Color.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(editor.selectedBoundaryFrom == clip.id ? Color.yellow : studioAccent.opacity(0.7)))
        }
        .buttonStyle(.plain)
        .help(transition?.style.name ?? "Add transition")
        .accessibilityLabel(transition?.style.name ?? "Add transition")
        .accessibilityIdentifier("transition-\(clip.id)")
        .offset(x: start * pixelsPerSecond + (duration * pixelsPerSecond - width) / 2, y: -34)
    }

    private func ruler(width: Double) -> some View {
        let step = max(pixelsPerSecond < 35 ? 5 : 1, Int(ceil(width / pixelsPerSecond / 2000)))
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

    private func audioRow(_ clips: [AudioClip], width: Double) -> some View {
        ZStack(alignment: .leading) {
            ForEach(Array(clips.enumerated()), id: \.element.id) { index, clip in
                let nextStart = index + 1 < clips.count ? clips[index + 1].start : nil
                let availableWidth = audioDragRows == nil
                    ? (nextStart.map { max(0.01, ($0 - clip.start) * pixelsPerSecond) } ?? width)
                    : width
                HStack(spacing: 0) {
                    Color.clear.frame(width: clip.start * pixelsPerSecond).allowsHitTesting(false)
                    AudioTimelineStrip(editor: editor, clip: clip, pixelsPerSecond: pixelsPerSecond,
                                       dragStarted: {
                                           audioDragRows = AudioClip.timelineRows(editor.project.audio).map { $0.map(\.id) }
                                       }, dragEnded: { audioDragRows = nil })
                        .frame(width: min(availableWidth, max(24, clip.duration * pixelsPerSecond)), height: 72)
                        .clipped()
                        .overlay(alignment: .leading) {
                            ClipEdge(target: .leadingEdge(.audio(clip.id)), selected: editor.selectedAudioID == clip.id)
                        }
                        .overlay(alignment: .trailing) {
                            ClipEdge(target: .trailingEdge(.audio(clip.id)), selected: editor.selectedAudioID == clip.id)
                        }
                        .overlay(alignment: .leading) {
                            ClipEdge(target: .playbackEdge(.audio(clip.id)), selected: editor.selectedAudioID == clip.id)
                                .offset(x: (min(editor.project.duration, clip.start + clip.duration) - clip.start) * pixelsPerSecond)
                        }
                        .background { ClipFrame(selection: .audio(clip.id)) }
                        .id(ClipScrollTarget.clip(.audio(clip.id)))
                    Spacer(minLength: 0).allowsHitTesting(false)
                }.frame(width: width, height: 80, alignment: .leading)
            }
        }.frame(width: width, height: 80, alignment: .leading).background(TimelinePalette.lane(TimelinePalette.audio)).clipped()
            .timelineDropHighlight(clips.first.map { targetedAudioRows.contains($0.id) } == true ||
                                   (audioDragRows != nil && clips.contains { $0.id == editor.selectedAudioID }))
            .contentShape(Rectangle())
            .dropDestination(for: TimelineDropItem.self) { items, location in
                acceptLaneDrop(items, at: location.x / pixelsPerSecond, audio: true)
            } isTargeted: { targeted in
                guard let id = clips.first?.id else { return }
                if targeted { targetedAudioRows.insert(id) }
                else { targetedAudioRows.remove(id) }
            }
    }

    func acceptLaneDrop(_ items: [TimelineDropItem], at position: Double, audio: Bool) -> Bool {
        guard !editor.locked, !items.isEmpty else { return false }
        let urls = items.compactMap { item -> URL? in
            if case .file(let url) = item { return url }
            return nil
        }
        if !urls.isEmpty {
            Task { await editor.importAndInsertURLs(urls, at: position) }
            return true
        }
        guard case .token(let value) = items[0] else { return false }
        if audio {
            if value.hasPrefix("media:"), let id = UUID(uuidString: String(value.dropFirst(6))),
               let media = editor.media(id) { editor.addAsAudio(media, at: position) }
            return true
        }
        let destination = editor.project.schedule.first { position >= $0.start && position < $0.end }?.clip.id
        return acceptDrop(value, at: position, before: destination)
    }

    func acceptArtDrop(_ items: [TimelineDropItem], at position: Double) -> Bool {
        guard !editor.locked, !items.isEmpty else { return false }
        guard position.isFinite else { editor.error = "Choose a valid timeline position."; return false }
        var urls: [URL] = []
        for item in items {
            switch item {
            case .file(let url):
                guard StillImage.isSupported(url) else {
                    editor.error = "Drop a supported GIF or picture onto the Art track."
                    return false
                }
                urls.append(url)
            case .token(let token):
                guard token.hasPrefix("media:"), let id = UUID(uuidString: String(token.dropFirst(6))),
                      let media = editor.media(id), media.kind == .image else {
                    editor.error = "Drop a GIF or picture from Media onto the Art track."
                    return false
                }
                urls.append(URL(fileURLWithPath: media.path))
            }
        }
        Task { await editor.importArtURLs(urls, at: position) }
        return true
    }

    private func acceptDrop(_ value: String, at position: Double, before destination: UUID?) -> Bool {
        guard !editor.locked else { return false }
        let parts = value.split(separator: ":", maxSplits: 1)
        guard parts.count == 2, let id = UUID(uuidString: String(parts[1])) else { return false }
        if parts[0] == "media", let media = editor.media(id) { return editor.add(media, at: position) }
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
    @State private var pictureDurationDraft: Double?
    @State private var showSettings = false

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
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    if !clip.title.isEmpty { Image(systemName: "textformat") }
                    Image(systemName: editor.media(clip.mediaID)?.kind == .image ? "photo" : (clip.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2"))
                    Text(editor.media(clip.mediaID)?.name ?? "Clip").lineLimit(1)
                    Spacer(minLength: 0)
                    if editor.media(clip.mediaID)?.kind != .image { Text("\(Int(clip.volume * 100))%").monospacedDigit() }
                    if clip.speed != 1 { Text("\(clip.speed, specifier: "%.2g")x") }
                }.font(.system(size: 10, weight: .medium)).padding(.horizontal, 10)
                    .frame(height: editor.media(clip.mediaID)?.kind != .image ? 24 : 52)
                    .frame(maxWidth: .infinity, alignment: .leading).background(.black.opacity(0.45))
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { editor.selectClip(clip.id, preservingPlayhead: true); showSettings = true }
                    .draggable("clip:\(clip.id.uuidString)")
                if editor.media(clip.mediaID)?.kind == .image {
                    FramingTimelineView(editor: editor, clip: clip).frame(height: 44).padding(.horizontal, 8)
                } else {
                    VStack(spacing: 0) {
                        FramingTimelineView(editor: editor, clip: clip).frame(height: 28)
                        TimelineVolumeView(editor: editor, clip: clip.audioEnvelope) { editor.selectClip(clip.id, preservingPlayhead: true) }
                            .frame(height: 44)
                    }.padding(.horizontal, 8)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .timelineClipSelection(editor: editor, selection: .video(clip.id), tint: Color.blue.opacity(0.7))
        .overlay(alignment: .leading) { if editor.selectedClipID == clip.id { trimHandle(leading: true) } }
        .overlay(alignment: .trailing) { if editor.selectedClipID == clip.id { trimHandle(leading: false) } }
        .contextMenu { TimelineClipMenu(editor: editor, id: clip.id, video: true) { showSettings = true } }
        .popover(isPresented: $showSettings) { InspectorView(editor: editor).frame(width: 310, height: 540) }
        .help("\(editor.media(clip.mediaID)?.name ?? "Clip") - \(timecode(clip.duration))")
    }

    private func trimHandle(leading: Bool) -> some View {
        TimelineResizeGrip()
            .help(leading ? "Trim start" : "Trim end")
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("timeline"))
                .onChanged { value in
                    if trimOrigin == nil {
                        trimOrigin = leading ? (clip.isReversed ? clip.sourceOut : clip.sourceIn) : (clip.isReversed ? clip.sourceIn : clip.sourceOut)
                    }
                    let direction = clip.isReversed ? -1.0 : 1.0
                    let position = (trimOrigin ?? 0) + value.translation.width / pixelsPerSecond * clip.speed * direction
                    if editor.media(clip.mediaID)?.kind == .image {
                        let duration = leading ? (clip.sourceOut - position) / clip.speed : (position - clip.sourceIn) / clip.speed
                        pictureDurationDraft = max(0.05, duration)
                    } else if leading {
                        if clip.isReversed {
                            editor.updateClip(\.sourceOut, max(clip.sourceIn + 0.05, min(position, editor.media(clip.mediaID)?.duration ?? clip.sourceOut)), label: "Trim start")
                        } else {
                            editor.updateClip(\.sourceIn, max(0, min(position, clip.sourceOut - 0.05)), label: "Trim start")
                        }
                    } else if clip.isReversed {
                        editor.updateClip(\.sourceIn, max(0, min(position, clip.sourceOut - 0.05)), label: "Trim end")
                    } else {
                        editor.updateClip(\.sourceOut, max(clip.sourceIn + 0.05, min(position, editor.media(clip.mediaID)?.duration ?? clip.sourceOut)), label: "Trim end")
                    }
                }.onEnded { _ in
                    if let duration = pictureDurationDraft { editor.setPictureDuration(clip.id, duration: duration) }
                    pictureDurationDraft = nil
                    trimOrigin = nil
                })
    }
}

struct TimelineAnimationSummary: View {
    let animation: GIFAnimation

    var labels: [String] {
        ["In: \(animation.entrance.rawValue)", "Emphasis: \(animation.emphasis.rawValue)", "Out: \(animation.exit.rawValue)"]
    }

    var body: some View {
        HStack(spacing: 8) {
            ForEach(labels, id: \.self) { Text($0) }
        }.font(.system(size: 9)).lineLimit(1).frame(height: 16).padding(.horizontal, 8)
    }
}

struct OverlayTimelineStrip: View {
    @ObservedObject var editor: EditorStore
    let overlay: OverlayClip
    let pixelsPerSecond: Double
    var dragStarted: () -> Void = {}
    var dragEnded: () -> Void = {}
    @State private var dragStart: Double?
    @GestureState private var dragging = false
    @State private var horizontalDrag: Bool?
    @State private var showSettings = false

    private var visibleEnvelope: AudioClip {
        var result = overlay.clip.audioEnvelope
        let visibleSourceDuration = min(overlay.duration, max(0.001, editor.project.duration - overlay.start)) * overlay.clip.speed
        if overlay.clip.isReversed {
            result.sourceIn = max(overlay.clip.sourceIn, overlay.clip.sourceOut - visibleSourceDuration)
        } else {
            result.sourceOut = result.sourceIn + visibleSourceDuration
        }
        return result
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Image(systemName: "rectangle.on.rectangle")
                Text(editor.media(overlay.clip.mediaID)?.name ?? "Overlay").lineLimit(1)
                Spacer(minLength: 0)
                TimelineContentFramingIndicator(active: overlay.gifAnimation != nil && overlay.clip.hasVisibleFramingChanges)
                Image(systemName: editor.media(overlay.clip.mediaID)?.kind == .image ? "photo" : (overlay.clip.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2"))
                Text("\(Int(overlay.opacity * 100))%").monospacedDigit()
            }.font(.system(size: 10)).padding(.horizontal, 8).frame(height: 26)
                .background(alignment: .leading) {
                    if let image = editor.thumbnails[overlay.clip.mediaID] {
                        Image(nsImage: image).resizable().scaledToFill().frame(height: 26).clipped().opacity(0.2)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { editor.selectOverlay(overlay.id); showSettings = true }
            if let animation = overlay.gifAnimation {
                TimelineAnimationSummary(animation: animation)
                TimelinePositionDots(dots: overlay.editableArtFrames.map {
                    TimelinePositionDot(id: $0.id, fraction: $0.time)
                }, selectedID: editor.selectedOverlayID == overlay.id ? editor.selectedArtKeyID : nil,
                   duration: overlay.duration, select: { id in
                    if let frame = overlay.editableArtFrames.first(where: { $0.id == id }) { editor.selectArtFrame(overlay, frame: frame) }
                }, move: { id, fraction in
                    if let frame = overlay.editableArtFrames.first(where: { $0.id == id }) {
                        editor.moveArtFrame(overlay, frame: frame, to: fraction)
                    }
                }).frame(height: 28).padding(.horizontal, 3)
            } else if editor.media(overlay.clip.mediaID)?.kind == .image {
                FramingTimelineView(editor: editor, clip: overlay.clip).frame(height: 44).padding(.horizontal, 3)
            } else {
                VStack(spacing: 0) {
                    FramingTimelineView(editor: editor, clip: overlay.clip).frame(height: 28)
                    TimelineVolumeView(editor: editor, clip: visibleEnvelope,
                                       moveClip: move, finishClipMove: finishMove) { editor.selectOverlay(overlay.id) }
                        .frame(height: 44)
                }.padding(.horizontal, 3)
            }
        }.background(overlay.gifAnimation == nil ? Color.cyan.opacity(0.22) : TimelinePalette.clip(TimelinePalette.art),
                     in: RoundedRectangle(cornerRadius: 4))
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .timelineClipSelection(editor: editor, selection: .overlay(overlay.id),
                                   tint: (overlay.gifAnimation == nil ? TimelinePalette.overlay : TimelinePalette.art).opacity(0.65))
            .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .named("timeline"))
                .updating($dragging) { _, active, _ in active = true }
                .onChanged { value in
                    if horizontalDrag == nil { horizontalDrag = abs(value.translation.width) > abs(value.translation.height) }
                    if horizontalDrag == true { move(value.translation.width) }
                }
                .onEnded { _ in finishMove() })
            .timelineClipResizeHandles(editor: editor, selection: .overlay(overlay.id), pixelsPerSecond: pixelsPerSecond,
                                       dragStarted: dragStarted, dragEnded: dragEnded)
            .contextMenu {
                Button { selected { showSettings = true } } label: { Label("Overlay Settings", systemImage: "slider.horizontal.3") }
                Button { selected { editor.openFramingEditor() } } label: { Label("Edit Pan, Zoom & Rotation…", systemImage: "viewfinder") }
                if editor.media(overlay.clip.mediaID)?.kind != .image {
                    Button { selected { editor.openLyrics(for: overlay.id) } } label: { Label("Lyrics...", systemImage: "text.quote") }
                }
                Menu("Layout") {
                    ForEach(OverlayPreset.allCases, id: \.self) { preset in Button(preset.rawValue) { selected { editor.setOverlayPreset(preset) } } }
                }
                Button { selected { editor.split() } } label: { Label("Split at Playhead", systemImage: "scissors") }
                if editor.media(overlay.clip.mediaID)?.kind != .image {
                    Button { selected { editor.updateOverlay(\.clip.volume, overlay.clip.volume == 0 ? 1 : 0, label: "Mute overlay") } } label: {
                        Label(overlay.clip.volume == 0 ? "Unmute" : "Mute", systemImage: overlay.clip.volume == 0 ? "speaker.wave.2" : "speaker.slash")
                    }
                    Button("Add Volume Point at Playhead") {
                        selected { editor.setVolumePoint(time: overlay.clip.sourceTime(atClipTime: editor.playhead - overlay.start), gain: 1) }
                    }
                }
                Divider()
                Button("Move Layer Forward") { selected { editor.moveOverlay(1) } }
                    .disabled(editor.project.overlays.last?.id == overlay.id)
                Button("Move Layer Backward") { selected { editor.moveOverlay(-1) } }
                    .disabled(editor.project.overlays.first?.id == overlay.id)
                Button { selected { editor.duplicate() } } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
                Button(role: .destructive) { selected { editor.deleteSelection() } } label: { Label("Delete", systemImage: "trash") }
            }
            .popover(isPresented: $showSettings) { InspectorView(editor: editor).frame(width: 310, height: 540) }
            .onChange(of: dragging) { _, active in
                if !active { finishMove() }
            }
            .onDisappear { finishMove() }
    }

    private func move(_ translation: Double) {
        if dragStart == nil {
            dragStart = overlay.start
            editor.setTimelineSelection(.overlay(overlay.id))
            editor.beginVolumeGesture()
            dragStarted()
        }
        guard let dragStart else { return }
        editor.moveTimelineClip(.overlay(overlay.id), to: dragStart + translation / pixelsPerSecond)
    }

    private func finishMove() {
        if dragStart != nil { dragEnded() }
        dragStart = nil; horizontalDrag = nil
    }

    private func selected(_ action: () -> Void) {
        editor.selectOverlay(overlay.id)
        action()
    }
}

struct AudioTimelineStrip: View {
    @ObservedObject var editor: EditorStore
    let clip: AudioClip
    let pixelsPerSecond: Double
    let dragStarted: () -> Void
    let dragEnded: () -> Void
    @State private var dragStart: Double?
    @GestureState private var dragging = false
    @State private var horizontalDrag: Bool?
    @State private var showSettings = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: clip.volume == 0 ? "speaker.slash.fill" : "waveform")
                Text(editor.media(clip.mediaID)?.name ?? "Audio").lineLimit(1)
                Spacer(minLength: 0)
                Text("\(Int(clip.volume * 100))%").monospacedDigit()
            }.font(.system(size: 10)).padding(.horizontal, 8).frame(height: 26)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { editor.selectAudio(clip.id); showSettings = true }
            TimelineVolumeView(editor: editor, clip: clip,
                               moveClip: move, finishClipMove: finishMove) { editor.selectAudio(clip.id) }
                .frame(height: 44).padding(.horizontal, 3)
        }.background(TimelinePalette.clip(TimelinePalette.audio), in: RoundedRectangle(cornerRadius: 4))
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .timelineClipSelection(editor: editor, selection: .audio(clip.id), tint: TimelinePalette.audio.opacity(0.65))
            .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .named("timeline"))
                .updating($dragging) { _, active, _ in active = true }
                .onChanged { value in
                    if horizontalDrag == nil { horizontalDrag = abs(value.translation.width) > abs(value.translation.height) }
                    if horizontalDrag == true { move(value.translation.width) }
                }
                .onEnded { _ in finishMove() })
            .timelineClipResizeHandles(editor: editor, selection: .audio(clip.id), pixelsPerSecond: pixelsPerSecond,
                                       dragStarted: dragStarted, dragEnded: dragEnded)
            .accessibilityLabel("Audio: \(editor.media(clip.mediaID)?.name ?? "Audio"), at \(timecode(clip.start))")
            .contextMenu { TimelineClipMenu(editor: editor, id: clip.id, video: false) { showSettings = true } }
            .popover(isPresented: $showSettings) { InspectorView(editor: editor).frame(width: 310, height: 540) }
            .onChange(of: dragging) { _, active in
                if !active { finishMove() }
            }
            .onDisappear { finishMove() }
    }

    private func move(_ translation: Double) {
        if dragStart == nil {
            dragStart = clip.start
            dragStarted()
            editor.setTimelineSelection(.audio(clip.id))
            editor.beginVolumeGesture()
        }
        guard let dragStart else { return }
        editor.moveTimelineClip(.audio(clip.id), to: dragStart + translation / pixelsPerSecond)
    }

    private func finishMove() {
        horizontalDrag = nil
        guard dragStart != nil else { return }
        dragStart = nil
        dragEnded()
    }
}