import AppKit
import CoreImage
import CutRoomCore

extension NativeSmoke {
    static weak var textPreviewOverlay: TextPreviewOverlayView?
}

/// A transparent movie-sized surface. Selection chrome is painted separately from the movie pixels.
final class TextPreviewOverlayView: NSView {
    private let renderer = TextLayerRenderer()
    private let context = CIContext(options: [.cacheIntermediates: false])
    private weak var editor: EditorStore?
    private var project: Project?
    private var lyrics: [TimedLyric] = []
    private var canvas = CGSize.zero
    private var signature: Signature?
    private var selection: Selection?
    private var drag: Drag?
    private(set) var displayedImage: CGImage?
    var movePoint: CGPoint? { selection?.center }
    var zoomPoint: CGPoint? { selection?.zoomHandle }
    var rotationPoint: CGPoint? { selection?.rotationHandle }
    override var isFlipped: Bool { true }

    private struct Signature: Equatable {
        var titles: [UUID]
        var poses: [TextPresentation]
        var contentFraming: [FramingTransform]
        var tracks: [UUID]
        var cues: [UUID]
        var rasterScale: CGFloat
    }

    private enum Tool { case move, zoom, rotate }
    private struct Drag {
        var id: UUID
        var keyID: UUID
        var tool: Tool
        var start: CGPoint
        var center: CGPoint
        var previousAngle: Double
        var original: TextPose
        var draft: TextPose
    }

    func update(_ editor: EditorStore, canvas: CGSize) {
        self.editor = editor
        self.canvas = canvas
        if ProcessInfo.processInfo.arguments.contains("--smoke-test") { NativeSmoke.textPreviewOverlay = self }
        guard canvas != .zero else {
            drag = nil
            clear()
            return
        }
        if project != editor.project {
            project = editor.project
            lyrics = editor.project.timedLyrics
            signature = nil
        }
        if let drag, editor.selectedTextID != drag.id || editor.locked { self.drag = nil }
        render()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        render()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        render()
    }

    private func clear() {
        guard signature != nil || displayedImage != nil || selection != nil else { return }
        displayedImage = nil
        signature = nil
        selection = nil
        toolTip = nil
        needsDisplay = true
    }

