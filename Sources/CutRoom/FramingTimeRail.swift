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
    var selectBoundary: ((Double) -> Void)?
    var beginDragging: (() -> Void)?
    @State private var draggingID: UUID?
    @State private var draggingTime: Double?

    private var points: [FramingKeyframe] {
        clip.visibleFramingKeyframes
    }

    var body: some View {
        GeometryReader { geometry in
            let hitWidth = min(16, max(1, geometry.size.width))
            let width = max(0, geometry.size.width - hitWidth)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.25)).frame(height: 3).padding(.horizontal, hitWidth / 2)
                if let seek {
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                            seek(min(clip.duration, max(0, (value.location.x - hitWidth / 2) / max(1, width) * clip.duration)))
                        })
                        .accessibilityLabel("Framing time within clip")
                        .accessibilityValue(timecode(cursor ?? 0))
                        .accessibilityAdjustableAction { direction in
                            seek(min(clip.duration, max(0, (cursor ?? 0) + (direction == .increment ? 0.1 : -0.1))))
                        }
                }
                if let cursor {
                    Rectangle().fill(Color.white).frame(width: 2, height: 24)
                        .offset(x: max(0, hitWidth / 2 - 1 + min(1, max(0, cursor / clip.duration)) * width))
                        .allowsHitTesting(false)
                }
                if let selectBoundary {
                    ForEach([clip.sourceIn, clip.sourceOut], id: \.self) { time in
                        if !points.contains(where: { abs($0.time - time) < 0.000001 }) {
                            Button { selectBoundary(time) } label: {
                                Circle().fill(studioAccent).frame(width: min(10, hitWidth), height: 10)
                                    .frame(width: hitWidth, height: 28).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                                .offset(x: min(1, max(0, clip.clipTime(atSourceTime: time) / max(0.0001, clip.duration))) * width)
                                .accessibilityLabel(time == clip.sourceIn ? "Start framing point" : "End framing point")
                                .help("Click to edit this boundary frame.")
                        }
                    }
                }
                ForEach(points) { point in
                    let time = draggingID == point.id ? (draggingTime ?? point.time) : point.time
                    let linkLabel = editor.framingLinkLabel(clip, point: point)
                    let linked = linkLabel != nil
                    Circle().fill(editor.selectedFramingID == point.id ? Color.yellow : studioAccent)
                        .overlay(Circle().stroke(linked ? Color.white : Color.clear, lineWidth: 2))
                        .frame(width: min(10, hitWidth), height: 10).frame(width: hitWidth, height: 28).contentShape(Rectangle())
                        .offset(x: min(1, max(0, clip.clipTime(atSourceTime: time) / max(0.0001, clip.duration))) * width)
                        .zIndex(abs(point.time - clip.sourceOut) < 0.000001 ? 1 : 0)
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                guard abs(value.translation.width) > 3, let range = moveRange(point) else { return }
                                if draggingID == nil { beginDragging?() }
                                draggingID = point.id
                                let clipTime = clip.clipTime(atSourceTime: point.time) + value.translation.width / max(1, width) * clip.duration
                                let sourceTime = clip.sourceTime(atClipTime: clipTime)
                                draggingTime = min(range.upperBound, max(range.lowerBound, sourceTime))
                            }
                            .onEnded { _ in
                                if draggingID == point.id, let time = draggingTime {
                                    editor.moveFramingPoint(clip.id, keyframeID: point.id, time: time)
                                } else { select(point) }
                                draggingID = nil; draggingTime = nil
                            })
                        .help("\(linkLabel ?? "Frame") at \(timecode(clip.clipTime(atSourceTime: time))). Drag to move; endpoints stay fixed.")
                        .accessibilityElement().accessibilityLabel("\(linkLabel ?? "Framing point") at \(timecode(clip.clipTime(atSourceTime: time)))")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { select(point) }
                        .accessibilityAdjustableAction { direction in
                            guard let range = moveRange(point) else { return }
                            beginDragging?()
                            let clipTime = clip.clipTime(atSourceTime: point.time) + (direction == .increment ? 0.1 : -0.1)
                            editor.moveFramingPoint(clip.id, keyframeID: point.id,
                                                    time: min(range.upperBound, max(range.lowerBound, clip.sourceTime(atClipTime: clipTime))))
                        }
                }
            }.frame(width: max(0, geometry.size.width), height: geometry.size.height, alignment: .leading)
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
