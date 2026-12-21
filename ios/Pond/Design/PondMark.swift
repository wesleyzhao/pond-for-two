import SwiftUI

/// Pond's own glyph: a ring cut by the app icon's waterline, with the icon's three ripples
/// under it. Filled while the switcher is open: the water becomes one solid half with the
/// ripples cut out of it.
///
/// Drawn from the measures of docs/design/visual.md, section 8, on a 24-unit square. It is a
/// shape and not an image asset so that it takes the colour around it, as the heart beside it
/// does, and scales to whatever frame it is given; the frame is square.
struct PondMark: View {
    var isFilled = false

    var body: some View {
        ZStack {
            if isFilled {
                PondMarkPart(piece: .water)
                PondMarkPart(piece: .arc)
            } else {
                PondMarkPart(piece: .ring)
                PondMarkPart(piece: .waterline)
                PondMarkPart(piece: .ripples)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// One piece of the mark as an outline to fill. The pieces are drawn one by one and not
/// joined into one path: where two stroked outlines cross, a single path can cancel itself
/// and leave a hole.
private struct PondMarkPart: Shape {
    enum Piece {
        case ring, waterline, ripples, water, arc
    }

    let piece: Piece

    func path(in rect: CGRect) -> Path {
        let unit = min(rect.width, rect.height) / 24
        let origin = CGPoint(x: rect.midX - 12 * unit, y: rect.midY - 12 * unit)
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: origin.x + x * unit, y: origin.y + y * unit)
        }
        let wide = StrokeStyle(lineWidth: 1.8 * unit, lineCap: .round)
        let thin = StrokeStyle(lineWidth: 1.6 * unit, lineCap: .round)

        // Two short strokes side by side and one centred below them.
        var ripples = Path()
        for (from, to, y) in [(7.0, 10.6, 16.0), (13.4, 17.0, 16.0), (10.2, 13.8, 19.0)] {
            ripples.move(to: point(from, y))
            ripples.addLine(to: point(to, y))
        }

        switch piece {
        case .ring:
            var ring = Path()
            ring.addEllipse(in: CGRect(origin: point(2.4, 2.4), size: CGSize(width: 19.2 * unit, height: 19.2 * unit)))
            return ring.strokedPath(wide)
        case .waterline:
            var line = Path()
            line.move(to: point(2.6, 12.6))
            line.addLine(to: point(21.4, 12.6))
            return line.strokedPath(wide)
        case .ripples:
            return ripples.strokedPath(thin)
        case .water:
            // The half disc below the waterline, as far out as the ring's outer edge.
            var water = Path()
            water.move(to: point(22.1, 12.6))
            water.addArc(center: point(12, 12.6), radius: 10.1 * unit, startAngle: .degrees(0), endAngle: .degrees(180), clockwise: false)
            water.closeSubpath()
            return water.subtracting(ripples.strokedPath(thin))
        case .arc:
            // The upper half of the ring, lifted a little so a clear band is left as the waterline.
            var arc = Path()
            arc.addArc(center: point(12, 11.8), radius: 9.6 * unit, startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
            return arc.strokedPath(wide)
        }
    }
}
