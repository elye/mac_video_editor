import AVKit
import CutRoomCore
import SwiftUI

struct MoviePreviewSurface: NSViewRepresentable {
    @ObservedObject var editor: EditorStore

    func makeNSView(context: Context) -> MoviePreviewHost { MoviePreviewHost() }
    func updateNSView(_ view: MoviePreviewHost, context: Context) { view.update(editor) }
}

final class MoviePreviewHost: NSView {
    private let movie = AVPlayerView()
    private let titles = TextPreviewOverlayView()
    private let art = ArtPreviewOverlayView()
    private var canvas = CGSize.zero

    override init(frame: NSRect) {
        super.init(frame: frame)
        movie.controlsStyle = .none
        movie.videoGravity = .resizeAspect
        movie.allowsVideoFrameAnalysis = false
        addSubview(movie)
        addSubview(titles)
        addSubview(art)
    }

    required init?(coder: NSCoder) { nil }

    func update(_ editor: EditorStore) {
        if movie.player !== editor.player { movie.player = editor.player }
        let size = editor.sourceName == nil ? CGSize(width: editor.project.format.width, height: editor.project.format.height) : .zero
        if size != canvas {
            canvas = size
            needsLayout = true
        }
        titles.isHidden = size == .zero
        titles.update(editor, canvas: size)
        art.isHidden = size == .zero
        art.update(editor)
    }

    override func layout() {
        super.layout()
        // The base and text share one aspect-fit rectangle, including for portrait and square movies.
        let rect = canvas == .zero ? bounds : AVMakeRect(aspectRatio: canvas, insideRect: bounds)
        movie.frame = rect
        titles.frame = rect
        art.frame = rect
    }
}
