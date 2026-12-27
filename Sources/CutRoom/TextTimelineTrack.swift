import SwiftUI
import CutRoomCore

struct TimelineTrackHint: View {
    static let background = Color.purple.opacity(0.05)
    static let rowHeight = 32.0
    let title: String
    let width: Double
    var color: Color? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) { Label(title, systemImage: "plus") }
            .buttonStyle(.borderless).font(.caption).padding(.leading, 6)
            .frame(width: width, height: Self.rowHeight, alignment: .leading)
            .background(color.map(TimelinePalette.lane) ?? Self.background)
    }
}

struct TextTimelineTrack: View {
    @ObservedObject var editor: EditorStore
    let rows: [[TextClip]]
    let pixelsPerSecond: Double
    let width: Double
    static let rowHeight = 80.0
    var resizeStarted: () -> Void = {}
    var resizeEnded: () -> Void = {}
    @State private var draggedID: UUID?
    @State private var translation = 0.0

    static func rows(for clips: [TextClip]) -> [[TextClip]] {
        TextClip.timelineRows(clips)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if rows.isEmpty {
                TimelineTrackHint(title: "Add Text at Playhead", width: width, color: TimelinePalette.text, action: editor.addText)
            }
            ForEach(rows.indices, id: \.self) { index in
                ZStack(alignment: .leading) {
                    ForEach(rows[index]) { clip in
                        let duration = draggedID == clip.id ? min(clip.duration, editor.timelineVideoEnd ?? clip.duration) : clip.duration
                        let start = draggedID == clip.id
                            ? editor.clampedTimelineStart(clip.start + translation / pixelsPerSecond, duration: duration)
                            : clip.start
                        HStack(spacing: 0) {
                            Color.clear.frame(width: start * pixelsPerSecond).allowsHitTesting(false)
                            VStack(spacing: 0) {
                                HStack(spacing: 4) {
                                    Text(clip.text.isEmpty ? "Text" : clip.text).lineLimit(1)
                                    Spacer(minLength: 0)
                                    TimelineContentFramingIndicator(active: clip.contentFramingClip.hasVisibleFramingChanges)
                                }.font(.caption).padding(.horizontal, 8).frame(height: 26)
                                if clip.clipAnimation == nil && clip.hasLegacyTextEffects {
                                    Text("Legacy frame animation")
                                        .font(.system(size: 9)).lineLimit(1).frame(height: 16).padding(.horizontal, 8)
                                } else {
                                    TimelineAnimationSummary(animation: clip.clipAnimation ?? .noEffects)
                                }
                                TimelinePositionDots(dots: clip.editableFrames.map {
                                    TimelinePositionDot(id: $0.id, fraction: $0.time / clip.duration)
                                }, selectedID: editor.selectedTextID == clip.id ? editor.selectedTextKeyID : nil,
                                   duration: clip.duration, select: { id in
                                    if let key = clip.editableFrames.first(where: { $0.id == id }) { editor.selectTextFrame(clip, key: key) }
                                }, move: { id, fraction in
                                    if let key = clip.editableFrames.first(where: { $0.id == id }) {
                                        editor.moveTextFrame(clip, key: key, to: fraction * clip.duration)
                                    }
                                }).frame(height: 28).padding(.horizontal, 3)
                            }
                            .frame(width: max(1, duration * pixelsPerSecond), height: Self.rowHeight - 8)
                            .background(TimelinePalette.clip(TimelinePalette.text), in: RoundedRectangle(cornerRadius: 4))
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .timelineClipSelection(editor: editor, selection: .text(clip.id), tint: TimelinePalette.text.opacity(0.65))
                            .contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("timeline"))
                                .onChanged { value in
                                    if draggedID != clip.id { editor.setTimelineSelection(.text(clip.id), at: value.location.x / pixelsPerSecond) }
                                    draggedID = clip.id
                                    translation = value.translation.width
                                }
                                .onEnded { value in
                                    draggedID = nil; translation = 0
                                    if abs(value.translation.width) < 3 { editor.selectText(clip.id, at: value.location.x / pixelsPerSecond) }
                                    else { editor.moveText(clip.id, to: max(0, clip.start + value.translation.width / pixelsPerSecond)) }
                                })
                            .timelineClipResizeHandles(editor: editor, selection: .text(clip.id), pixelsPerSecond: pixelsPerSecond,
                                                       dragStarted: resizeStarted, dragEnded: resizeEnded)
                            .accessibilityLabel("Text: \(clip.text), at \(timecode(clip.start))")
                            .help("Click to edit text; drag to move it. \(timecode(clip.start)) – \(timecode(clip.start + clip.duration))")
                            .background {
                                if ProcessInfo.processInfo.arguments.contains("--smoke-test") {
                                    FramingControlProbe { NativeSmoke.textStrips[clip.id] = $0 }
                                }
                            }
                            .overlay(alignment: .leading) {
                                TimelineView.ClipEdge(target: .leadingEdge(.text(clip.id)), selected: editor.selectedTextID == clip.id)
                            }
                            .overlay(alignment: .trailing) {
                                TimelineView.ClipEdge(target: .trailingEdge(.text(clip.id)), selected: editor.selectedTextID == clip.id)
                            }
                            .overlay(alignment: .leading) {
                                TimelineView.ClipEdge(target: .playbackEdge(.text(clip.id)), selected: editor.selectedTextID == clip.id)
                                    .offset(x: (min(editor.project.duration, clip.end) - clip.start) * pixelsPerSecond)
                            }
                            .background { TimelineView.ClipFrame(selection: .text(clip.id)) }
                            .id(TimelineView.ClipScrollTarget.clip(.text(clip.id)))
                            Spacer(minLength: 0).allowsHitTesting(false)
                        }.frame(width: width, height: Self.rowHeight, alignment: .leading)
                            .timelineDropHighlight(rows[index].contains { $0.id == draggedID })
                    }
                }.frame(width: width, height: Self.rowHeight, alignment: .leading)
            }
        }.frame(width: width, alignment: .leading)
            .background(rows.isEmpty ? Color.clear : TimelinePalette.lane(TimelinePalette.text)).clipped()
            .overlay {
                TextTrackMenu { point in
                    let time = max(0, point.x / pixelsPerSecond)
                    let row = Int(floor(point.y / Self.rowHeight))
                    let stripY = point.y - Double(row) * Self.rowHeight
                    let clip = rows.indices.contains(row) && (4..<(Self.rowHeight - 4)).contains(stripY)
                        ? rows[row].first { $0.start <= time && time < $0.end } : nil
                    let menu = NSMenu()
                    menu.autoenablesItems = false
                    if let clip {
                        menu.addTextAction("Edit Text") { editor.selectText(clip.id, at: time) }
                        menu.addTextAction("Add Frame Here") { editor.addTextFrame(clip.id, at: time - clip.start) }
                        menu.addTextAction("Split Text Here", enabled: editor.canSplitText(clip, at: time)) { editor.splitText(clip.id, at: time) }
                        menu.addTextAction("Duplicate Text") { editor.duplicateText(clip.id) }
                        menu.addItem(.separator())
                        menu.addTextAction("Delete Text") { editor.deleteText(clip.id) }
                    } else {
                        menu.addTextAction("Add Text Here", enabled: editor.sourceName == nil && (editor.project.clips.isEmpty || time < editor.project.duration)) {
                            editor.addText(at: time)
                        }
                    }
                    return menu
                }
            }
    }
}

private final class TextMenuItem: NSMenuItem {
    var performAction: (() -> Void)?
    @objc func performTextAction() { performAction?() }
}

private extension NSMenu {
    func addTextAction(_ title: String, enabled: Bool = true, action: @escaping () -> Void) {
        let item = TextMenuItem(title: title, action: #selector(TextMenuItem.performTextAction), keyEquivalent: "")
        item.target = item
        item.performAction = action
        item.isEnabled = enabled
        addItem(item)
    }
}

private struct TextTrackMenu: NSViewRepresentable {
    let makeMenu: (CGPoint) -> NSMenu

    final class Surface: NSView {
        var makeMenu: ((CGPoint) -> NSMenu)?
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent,
                  event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control)) else { return nil }
            return super.hitTest(point)
        }
        override func menu(for event: NSEvent) -> NSMenu? {
            makeMenu?(convert(event.locationInWindow, from: nil))
        }
    }

    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ view: Surface, context: Context) {
        view.makeMenu = makeMenu
        if ProcessInfo.processInfo.arguments.contains("--smoke-test") { NativeSmoke.textMenuView = view }
    }
}
