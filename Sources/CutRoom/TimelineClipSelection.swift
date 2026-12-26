import SwiftUI

private struct TimelineClipSelectionStyle: ViewModifier {
    @ObservedObject var editor: EditorStore
    let selection: TimelineClipSelection
    let tint: Color

    func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(editor.navigableTimelineSelection == selection ? Color.yellow : tint, lineWidth: 2)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .onTapGesture { editor.selectTimelineClip(selection) }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { editor.selectTimelineClip(selection) }
    }
}

extension View {
    func timelineClipSelection(editor: EditorStore, selection: TimelineClipSelection, tint: Color) -> some View {
        modifier(TimelineClipSelectionStyle(editor: editor, selection: selection, tint: tint))
    }
}
