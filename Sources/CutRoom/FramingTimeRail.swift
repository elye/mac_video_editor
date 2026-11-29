import AppKit
import SwiftUI
import CutRoomCore

struct FramingControlProbe: NSViewRepresentable {
    let update: (NSView) -> Void
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) { update(view) }
}

struct FramingTimeRail: View {
    @ObservedObject var editor: EditorStore
    let clip: Clip
    var cursor: Double?
    let select: (FramingKeyframe) -> Void
    var seek: ((Double) -> Void)?
    @State private var draggingID: UUID?
    @State private var draggingTime: Double?

    private var points: [FramingKeyframe] {
        (clip.framingKeyframes ?? []).filter { $0.time >= clip.sourceIn && $0.time <= clip.sourceOut }.sorted { $0.time < $1.time }
    }

    var body: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width - 16)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.25)).frame(height: 3).padding(.horizontal, 8)
                if let seek {
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                            seek(min(clip.duration, max(0, (value.location.x - 8) / width * clip.duration)))
                        })
                        .accessibilityLabel("Framing time within clip")
                        .accessibilityValue(timecode(cursor ?? 0))
                        .accessibilityAdjustableAction { direction in
                            seek(min(clip.duration, max(0, (cursor ?? 0) + (direction == .increment ? 0.1 : -0.1))))
                        }
                }
                if let cursor {
                    Rectangle().fill(Color.white).frame(width: 2, height: 24)
                        .offset(x: 8 + min(1, max(0, cursor / clip.duration)) * width)
                        .allowsHitTesting(false)
                }
                ForEach(points) { point in
                    let time = draggingID == point.id ? (draggingTime ?? point.time) : point.time
                    let linked = editor.project.framingLinkPeerCount(clipID: clip.id, keyframeID: point.id) > 0
                    Circle().fill(editor.selectedFramingID == point.id ? Color.yellow : studioAccent)
                        .overlay(Circle().stroke(linked ? Color.white : Color.clear, lineWidth: 2))
                        .frame(width: 10, height: 10).frame(width: 16, height: 28).contentShape(Rectangle())
                        .offset(x: (time - clip.sourceIn) / (clip.sourceOut - clip.sourceIn) * width)
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                guard abs(value.translation.width) > 3, let range = moveRange(point) else { return }
                                draggingID = point.id
                                draggingTime = min(range.upperBound, max(range.lowerBound, point.time + value.translation.width / width * (clip.sourceOut - clip.sourceIn)))
                            }
                            .onEnded { _ in
                                if draggingID == point.id, let time = draggingTime {
                                    editor.moveFramingPoint(clip.id, keyframeID: point.id, time: time)
                                } else { select(point) }
                                draggingID = nil; draggingTime = nil
                            })
                        .help("\(linked ? "Linked frame" : "Frame") at \(timecode((time - clip.sourceIn) / clip.speed)). Drag to move; endpoints stay fixed.")
                        .accessibilityElement().accessibilityLabel("Framing point at \(timecode((time - clip.sourceIn) / clip.speed))")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { select(point) }
                        .accessibilityAdjustableAction { direction in
                            guard let range = moveRange(point) else { return }
                            editor.moveFramingPoint(clip.id, keyframeID: point.id,
                                                    time: min(range.upperBound, max(range.lowerBound, point.time + (direction == .increment ? 0.1 : -0.1) * clip.speed)))
                        }
                }
            }.frame(height: geometry.size.height)
        }.frame(minHeight: 28)
        .background {
            if cursor != nil && ProcessInfo.processInfo.arguments.contains("--smoke-test") {
                FramingControlProbe { NativeSmoke.framingRailView = $0 }
            }
        }
    }

    private func moveRange(_ point: FramingKeyframe) -> ClosedRange<Double>? {
        guard abs(point.time - clip.sourceIn) > 0.000001, abs(point.time - clip.sourceOut) > 0.000001,
              let index = points.firstIndex(where: { $0.id == point.id }), index > 0, index + 1 < points.count else { return nil }
        let lower = points[index - 1].time + 0.0001
        let upper = points[index + 1].time - 0.0001
        return lower < upper ? lower...upper : nil
    }
}
