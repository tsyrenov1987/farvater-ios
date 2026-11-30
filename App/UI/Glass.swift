import SwiftUI

/// The ledger's surfaces: ruled panels with hairline edges and nearly square corners. Liquid Glass stays where the
/// system draws it (tab bar, sheets, toolbars on iOS 26); the app's own content is ink on paper.
extension View {
    /// A panel of rows or a card: a faint fill inside a hairline frame.
    func panel(_ radius: CGFloat = Radius.lg) -> some View {
        background(Palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Palette.outlineVariant, lineWidth: 1))
    }

    /// The main action is filled with ink, the ones beside it are drawn in outline.
    func actionStyle(prominent: Bool) -> some View { buttonStyle(LedgerButtonStyle(prominent: prominent)) }

    /// The tab bar steps aside while a screen scrolls down (iOS 26).
    @ViewBuilder func minimizingTabBar() -> some View {
        if #available(iOS 26.0, *) {
            tabBarMinimizeBehavior(.onScrollDown)
        } else {
            self
        }
    }
}

struct LedgerButtonStyle: ButtonStyle {
    let prominent: Bool
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        configuration.label
            .padding(.horizontal, 16).frame(minHeight: 44)
            .foregroundStyle(prominent ? Palette.onPrimary : Palette.primary)
            .background(prominent ? Palette.primary : Color.clear, in: shape)
            .overlay { if !prominent { shape.strokeBorder(Palette.primary.opacity(0.55), lineWidth: 1) } }
            .contentShape(shape)
            .opacity(enabled ? (configuration.isPressed ? 0.72 : 1) : 0.4)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// One line of a ledger that leads somewhere: a title, a short detail in figures, an arrow.
struct LinkRow: View {
    let symbol: String
    let title: String
    var detail: String?
    var chevron = true
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                // At accessibility sizes the title needs the room: long words would break mid-word.
                if !typeSize.isAccessibilitySize {
                    Image(systemName: symbol).symbolFont(14, .regular).foregroundStyle(Palette.onSurfaceVariant)
                        .frame(width: 22)
                }
                Text(title).fv(.body).foregroundStyle(Palette.onSurface).frame(maxWidth: .infinity, alignment: .leading)
                if let detail, !detail.isEmpty {
                    Text(detail).fv(.metricSmall).foregroundStyle(Palette.onSurfaceVariant).lineLimit(1)
                }
                Image(systemName: chevron ? "arrow.right" : "arrow.up.right").symbolFont(13, .medium).foregroundStyle(Palette.primary)
            }
            .padding(.horizontal, 14).frame(minHeight: 52).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Rows on one ruled panel; `RowDivider` goes between them.
struct RowPanel<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) { content }.panel()
    }
}

/// The rule between two rows, edge to edge like a ledger's.
struct RowDivider: View {
    var body: some View { Rectangle().fill(Palette.outlineVariant).frame(height: 1) }
}

/// The ledger's corner marks around a plate (the live chart): four short strokes, like crop marks on a proof.
struct CropMarks: Shape {
    var length: CGFloat = 10

    func path(in r: CGRect) -> Path {
        var p = Path()
        for (x, y, dx, dy) in [(r.minX, r.minY, 1.0, 1.0), (r.maxX, r.minY, -1.0, 1.0), (r.minX, r.maxY, 1.0, -1.0), (r.maxX, r.maxY, -1.0, -1.0)] {
            p.move(to: CGPoint(x: x + dx * length, y: y))
            p.addLine(to: CGPoint(x: x, y: y))
            p.addLine(to: CGPoint(x: x, y: y + dy * length))
        }
        return p
    }
}

/// A ticket's outline: notches cut into both sides where it tears off the roll.
struct TicketShape: Shape {
    var notch: CGFloat = 7
    /// Where the notches sit, from the top, as a share of the height.
    var at: CGFloat = 0.5
    var radius: CGFloat = Radius.lg

    func path(in r: CGRect) -> Path {
        let y = r.minY + r.height * at
        var p = Path()
        p.move(to: CGPoint(x: r.minX + radius, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - radius, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY + radius), control: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: y - notch))
        p.addArc(center: CGPoint(x: r.maxX, y: y), radius: notch, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: true)
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - radius))
        p.addQuadCurve(to: CGPoint(x: r.maxX - radius, y: r.maxY), control: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX + radius, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.maxY - radius), control: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: y + notch))
        p.addArc(center: CGPoint(x: r.minX, y: y), radius: notch, startAngle: .degrees(90), endAngle: .degrees(-90), clockwise: true)
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + radius))
        p.addQuadCurve(to: CGPoint(x: r.minX + radius, y: r.minY), control: CGPoint(x: r.minX, y: r.minY))
        p.closeSubpath()
        return p
    }
}
