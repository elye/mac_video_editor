import AppKit
import SwiftUI

struct TimelineResizeGrip: View {
    @State private var hovered = false

    var body: some View {
        RoundedRectangle(cornerRadius: 2).fill(Color.yellow).frame(width: 7)
            .overlay(Rectangle().fill(.black.opacity(0.5)).frame(width: 1, height: 20))
            .onContinuousHover { phase in
                switch phase {
                case .active:
                    if !hovered {
                        hovered = true
                        NSCursor.resizeLeftRight.push()
                    } else { NSCursor.resizeLeftRight.set() }
                case .ended:
                    if hovered {
                        hovered = false
                        NSCursor.pop()
                    }
                }
            }
            .onDisappear {
                if hovered {
                    hovered = false
                    NSCursor.pop()
                }
            }
    }
}

private struct TimelineResizeHandle: View {
    @ObservedObject var editor: EditorStore
    let selection: TimelineClipSelection
    let leading: Bool
    let pixelsPerSecond: Double
    let dragStarted: () -> Void
    let dragEnded: () -> Void
    @State private var origin: ClosedRange<Double>?
    @GestureState private var dragging = false

    var body: some View {
        TimelineResizeGrip()
            .help(leading ? "Drag to trim or extend the start" : "Drag to trim or extend the end")
            .accessibilityLabel(leading ? "Resize clip start" : "Resize clip end")
            .highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("timeline"))
                .updating($dragging) { _, active, _ in active = true }
                .onChanged { value in
                    if origin == nil {
                        guard let range = editor.timelineClipRange(selection) else {
                            editor.error = "Timeline clip no longer exists."
                            return
                        }
                        origin = range
                        editor.beginVolumeGesture()
                        dragStarted()
                    }
                    guard let origin, value.translation.width != 0 else { return }
                    let edge = leading ? origin.lowerBound : origin.upperBound
                    editor.resizeTimelineClip(selection, leading: leading,
                                              to: edge + value.translation.width / pixelsPerSecond)
                }
                .onEnded { _ in finish() })
            .onChange(of: dragging) { _, active in if !active { finish() } }
            .onDisappear { finish() }
            .disabled(editor.locked)
    }

    private func finish() {
        guard origin != nil else { return }
        origin = nil
        dragEnded()
    }
}

extension View {
    func timelineClipResizeHandles(editor: EditorStore, selection: TimelineClipSelection, pixelsPerSecond: Double,
                                   dragStarted: @escaping () -> Void = {}, dragEnded: @escaping () -> Void = {}) -> some View {
        self.overlay(alignment: .leading) {
            if editor.navigableTimelineSelection == selection {
                TimelineResizeHandle(editor: editor, selection: selection, leading: true, pixelsPerSecond: pixelsPerSecond,
                                     dragStarted: dragStarted, dragEnded: dragEnded)
            }
        }.overlay(alignment: .trailing) {
            if editor.navigableTimelineSelection == selection {
                TimelineResizeHandle(editor: editor, selection: selection, leading: false, pixelsPerSecond: pixelsPerSecond,
                                     dragStarted: dragStarted, dragEnded: dragEnded)
            }
        }
    }
}
