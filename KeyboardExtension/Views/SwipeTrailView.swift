import SwiftUI

/// Tracé du doigt pendant un swipe : courbe lissée avec option halo lumineux façon Pixel/Gboard.
struct SwipeTrailView: View {
    let state: KeyboardState
    let color: Color
    var glow: Bool = true

    /// Seule la fin du tracé est dessinée (la traîne).
    private static let visiblePoints = 90

    var body: some View {
        let points = Array(state.swipeTrail.suffix(Self.visiblePoints))
        Canvas { context, _ in
            guard points.count > 1 else { return }
            let last = Double(points.count - 1)
            for index in 1..<points.count {
                let prev = points[index - 1]
                let curr = points[index]
                var segment = Path()
                if index >= 2 {
                    let prevPrev = points[index - 2]
                    let mid0 = CGPoint(x: (prevPrev.x + prev.x) / 2, y: (prevPrev.y + prev.y) / 2)
                    let mid1 = CGPoint(x: (prev.x + curr.x) / 2, y: (prev.y + curr.y) / 2)
                    segment.move(to: mid0)
                    segment.addQuadCurve(to: mid1, control: prev)
                } else {
                    segment.move(to: prev)
                    segment.addLine(to: curr)
                }
                let progress = Double(index) / last
                if glow {
                    context.stroke(
                        segment,
                        with: .color(color.opacity(0.10 + 0.22 * progress)),
                        style: StrokeStyle(lineWidth: 8 + 10 * progress, lineCap: .round, lineJoin: .round)
                    )
                }
                context.stroke(
                    segment,
                    with: .color(color.opacity(0.28 + 0.72 * progress)),
                    style: StrokeStyle(lineWidth: 3 + 5 * progress, lineCap: .round, lineJoin: .round)
                )
            }
        }
        .allowsHitTesting(false)
    }
}
