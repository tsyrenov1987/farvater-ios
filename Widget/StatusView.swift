import SwiftUI

/// The widget's face: a dot in the state's colour, the state, and when it began or was last heard.
struct StatusView: View {
    let shown: WidgetShared.Shown

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Circle().fill(tone).frame(width: 8, height: 8)
                Text(verbatim: "Farvater One").fv(.label).foregroundStyle(Palette.onSurfaceVariant)
            }
            Spacer(minLength: 0)
            Text(title).fv(.title).foregroundStyle(Palette.onSurface).lineLimit(2).minimumScaleFactor(0.8)
            ForEach(details, id: \.self) { Text($0).fv(.caption).foregroundStyle(Palette.onSurfaceVariant).lineLimit(1).minimumScaleFactor(0.7) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .widgetURL(shown == .locked ? URL(string: "farvater://account") : nil)
    }

    private var tone: Color {
        switch shown {
        case .on: Palette.success
        case .loading, .proving: Palette.tertiary
        case .locked: Palette.primary
        case .off, .stale: Palette.outline
        }
    }

    private var title: String {
        switch shown {
        case .locked: W("widget_locked")
        case .off: W("state_off")
        case .loading: W("state_loading")
        case .proving: W("state_proving")
        case .on: W("widget_on")
        case .stale: W("widget_stale")
        }
    }

    private var details: [String] {
        switch shown {
        case .locked: [W("widget_locked_hint")]
        case .off, .loading, .proving: []
        case let .on(since, checked): [W("widget_since", clock(since)), W("widget_checked", clock(checked))]
        case let .stale(checked): [W("widget_checked", clock(checked))]
        }
    }

    private func clock(_ ms: Int64) -> String {
        Date(timeIntervalSince1970: TimeInterval(ms) / 1000).formatted(date: .omitted, time: .shortened)
    }
}

/// A string from the widget's copy of the app's catalogue.
private func W(_ key: String, _ args: CVarArg...) -> String {
    String(format: NSLocalizedString(key, comment: ""), locale: Locale.current, arguments: args)
}
