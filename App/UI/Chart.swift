import SwiftUI

/// What the hero's chart shows.
enum Sea { case off, loading, proving, on, failed }

/// The chart's own coordinates: a 320 × 120 stretch of sea, as in the design code.
private let chartW: CGFloat = 320
private let chartH: CGFloat = 120

/// A path in chart coordinates, scaled to the view; strokes keep their width in points.
private struct ChartShape: Shape {
    let path: Path

    func path(in rect: CGRect) -> Path {
        path.applying(CGAffineTransform(scaleX: rect.width / chartW, y: rect.height / chartH))
    }
}

private enum Sketch {
    /// The fairway: M22,96 C78,98 104,58 150,58 S228,40 298,34.
    static let route: Path = {
        var p = Path()
        p.move(to: CGPoint(x: 22, y: 96))
        p.addCurve(to: CGPoint(x: 150, y: 58), control1: CGPoint(x: 78, y: 98), control2: CGPoint(x: 104, y: 58))
        p.addCurve(to: CGPoint(x: 298, y: 34), control1: CGPoint(x: 196, y: 58), control2: CGPoint(x: 228, y: 40))
        return p
    }()

    /// Five depth contours.
    static let contours: Path = {
        var p = Path()
        for i in 0..<5 {
            var x: CGFloat = -10
            while x <= 330 {
                let y = 14 + CGFloat(i) * 24 + 7 * sin(x / 47 + CGFloat(i) * 1.7) + 4 * sin(x / 23 + CGFloat(i))
                if x < 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
                x += 10
            }
        }
        return p
    }()

    /// Port marks (red cans) to the left of the fairway going out.
    static let portMarks: Path = {
        var p = Path()
        for (x, y) in [(112.0, 32.0), (214.0, 18.0)] {
            p.addRoundedRect(in: CGRect(x: x, y: y, width: 9, height: 13), cornerSize: CGSize(width: 1.5, height: 1.5))
        }
        return p
    }()

    /// Starboard marks (green cones) to the right.
    static let starboardMarks: Path = {
        var p = Path()
        for (x, y) in [(176.0, 92.0), (86.0, 118.0)] {
            p.move(to: CGPoint(x: x, y: y))
            p.addLine(to: CGPoint(x: x + 5.5, y: y - 11))
            p.addLine(to: CGPoint(x: x + 11, y: y))
            p.closeSubpath()
        }
        return p
    }()

    static let soundings: [(String, CGFloat, CGFloat)] = [("12", 40, 30), ("18", 248, 96), ("9", 182, 22), ("21", 96, 112)]

    /// The route flattened, with the length up to each point: where the packet is at a fraction of the way.
    static let samples: [(CGPoint, CGFloat)] = {
        var pts: [CGPoint] = []
        func cubic(_ p0: CGPoint, _ c1: CGPoint, _ c2: CGPoint, _ p1: CGPoint) {
            for i in 0...60 {
                let t = CGFloat(i) / 60, u = 1 - t
                let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
                pts.append(CGPoint(x: a * p0.x + b * c1.x + c * c2.x + d * p1.x, y: a * p0.y + b * c1.y + c * c2.y + d * p1.y))
            }
        }
        cubic(CGPoint(x: 22, y: 96), CGPoint(x: 78, y: 98), CGPoint(x: 104, y: 58), CGPoint(x: 150, y: 58))
        cubic(CGPoint(x: 150, y: 58), CGPoint(x: 196, y: 58), CGPoint(x: 228, y: 40), CGPoint(x: 298, y: 34))
        var out: [(CGPoint, CGFloat)] = []
        var total: CGFloat = 0
        for (i, p) in pts.enumerated() {
            if i > 0 { total += hypot(p.x - pts[i - 1].x, p.y - pts[i - 1].y) }
            out.append((p, total))
        }
        return out
    }()

    static func point(at fraction: CGFloat) -> CGPoint {
        let target = fraction * (samples.last?.1 ?? 0)
        guard let i = samples.firstIndex(where: { $0.1 >= target }), i > 0 else { return samples.first?.0 ?? .zero }
        let (a, la) = samples[i - 1], (b, lb) = samples[i]
        let f = lb > la ? (target - la) / (lb - la) : 0
        return CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f)
    }
}

