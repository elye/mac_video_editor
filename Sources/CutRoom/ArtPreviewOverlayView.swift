import AppKit
import CutRoomCore

final class ArtPreviewOverlayView: NSView {
    private weak var editor: EditorStore?
    private var drag: (id: UUID, key: UUID, start: CGPoint, original: ArtPose)?
    override var isFlipped: Bool { true }

    func update(_ editor: EditorStore) {
        self.editor = editor
        if let drag, editor.selectedOverlayID != drag.id || editor.locked { self.drag = nil }
        needsDisplay = true
    }

    private var selection: (OverlayClip, ArtPose)? {
        guard let editor, !editor.locked, let overlay = editor.selectedOverlay, overlay.gifAnimation != nil,
              editor.previewPresentationTime >= overlay.start,
              editor.previewPresentationTime < overlay.start + overlay.duration else { return nil }
        let fraction = (editor.previewPresentationTime - overlay.start) / overlay.duration
        return (overlay, editor.artPoseDraft ?? overlay.artPose(at: fraction))
    }

    private func path(_ pose: ArtPose) -> NSBezierPath {
        let center = CGPoint(x: (pose.x + pose.width / 2) * bounds.width,
                             y: (pose.y + pose.height / 2) * bounds.height)
        let w = pose.width * bounds.width / 2, h = pose.height * bounds.height / 2
        let angle = pose.rotation * .pi / 180
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: center.x + x * cos(angle) - y * sin(angle),
                    y: center.y + x * sin(angle) + y * cos(angle))
        }
        let path = NSBezierPath()
        path.move(to: point(-w, -h)); path.line(to: point(w, -h))
        path.line(to: point(w, h)); path.line(to: point(-w, h)); path.close()
        return path
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let (_, pose) = selection else { return }
        let outline = path(pose)
        NSColor.black.withAlphaComponent(0.7).setStroke(); outline.lineWidth = 3; outline.stroke()
        NSColor.systemMint.setStroke(); outline.lineWidth = 1; outline.stroke()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, let (_, pose) = selection, path(pose).contains(convert(point, from: superview)) else { return nil }
        return self
    }

    override func mouseDown(with event: NSEvent) {
        guard let editor, let (overlay, _) = selection,
              let frame = overlay.editableArtFrames.first(where: { $0.id == editor.selectedArtKeyID }) else { return }
        editor.selectArtFrame(overlay, frame: frame)
        drag = (overlay.id, frame.id, convert(event.locationInWindow, from: nil), frame.pose)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag, bounds.width > 0, bounds.height > 0 else { return }
        let point = convert(event.locationInWindow, from: nil)
        var pose = drag.original
        pose.x = min(1, max(0, pose.x + (point.x - drag.start.x) / bounds.width))
        pose.y = min(1, max(0, pose.y + (point.y - drag.start.y) / bounds.height))
        editor?.artPoseDraft = pose
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let drag else { return }
        mouseDragged(with: event)
        self.drag = nil
        guard let editor else { return }
        let pose = editor.artPoseDraft
        editor.artPoseDraft = nil
        if let pose, pose != drag.original, !editor.locked, editor.selectedOverlayID == drag.id, editor.selectedArtKeyID == drag.key {
            editor.editArtPose(pose)
        }
        needsDisplay = true
    }

    override func cancelOperation(_ sender: Any?) {
        drag = nil
        editor?.artPoseDraft = nil
        needsDisplay = true
    }
}
