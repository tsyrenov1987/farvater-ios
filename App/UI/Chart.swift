import SwiftUI

/// What the live chart shows.
enum Sea { case off, loading, proving, on, failed }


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