/// A stretch of chart: depth contours, soundings, buoys (IALA A), and the fairway from the device to the exit.
struct Chart: View {
    let sea: Sea
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var drawn: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let k = geo.size.width / chartW
            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in
                    for (t, x, y) in Sketch.soundings {
                        ctx.draw(
                            Text(t).font(Font(FvStyle.metricSmall.font(.large).withSize(8))).foregroundColor(Palette.onSurfaceVariant.opacity(0.45)),
                            at: CGPoint(x: x * k, y: y * k), anchor: .bottomLeading)
                    }
                }
                ChartShape(path: Sketch.contours).stroke(Palette.contour, lineWidth: 1)
                route
                ChartShape(path: Sketch.portMarks).fill(Palette.markPort)
                ChartShape(path: Sketch.starboardMarks).fill(Palette.markStarboard)
                endpoint(at: CGPoint(x: 22, y: 96), k: k, radius: 5, fill: Palette.surfaceContainerLow, ring: Palette.route)
                exit(k: k)
                if sea == .proving && !reduced { packet(k: k) }
            }
        }
        .aspectRatio(chartW / chartH, contentMode: .fit)
        .accessibilityHidden(true)
        .onAppear { drawn = sea == .on ? 1 : 0 }
        .onChange(of: sea) { _, new in
            if reduced { drawn = new == .on ? 1 : 0 } else {
                withAnimation(.spring(duration: 0.9, bounce: 0)) { drawn = new == .on ? 1 : 0 }
            }
        }
    }

    @ViewBuilder private var route: some View {
        switch sea {
        case .on:
            ChartShape(path: Sketch.route).trim(from: 0, to: drawn)
                .stroke(Palette.route, style: StrokeStyle(lineWidth: 3, lineCap: .round))
        case .failed:
            ChartShape(path: Sketch.route).stroke(Palette.error, style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [10, 7]))
        default:
            ChartShape(path: Sketch.route).stroke(Palette.outline, style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [1, 7]))
        }
    }

    private func endpoint(at p: CGPoint, k: CGFloat, radius: CGFloat, fill: Color, ring: Color) -> some View {
        Circle().fill(fill).overlay(Circle().strokeBorder(ring, lineWidth: 2))
            .frame(width: radius * 2 * k, height: radius * 2 * k)
            .position(x: p.x * k, y: p.y * k)
    }

    @ViewBuilder private func exit(k: CGFloat) -> some View {
        switch sea {
        case .on:
            Circle().fill(Palette.success).frame(width: 12 * k, height: 12 * k).position(x: 298 * k, y: 34 * k)
        case .failed:
            RoundedRectangle(cornerRadius: 2 * k).fill(Palette.error).frame(width: 12 * k, height: 12 * k).position(x: 298 * k, y: 34 * k)
        default:
            endpoint(at: CGPoint(x: 298, y: 34), k: k, radius: 6, fill: Palette.surfaceContainerLow, ring: Palette.outline)
        }
    }

    private func packet(k: CGFloat) -> some View {
        TimelineView(.animation) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6
            let p = Sketch.point(at: CGFloat(t))
            Circle().fill(Palette.primary).frame(width: 8 * k, height: 8 * k).position(x: p.x * k, y: p.y * k)
        }
    }
}

/// The mark: the fairway between a red can and a green cone, on the deep tile.
struct Mark: View {
    var body: some View {
        Canvas { ctx, size in
            let k = size.width / 72
            ctx.scaleBy(x: k, y: k)
            ctx.translateBy(x: -18, y: -18)
            ctx.fill(Path(roundedRect: CGRect(x: 18, y: 18, width: 72, height: 72), cornerRadius: 20), with: .color(Palette.brandDeep))
            var route = Path()
            route.move(to: CGPoint(x: 49, y: 82))
            route.addCurve(to: CGPoint(x: 61, y: 52), control1: CGPoint(x: 49, y: 68), control2: CGPoint(x: 61, y: 64))
            route.addCurve(to: CGPoint(x: 55, y: 27), control1: CGPoint(x: 61, y: 42), control2: CGPoint(x: 55, y: 36))
            ctx.stroke(route, with: .color(Palette.onBrandDeep), style: StrokeStyle(lineWidth: 5, lineCap: .round))
            ctx.fill(Path(CGRect(x: 34, y: 42, width: 9, height: 13)), with: .color(Palette.markPort))
            var cone = Path()
            cone.move(to: CGPoint(x: 66, y: 71))
            cone.addLine(to: CGPoint(x: 71.5, y: 60))
            cone.addLine(to: CGPoint(x: 77, y: 71))
            cone.closeSubpath()
            ctx.fill(cone, with: .color(Palette.markStarboard))
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}
