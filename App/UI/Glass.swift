import SwiftUI

/// Liquid Glass where the system has it (iOS 26), the design code's own surfaces before it (iOS 17–18).
extension View {
    /// A panel of rows or a card: glass on iOS 26, the container colour before.
    @ViewBuilder func panel(_ radius: CGFloat = Radius.xl - 8) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular, in: .rect(cornerRadius: radius))
        } else {
            background(Palette.surfaceContainer, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
    }

    /// The main action and the others beside it: glass buttons on iOS 26, bordered ones before.
    @ViewBuilder func actionStyle(prominent: Bool) -> some View {
        if #available(iOS 26.0, *) {
            if prominent { buttonStyle(.glassProminent) } else { buttonStyle(.glass) }
        } else {
            if prominent { buttonStyle(.borderedProminent) } else { buttonStyle(.bordered) }
        }
    }

    /// The tab bar steps aside while a screen scrolls down (iOS 26).
    @ViewBuilder func minimizingTabBar() -> some View {
        if #available(iOS 26.0, *) {
            tabBarMinimizeBehavior(.onScrollDown)
        } else {
            self
        }
    }
}

/// One line of a panel that leads somewhere: a symbol, a title, a short detail, a chevron.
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
                    Image(systemName: symbol).symbolFont(16, .semibold).foregroundStyle(Palette.primary)
                        .frame(width: 28)
                }
                Text(title).fv(.body).foregroundStyle(Palette.onSurface).frame(maxWidth: .infinity, alignment: .leading)
                if let detail, !detail.isEmpty {
                    Text(detail).fv(.caption).foregroundStyle(Palette.onSurfaceVariant).lineLimit(1)
                }
                if chevron {
                    Image(systemName: "chevron.right").symbolFont(12, .semibold).foregroundStyle(Palette.outline)
                }
            }
            .padding(.horizontal, 16).frame(minHeight: 52).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Rows on one panel; `RowDivider` goes between them.
struct RowPanel<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) { content }.panel()
    }
}

/// The hairline between two rows, from under the title on.
struct RowDivider: View {
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View { Divider().overlay(Palette.outlineVariant).padding(.leading, typeSize.isAccessibilitySize ? 16 : 56) }
}
