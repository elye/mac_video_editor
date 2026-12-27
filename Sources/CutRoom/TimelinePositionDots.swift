import SwiftUI

struct TimelineContentFramingIndicator: View {
    let active: Bool

    var body: some View {
        if active {
            Image(systemName: "viewfinder")
                .foregroundStyle(.yellow)
                .accessibilityLabel("Advanced Content Framing active")
                .help("Advanced Content Framing active")
        }
    }
}

struct TimelinePositionDot: Identifiable {
    let id: UUID
    let fraction: Double
}

struct TimelinePositionDots: View {
    let dots: [TimelinePositionDot]
    let selectedID: UUID?
    let duration: Double
    let select: (UUID) -> Void
    let move: (UUID, Double) -> Void
    @State private var drag: (id: UUID, fraction: Double)?

    var body: some View {
        GeometryReader { geometry in
            let hitWidth = min(16, max(1, geometry.size.width))
            let width = max(0, geometry.size.width - hitWidth)
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.25)).frame(height: 3).padding(.horizontal, hitWidth / 2)
                    .allowsHitTesting(false)
                ForEach(dots) { dot in
                    let fraction = drag.flatMap { $0.id == dot.id ? $0.fraction : nil } ?? dot.fraction
                    Circle().fill(selectedID == dot.id ? Color.yellow : studioAccent)
                        .frame(width: min(10, hitWidth), height: 10)
                        .frame(width: hitWidth, height: 28).contentShape(Rectangle())
                        .offset(x: min(1, max(0, fraction)) * width)
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                guard dot.fraction > 0, dot.fraction < 1, abs(value.translation.width) > 3 else { return }
                                drag = (dot.id, bounded(dot, dot.fraction + value.translation.width / max(1, width)))
                            }.onEnded { _ in
                                if let drag, drag.id == dot.id { move(dot.id, drag.fraction) }
                                else { select(dot.id) }
                                drag = nil
                            })
                        .help("\(dot.fraction == 0 ? "Start" : dot.fraction == 1 ? "End" : "Frame") at \(timecode(fraction * duration)). Drag intermediate dots to retime.")
                        .accessibilityLabel("Position frame at \(timecode(fraction * duration))")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { select(dot.id) }
                        .accessibilityAdjustableAction { direction in
                            guard dot.fraction > 0, dot.fraction < 1 else { return }
                            move(dot.id, bounded(dot, dot.fraction + (direction == .increment ? 0.1 : -0.1) / duration))
                        }
                }
            }.frame(height: geometry.size.height)
        }.frame(minHeight: 28)
    }

    private func bounded(_ dot: TimelinePositionDot, _ fraction: Double) -> Double {
        let gap = 1.0 / 600 / duration
        let lower = dots.last { $0.fraction < dot.fraction }.map { min(dot.fraction, $0.fraction + gap) } ?? 0
        let upper = dots.first { $0.fraction > dot.fraction }.map { max(dot.fraction, $0.fraction - gap) } ?? 1
        return min(upper, max(lower, fraction))
    }
}
