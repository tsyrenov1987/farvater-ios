import SwiftUI
import UIKit

extension Color {
    /// A design-code colour: the night value in dark appearance, the day value in light.
    init(night: UInt32, day: UInt32) {
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(rgb: night) : UIColor(rgb: day) })
    }
}

extension UIColor {
    convenience init(rgb: UInt32) {
        self.init(
            red: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255, blue: CGFloat(rgb & 0xFF) / 255,
            alpha: 1)
    }
}

/// The design code's text styles (tokens.json, type). Numbers with units are always metrics (Martian Mono).
enum FvStyle {
    case stateLabel, display, headline, title, body, bodySmall, label, caption, metricLarge, metric, metricSmall
    case appTitle, railTag, connectLabel, metricMedium, chipLabel

    fileprivate var spec: (mono: Bool, size: CGFloat, weight: CGFloat, line: CGFloat, tracking: CGFloat, relative: UIFont.TextStyle) {
        switch self {
        case .stateLabel: return (true, 11, 600, 14, 0.08, .caption1)
        case .display: return (false, 40, 700, 42, -0.03, .largeTitle)
        case .headline: return (false, 26, 650, 32, -0.01, .title1)
        case .title: return (false, 20, 600, 26, 0, .title3)
        case .body: return (false, 16, 400, 24, 0, .body)
        case .bodySmall: return (false, 14, 400, 20, 0, .subheadline)
        case .label: return (false, 14, 600, 20, 0.01, .subheadline)
        case .caption: return (false, 12, 500, 16, 0.01, .caption1)
        case .metricLarge: return (true, 30, 600, 34, 0, .title1)
        case .metric: return (true, 13, 500, 18, 0, .footnote)
        case .metricSmall: return (true, 11, 500, 14, 0.02, .caption2)
        case .appTitle: return (false, 22, 700, 28, -0.02, .title2)
        case .railTag: return (true, 10, 500, 14, 0.04, .caption2)
        case .connectLabel: return (false, 18, 600, 24, 0.01, .headline)
        case .metricMedium: return (true, 16, 500, 20, 0, .callout)
        case .chipLabel: return (true, 11, 500, 14, 0.04, .caption1)
        }
    }

    /// The face at its design size, before Dynamic Type.
    fileprivate var base: UIFont {
        let s = spec
        // Variable fonts default to their lightest master (Geologica: Thin), so every face names its axes.
        var axes: [NSNumber: CGFloat] = [FvFonts.weightAxis: s.weight]
        if s.mono { axes[FvFonts.widthAxis] = 87.5 }
        let descriptor = UIFontDescriptor(fontAttributes: [
            .name: s.mono ? FvFonts.mono : FvFonts.sans,
            UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): axes,
        ])
        return UIFont(descriptor: descriptor, size: s.size)
    }

    func font(_ size: DynamicTypeSize) -> UIFont {
        UIFontMetrics(forTextStyle: spec.relative)
            .scaledFont(for: base, compatibleWith: UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size)))
    }

    var tracking: CGFloat { spec.tracking }
    var lineHeight: CGFloat { spec.line }
    var designSize: CGFloat { spec.size }
}

enum FvFonts {
    static let sans = "Geologica-Thin"
    static let mono = "MartianMono-SemiExpandedRegular"
    static let weightAxis = NSNumber(value: 0x7767_6874)  // 'wght'
    static let widthAxis = NSNumber(value: 0x7764_7468)  // 'wdth'
}

private struct FvText: ViewModifier {
    let style: FvStyle
    @Environment(\.dynamicTypeSize) private var size

    func body(content: Content) -> some View {
        let f = style.font(size)
        let scale = f.pointSize / style.designSize
        content
            .font(Font(f))
            .tracking(style.tracking * f.pointSize)
            .lineSpacing(max(0, style.lineHeight * scale - f.lineHeight))
    }
}

extension View {
    func fv(_ style: FvStyle) -> some View { modifier(FvText(style: style)) }
}

/// Corner radii of the design code: the ledger has nearly square corners.
enum Radius {
    static let xs: CGFloat = 2
    static let sm: CGFloat = 3
    static let md: CGFloat = 4
    static let lg: CGFloat = 6
    static let xl: CGFloat = 8
}

/// An SF Symbol at a design size that grows with Dynamic Type, like the text beside it.
private struct ScaledSymbol: ViewModifier {
    @ScaledMetric var size: CGFloat
    let weight: Font.Weight

    func body(content: Content) -> some View { content.font(.system(size: size, weight: weight)) }
}

extension View {
    func symbolFont(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> some View {
        modifier(ScaledSymbol(size: size, weight: weight))
    }
}