    private func render() {
        guard let editor, let project, bounds.width > 0, bounds.height > 0, canvas != .zero else { clear(); return }
        let time = editor.previewPresentationTime
        guard time.isFinite, time >= 0, time < project.duration else { clear(); return }
        let active = project.textClips.filter { time >= $0.start && time < $0.end }
        let lines = lyrics.filter { time >= $0.start && time < $0.end }
        let frame = editor.inspectingTextFrame && !editor.isPlaying ? editor.selectedText?.editableFrames.first { $0.id == editor.selectedTextKeyID } : nil
        let override = (editor.textPoseDraft ?? frame?.pose).flatMap { pose in editor.selectedTextID.map { (id: $0, pose: pose) } }
        let poses = active.map { clip in
            clip.presentation(at: time - clip.start, poseOverride: override?.id == clip.id ? override?.pose : nil)
        }
        let scale = min(1, bounds.width * (window?.backingScaleFactor ?? 1) / canvas.width)
        let next = Signature(titles: active.map(\.id), poses: poses,
                             contentFraming: active.map { $0.contentFramingClip.framingTransform(at: time - $0.start) },
                             tracks: lines.map(\.trackID),
                             cues: lines.map(\.cue.id), rasterScale: scale)
        if signature != next {
            do {
                if let image = try renderer.image(textClips: active, lyrics: lines, at: time, canvas: canvas, poseOverride: override) {
                    let transform = CGAffineTransform(scaleX: scale, y: scale)
                    guard let raster = context.createCGImage(image.transformed(by: transform), from: CGRect(origin: .zero, size: canvas).applying(transform).integral) else {
                        throw ProjectError.invalid("Cannot display the text overlay.")
                    }
                    displayedImage = raster
                } else { displayedImage = nil }
            } catch {
                displayedImage = nil
                let message = error.localizedDescription
                DispatchQueue.main.async { [weak editor] in editor?.error = message }
            }
            signature = next
            needsDisplay = true
        }
        var nextSelection: Selection?
        if !editor.locked, let i = active.firstIndex(where: { $0.id == editor.selectedTextID }),
           let glyphs = try? renderer.bounds(for: active[i], canvas: canvas) {
            nextSelection = Selection(pose: poses[i].pose, glyphs: glyphs, canvas: canvas, view: bounds)
        }
        if nextSelection != selection {
            selection = nextSelection
            toolTip = selection == nil ? nil : "Drag the text to move it, the square to zoom, or the circle to rotate."
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if let displayedImage {
            NSImage(cgImage: displayedImage, size: bounds.size).draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        selection?.draw()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, let selection, selection.tool(at: convert(point, from: superview)) != nil else { return nil }
        return self
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let editor, !editor.locked, let clip = editor.selectedText, let selection,
              let tool = selection.tool(at: point), let key = clip.editableFrames.first(where: { $0.id == editor.selectedTextKeyID }) else { return }
        editor.selectTextFrame(clip, key: key)
        let pose = key.pose
        drag = Drag(id: clip.id, keyID: key.id, tool: tool, start: point, center: selection.center,
                    previousAngle: atan2(point.y - selection.center.y, point.x - selection.center.x), original: pose, draft: pose)
    }

    override func mouseDragged(with event: NSEvent) {
        guard var drag, bounds.width > 0, bounds.height > 0 else { return }
        let point = convert(event.locationInWindow, from: nil)
        let origin = drag.original
        var pose = origin
        switch drag.tool {
        case .move:
            pose.x = min(1, max(0, origin.x + (point.x - drag.start.x) / bounds.width))
            pose.y = min(1, max(0, origin.y + (point.y - drag.start.y) / bounds.height))
        case .zoom:
            let initial = hypot(drag.start.x - drag.center.x, drag.start.y - drag.center.y)
            let radius = hypot(point.x - drag.center.x, point.y - drag.center.y)
            pose.zoom = min(10, max(0.1, origin.zoom * radius / max(1, initial)))
        case .rotate:
            let angle = atan2(point.y - drag.center.y, point.x - drag.center.x)
            let delta = angle - drag.previousAngle
            pose.rotation = min(360, max(-360, drag.draft.rotation + atan2(sin(delta), cos(delta)) * 180 / .pi))
            drag.previousAngle = angle
        }
        drag.draft = pose
        self.drag = drag
        editor?.textPoseDraft = pose
        render()
    }

    override func mouseUp(with event: NSEvent) {
        if drag != nil { mouseDragged(with: event) }
        guard let drag else { return }
        self.drag = nil
        editor?.textPoseDraft = nil
        if drag.draft != drag.original, let editor, !editor.locked, editor.selectedTextID == drag.id, editor.selectedTextKeyID == drag.keyID {
            editor.editTextPose(drag.draft)
            update(editor, canvas: canvas)
        } else { render() }
    }

    override func cancelOperation(_ sender: Any?) {
        drag = nil
        editor?.textPoseDraft = nil
        render()
    }

    private struct Selection: Equatable {
        var center: CGPoint
        var size: CGSize
        var radians: Double
        var view: CGRect

        init(pose: TextPose, glyphs: CGSize, canvas: CGSize, view: CGRect) {
            self.view = view
            center = CGPoint(x: pose.x * view.width, y: pose.y * view.height)
            let scale = view.width / canvas.width * pose.zoom
            size = CGSize(width: max(16, glyphs.width * scale + 4), height: max(12, glyphs.height * scale + 4))
            radians = pose.rotation * .pi / 180
        }

        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: center.x + x * cos(radians) - y * sin(radians),
                    y: center.y + x * sin(radians) + y * cos(radians))
        }

        func inside(_ p: CGPoint) -> CGPoint {
            CGPoint(x: max(6, min(view.width - 6, p.x)), y: max(6, min(view.height - 6, p.y)))
        }
        var zoomHandle: CGPoint { inside(point(size.width / 2, size.height / 2)) }
        var rotationHandle: CGPoint {
            let above = point(0, -size.height / 2 - 20)
            return inside(view.insetBy(dx: 6, dy: 6).contains(above) ? above : point(0, size.height / 2 + 20))
        }
        func tool(at p: CGPoint) -> Tool? {
            if hypot(p.x - rotationHandle.x, p.y - rotationHandle.y) <= 8 { return .rotate }
            if hypot(p.x - zoomHandle.x, p.y - zoomHandle.y) <= 8 { return .zoom }
            let dx = p.x - center.x, dy = p.y - center.y
            return abs(dx * cos(radians) + dy * sin(radians)) <= size.width / 2 &&
                abs(-dx * sin(radians) + dy * cos(radians)) <= size.height / 2 ? .move : nil
        }

        func draw() {
            let w = size.width / 2, h = size.height / 2
            let path = NSBezierPath()
            path.move(to: point(-w, -h)); path.line(to: point(w, -h))
            path.line(to: point(w, h)); path.line(to: point(-w, h)); path.close()
            let top = point(0, -h), bottom = point(0, h)
            let handle = rotationHandle
            path.move(to: hypot(handle.x - top.x, handle.y - top.y) <= hypot(handle.x - bottom.x, handle.y - bottom.y) ? top : bottom)
            path.line(to: handle)
            NSColor.black.withAlphaComponent(0.7).setStroke(); path.lineWidth = 3; path.stroke()
            NSColor.systemMint.setStroke(); path.lineWidth = 1; path.stroke()
            for (p, round) in [(zoomHandle, false), (rotationHandle, true)] {
                let r = CGRect(x: p.x - 4.5, y: p.y - 4.5, width: 9, height: 9)
                let knob = round ? NSBezierPath(ovalIn: r) : NSBezierPath(rect: r)
                NSColor.systemMint.setFill(); knob.fill()
                NSColor.black.setStroke(); knob.stroke()
            }
        }
    }
}
