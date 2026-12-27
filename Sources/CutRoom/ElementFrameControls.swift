import SwiftUI
import CutRoomCore

struct ElementFrameRail: View {
    let frames: [TimelinePositionDot]
    let selectedID: UUID?
    let duration: Double
    let cursor: Double
    let kind: String
    @Binding var drag: (id: UUID, fraction: Double)?
    let seek: (Double) -> Void
    let select: (UUID) -> Void
    let move: (UUID, Double) -> Void

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width - 16)
            ZStack(alignment: .leading) {
                Capsule().fill(.secondary.opacity(0.5)).frame(height: 3).padding(.horizontal, 8)
                Rectangle().fill(.clear).contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0).onChanged {
                    seek(min(1, max(0, ($0.location.x - 8) / width)))
                })
                Rectangle().fill(.secondary).frame(width: 2, height: 22)
                    .offset(x: 7 + width * min(1, max(0, cursor))).allowsHitTesting(false)
                ForEach(frames) { frame in
                    let fraction = drag.flatMap { $0.id == frame.id ? $0.fraction : nil } ?? frame.fraction
                    Circle().fill(selectedID == frame.id ? Color.yellow : studioAccent)
                        .frame(width: 10, height: 10).frame(width: 16, height: 28).contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("elementFrameRail"))
                            .onChanged { value in
                                guard frame.fraction > 0, frame.fraction < 1, abs(value.translation.width) > 2 else { return }
                                drag = (frame.id, bounded(frame, frame.fraction + value.translation.width / width))
                            }.onEnded { _ in
                                if let drag, drag.id == frame.id { move(frame.id, drag.fraction) }
                                else { select(frame.id) }
                                drag = nil
                            })
                        .accessibilityLabel("\(kind) frame at \(timecode(fraction * duration))")
                        .accessibilityAddTraits(.isButton).accessibilityAction { select(frame.id) }
                        .accessibilityAdjustableAction { direction in
                            move(frame.id, bounded(frame, frame.fraction + (direction == .increment ? 0.1 : -0.1) / duration))
                        }
                        .offset(x: width * fraction)
                }
            }.coordinateSpace(name: "elementFrameRail")
        }.frame(height: 28)
    }

    private func bounded(_ frame: TimelinePositionDot, _ fraction: Double) -> Double {
        let gap = min(1.0 / 600 / duration, 0.5)
        let lower = frames.last { $0.fraction < frame.fraction }.map { min(frame.fraction, $0.fraction + gap) } ?? 0
        let upper = frames.first { $0.fraction > frame.fraction }.map { max(frame.fraction, $0.fraction - gap) } ?? 1
        return min(upper, max(lower, fraction))
    }
}

struct ElementMotionCurves: View {
    let fraction: Double
    let arrive: FramingEasing
    let depart: FramingEasing
    let change: (Bool, FramingEasing) -> Void

    var body: some View {
        ForEach([true, false], id: \.self) { incoming in
            if incoming ? fraction > 0 : fraction < 1 {
                Picker(incoming ? "Motion: Arrive" : "Motion: Depart", selection: Binding(
                    get: { incoming ? arrive : depart }, set: { change(incoming, $0) })) {
                        ForEach(FramingEasing.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
            }
        }
    }
}
